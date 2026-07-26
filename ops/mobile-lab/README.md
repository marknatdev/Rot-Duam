# BAR-23 signed-device lab runbook

For the BAR-36 native rider pilot's smaller, issue-specific evidence handoff,
see [`bar-36/README.md`](bar-36/README.md).

This package is the execution and evidence handoff for BAR-23. It never stores
keystores, signing certificates, provisioning profiles, API keys, device tokens,
or unredacted logs.

## Owners and completion boundary

- **Barkus billing owner:** create the Google Cloud staging project, attach a
  budget/alerts, enable Maps SDK for Android, Maps SDK for iOS, and Places API,
  and approve the restrictions below.
- **Barkus mobile release/platform owner:** inject credentials and signing
  material from the CI secret store, produce signed staging builds, run the
  matrix, and attach the evidence bundle to BAR-23.
- **BAR-23 reviewer:** run `validate_evidence.py`, spot-check raw files, and
  accept only when every row passes the BAR-16 thresholds.

BAR-23 remains blocked until those owners provide real credentials, hardware,
signed build IDs, and raw measurements. A completed manifest by itself is not
evidence.

## Restricted credential set

Create three different staging credentials in a non-production Google Cloud
project. Never reuse a mobile key on the server.

| Credential | Enabled APIs | Required restrictions | Secret delivery |
|---|---|---|---|
| Android Maps | Maps SDK for Android | Android application restriction with the staging package name and the SHA-256 fingerprints of every staging signing certificate | CI secret store; inject at build time |
| iOS Maps | Maps SDK for iOS | iOS application restriction with the exact staging bundle identifier | CI secret store; inject at build time |
| BAR-7 Places | Places API only | Server-side IP restriction to the BAR-7 staging egress addresses; service-account/workload identity is preferred where supported | BAR-7 runtime secret store only |

Also apply API-level restrictions, least-privilege IAM, quota limits, budget
alerts, a named rotation owner, and a rotation/expiry date. Do not place values
in `.env`, Gradle properties, plist files, source, logs, screenshots, the
manifest, or issue comments. Before acceptance:

1. Verify allowed Android package/fingerprint requests succeed and a different
   package or signing fingerprint fails.
2. Verify the allowed iOS bundle succeeds and a different bundle fails.
3. Verify BAR-7 staging succeeds from its approved egress and requests from an
   unapproved network fail.
4. Search the signed artifacts, evidence bundle, and logs for the credential
   values; the search must find zero copies.

Record only secret-manager reference names and restriction metadata in the
manifest. Redact project numbers, account identifiers, tokens, and keys.

## Signed build matrix

Use a single immutable source revision and record the platform signed build IDs.
The Android staging APK/AAB must be signed by the staging release key; the iOS
IPA must be signed by the staging distribution identity and valid provisioning
profile. Run one immutable Android artifact across all Android lanes and one
immutable iOS artifact across all iOS lanes. The Android and iOS build IDs may
differ, but a platform's build ID and artifact SHA-256 must be identical in
each of that platform's device rows.

| Lane | Minimum required representative |
|---|---|
| `android-low-api29` | Android 10 / API 29, 4 GB RAM, low tier |
| `android-mid` | Middle supported major version, common Samsung A-series or equivalent |
| `android-high` | Latest stable Android, current Pixel/S-series equivalent |
| `ios-oldest-16` | iOS 16, oldest supported iPhone |
| `ios-mid` | Common mid-generation iPhone on a supported iOS version |
| `ios-current` | Latest stable iOS, current standard iPhone |

For each row, capture model, physical/emulated status, OS/build, RAM where
applicable, app version, build ID, source commit, artifact SHA-256, signing
certificate fingerprint (never the private key), install timestamp, and
installer output. Physical devices are required for battery acceptance.

## Network profiles

Run the normal profile and an impaired 4G profile with 400 ms round-trip
latency, intermittent packet loss, and a recorded shaping configuration.
Capture the shaping command/tool export and before/after connectivity state.

## Scenario matrix and raw evidence

Every device row runs every scenario below. Raw means tool exports, timestamped
logs, recordings/screenshots, and machine-readable measurements—not a prose
claim. Each evidence filename begins with the lane, build ID, and scenario ID.

| Scenario ID | Required proof and BAR-16 gate |
|---|---|
| `cold-start` | At least 5 cold launches. p75 interactive ≤3.0 s on low/mid Android and ≤2.5 s on iPhone; rollback threshold is >4.0 s. |
| `map-usability` | At least 5 opens with warm reference cache. p75 usable ≤2.5 s; pan/zoom and result scrolling usable; no sustained frozen frame >700 ms. |
| `thai-search` | Fixed Thai/English place and stop corpus, expected-result assertions, and latency export. Search p95 ≤1.5 s. |
| `text-200` | Screen recording/screenshots for all critical flows at 200% system text; zero lost actions or critical Thai clipping. |
| `screen-reader` | TalkBack or VoiceOver recording/log covering semantic order, async results/errors, markers/list alternative, and mixed Thai/Latin pronunciation; zero critical/high issue. |
| `notification-cold-link` | Signed push opens the correct journey/route/stop from terminated state; expired/unknown target safely opens the closest valid view; no token in logs. |
| `reconnect-fallback` | Airplane mode, 400 ms RTT/loss, process eviction, permission change, stale/scheduled-only/offline, unknown-enum, additive-field, SSE resume, and polling fallback; no restart, crash, false-live state, silent reroute, or state regression. |
| `battery` | Physical low/mid Android, screen mostly off, ≥60-minute active journey; ≤5 percentage points/hour above measured idle. |
| `network` | ≥60-minute active journey; cellular data ≤5 MB/hour. |
| `credential-negative` | Allowed requests succeed; wrong Android signing fingerprint/package, wrong iOS bundle, and unapproved server egress fail. |
| `secret-scan` | Scan command and output showing zero credentials, tokens, signing private material, or unredacted device tokens in artifacts/evidence/logs. |
| `install-signature` | Raw install output plus artifact digest and certificate/profile verification for the signed staging artifact. |

The run also fails on any crash, Android ANR, confirmed expired-cache-as-live
case, silent journey replacement, or critical accessibility blocker.

## Evidence bundle layout

Copy `evidence-manifest.example.json` to `evidence-manifest.json` in a private
run directory outside the repository. Fill it without secrets and place raw
files under `raw/`.

```text
bar-23-<run-id>/
├── evidence-manifest.json
└── raw/
    ├── android-low-api29_<build-id>_cold-start.json
    ├── android-low-api29_<build-id>_cold-start.mp4
    └── ...
```

Validate before upload:

```bash
python3 ops/mobile-lab/validate_evidence.py /private/path/evidence-manifest.json
```

The command checks completeness, unique lanes, platform-consistent build IDs
and SHA-256 values, file existence, safe relative paths, credential metadata,
and numeric threshold results. It does not determine whether a recording is
truthful; the reviewer must spot-check the raw files.

Each scenario entry uses this shape. Use the exact metric names below where they
apply; scenarios without numeric gates use an empty `metrics` object.

```json
{
  "id": "cold-start",
  "passed": true,
  "metrics": {"samples": 5, "p75_seconds": 2.4},
  "evidence": [
    "raw/android-low-api29_build-123_cold-start.json",
    "raw/android-low-api29_build-123_cold-start.mp4"
  ]
}
```

| Scenario | Required metrics |
|---|---|
| `cold-start` | `samples`, `p75_seconds` |
| `map-usability` | `samples`, `p75_seconds`, `max_sustained_frozen_frame_ms` |
| `thai-search` | `samples`, `p95_seconds`, `failed_expected_results` |
| `text-200` | `lost_actions`, `critical_clipped_strings` |
| `screen-reader` | `critical_issues`, `high_issues` |
| `battery` | `duration_minutes`, `percentage_points_per_hour_above_idle` |
| `network` | `duration_minutes`, `mb_per_hour` |

Attach the private bundle to BAR-23 using the board's restricted attachment
mechanism. In the issue comment, include only run ID, source commit, build IDs,
device lanes, validator output, pass/fail summary, and attachment reference.

## Required final comment

```text
BAR-23 device-lab run <run-id>
Source commit: <sha>
Android build ID: <id>; iOS build ID: <id>
Lanes: android-low-api29, android-mid, android-high, ios-oldest-16, ios-mid, ios-current
Credentials: Android/iOS/BAR-7 restriction negative tests PASS; secret scan PASS
Matrix: 72/72 scenario rows PASS
Validator: PASS
Evidence attachment: <restricted attachment reference>
Reviewer: <name>; reviewed at <ISO-8601>
```
