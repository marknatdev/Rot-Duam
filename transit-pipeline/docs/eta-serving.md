# ETA inference serving

The internal endpoint remains `POST /internal/v1/eta/predict`. It loads a
checksum-verified registry directory at startup from
`ROTDUAM_ETA_MODEL_ARTIFACT`. Serving is fail-safe: a missing, corrupt,
wrong-schema, or unapproved-status artifact disables the model provider and
keeps operator, historical, scheduled, or unavailable responses working.

Production accepts only `promoted` artifacts by default. Shadow environments
may explicitly set `ROTDUAM_ETA_MODEL_STATUSES=candidate`. Cohorts are opt-in
through comma-separated `ROTDUAM_ETA_ENABLED_ROUTES`,
`ROTDUAM_ETA_ENABLED_OPERATORS`, and `ROTDUAM_ETA_ENABLED_MODES`; omitted
dimensions are unrestricted.

Requests carry `eta-features-v1` online features plus `feature_available_at`.
The contract rejects features created after `requested_at`, and serving uses
the same `FeatureEncoder` and model structures as training. GPS older than the
BAR-16 mode freshness limit is never scored.

Redis keys hash model, vehicle, route, stop, observation, and feature identity.
The cached candidate TTL is bounded by its resulting `stale_after`. Redis read
or write failures bypass caching and do not fail inference.

## BAR-7 mapping

`map_departure` and `map_trip_plan` add an `eta` envelope while preserving
existing BAR-7 fields. The envelope includes `data_status`, `source`,
`predicted_at`, `scheduled_at`, `observed_at`, `generated_at`, `stale_after`,
optional `confidence`, interval, `model_version`, and `fallback_reason`.
Unknown/additive fields outside the envelope are not rewritten.

## Shadow monitoring and release control

`ShadowEvaluator` executes candidate inference without replacing the
user-visible deterministic fallback result. Labels can be attached only after
the independently observed arrival is available. Its system/quality report
contains accuracy, interval calibration, labelled and interval coverage, label
quality, feature drift, fallback/freshness rates, and sample counts. The same
aggregate is suitable for a weekly report or dashboard; analytics export is
aggregate-only and never contains vehicle IDs or coordinates.

Alerts enforce separate minimum sample counts for delayed-label accuracy and
system availability. Degradation, calibration, feature drift, freshness, and
fallback thresholds therefore remain silent on undersized cohorts.

`ReleaseController` accepts only checksum-verified, promotion-eligible
candidates whose shadow aggregate reconciles with the offline evaluation.
Promotion, cohort changes, and rollback atomically replace the in-process
provider and append an actor/reason/timestamp audit record. Setting
`CohortEligibility(enabled=False)` sends that cohort through the existing
historical/scheduled fallback chain. The immediately previous provider remains
available for rollback without a model-unavailable transition.

## Retention

The `eta_retention` scheduler job runs every
`ROTDUAM_ETA_RETENTION_JOB_HOURS` (24 by default). Separate settings retain raw
matched observations for 30 days, predictions for 90 days, scored labels and
arrivals for 365 days, and quarantine rows for 30 days. Every period is
configurable but must be at least one day. The job reports deletion counts
only; it does not log or export row contents.

## Load profile

The focused load contract runs 500 sequential, warm in-process predictions
with a validated dependency-free boosted-stump artifact, no Redis, and no
BAR-7 network overhead. It asserts p95 at most 100 ms and p99 at most 200 ms.
This profile isolates the internal inference budget; deployment-level
concurrency and network capacity remain an operational verification.
