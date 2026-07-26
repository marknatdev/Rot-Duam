# Rot Duam Problem and Development Summary

**Company:** Barkus
**Mission:** Create software that helps fix problems in people's daily lives
**Task:** BAR-38
**Assessment date:** 26 July 2026

## Executive summary

Rot Duam addresses a clear daily problem: Bangkok riders must navigate fragmented BTS, MRT, BMTA, boat, and van services with separate information sources, weak coordination, and unreliable arrival times. The user-visible failure is the “ghost bus” experience—waiting without knowing whether a vehicle will arrive, whether the information is stale, or which alternative route is better.

Barkus has built a meaningful technical foundation and a narrow native pilot. It has not yet built or proven the full product described in the approved brief. Today’s rider slice searches six curated places and returns two curated multimodal corridors using scheduled estimates. It honestly labels those estimates as non-live. This is a good contract demonstration, but it is not yet a live, broadly useful Bangkok transit product.

The immediate goal should be to prove one real corridor end to end on both platforms, with reproducible builds and device evidence, before expanding coverage or adding secondary features.

## 1. The daily-life problem

### Fragmented journey information

Bangkok journeys often cross operators and modes, but riders must assemble the trip themselves. Route discovery, service status, and arrival information are inconsistent across systems.

### Unreliable waiting and ETA information

Static schedules and stale positions can appear more certain than they are. Riders lose time waiting for vehicles that are delayed, missing, or not represented accurately.

### Poor recovery when a trip goes wrong

Disruptions, missed connections, and unavailable feeds leave riders without a clear next-best route. A useful product must explain uncertainty and offer alternatives without pretending that stale information is live.

### Language and usability barriers

The product must work in Thai and English, handle Bangkok place names and transliterations, and remain usable on common Android devices as well as supported iPhones.

## 2. What exists now

### Backend and data foundation

- Python/FastAPI transit service with PostgreSQL and Redis integration.
- Static GTFS import and normalized transit models.
- Scrapers or adapters for BTS, MRT, BMTA, Thai Smile Bus, boats, and vans.
- GTFS-Realtime serving, health checks, vehicle and arrival endpoints.
- ETA contracts, deterministic fallbacks, ground-truth matching, training, inference, monitoring, promotion, rollback, and retention code.
- Focused pilot API tests pass: 4 passed on 26 July 2026.

### Native pilot

- Native SwiftUI app for iOS 16+.
- Native Kotlin/Android app for API 26+.
- Thai/English search over six curated Bangkok places.
- Two reversible pilot corridors:
  - Siam ↔ ICONSIAM using BTS plus a selected public boat connection.
  - Siam ↔ Victory Monument using BTS plus a selected BMTA connection.
- Route results show legs, ETA status, and a clear unavailable/scheduled fallback.

### Validation tooling

- Mobile-lab instructions and evidence schemas.
- Evidence validator tests pass: 2 passed on 26 July 2026.
- No completed run-specific iOS/Android evidence exists yet.

## 3. Product truth: what the pilot does not yet prove

The current `/api/v1/plan` pilot is curated rather than dynamically routed. Journey durations are timetable estimates, not live predictions. Responses deliberately use `scheduled` status with no confidence or observation timestamp. Known place pairs outside the two corridors return no journeys.

Therefore the pilot proves:

- a small search-to-route client/API contract;
- native result rendering on two codebases;
- honest freshness and unavailable-state semantics.

It does not yet prove:

- reliable live vehicle data in a rider journey;
- ML ETA accuracy for a real trip;
- citywide or even corridor-wide dynamic routing;
- production build, device, security, or operational readiness;
- real rider value under normal and degraded network conditions.

## 4. Development gaps, in priority order

### P0 — Reproducible mobile validation

1. Commit or otherwise provide a reproducible Android build entry point. The README requires `./gradlew`, but the Gradle wrapper is not present in the repository.
2. Run Android unit tests and the app on an API 26+ emulator or device.
3. Run XCTest and the app on an iOS 16+ simulator or device.
4. Capture Siam → ICONSIAM, freshness/ETA display, and unavailable fallback evidence on one immutable revision.
5. Attach a completed run-specific BAR-36 result without credentials, signing material, or device identifiers.

**Board path:** BAR-37 is the canonical immediate action and currently awaits the Barkus mobile release/lab owner.

### P0 — Connect the rider journey to real data

1. Replace curated timetable legs for one pilot corridor with a real routing/data path.
2. Carry source, observation time, expiry, confidence, and fallback reason from ingestion/ETA components into the public journey response.
3. Verify fresh, stale, scheduled-only, and unavailable behavior against recorded replay data.
4. Define a measurable ETA accuracy baseline and minimum sample size before describing predictions as accurate.
5. Monitor feed freshness and fall back without fabricating live status.

### P1 — Expand routing and search beyond the demonstration

1. Implement the full trip-planning router or an equivalent production routing service.
2. Replace the six-place corpus with Bangkok stop/place search that handles Thai, English, and common transliterations.
3. Add general origin/destination selection, route geometry, walking/transfer legs, depart/arrive time, and useful zero-result explanations.
4. Add fare states and accessibility preferences only when data quality supports them.
5. Expand operator and geographic coverage incrementally, with a published coverage/freshness matrix.

**Board path:** BAR-17 and BAR-18 remain todo; the repository README explicitly says the full BAR-7 router is absent.

### P1 — Harden data-source reliability and governance

1. Verify each scraper against current upstream behavior and record ownership, allowed use, rate limits, and failure modes.
2. Pursue official agency feeds or agreements for sources that currently rely on scraping or unofficial surfaces.
3. Add source-level freshness, error-rate, schema-change, and coverage monitoring.
4. Test ingestion and routing with realistic PostgreSQL/Redis integration, not only mocked dependencies.
5. Define incident response and kill switches for misleading feeds.

### P1 — Resolve secure platform dependencies

1. Name an authorized Barkus Google Cloud/billing owner.
2. Provision restricted, non-production Maps/Places credentials only if the chosen map/search implementation needs them.
3. Provision signed Android and iOS staging lanes and secure signing ownership.
4. Run allowed/disallowed credential tests and a zero-hit secret scan.
5. Keep credential values, project/account identifiers, and signing material out of the repository and task comments.

**Board path:** BAR-35 → BAR-33 covers cloud ownership; BAR-34 covers signed device-lab ownership; BAR-23 and BAR-32 remain blocked by those decisions.

### P2 — Complete the intended rider experience

- Map and nearby transit.
- Live departures and vehicle positions.
- Favorites and cached reference data.
- Disruption alerts and push notification lifecycle.
- Active-journey guidance.
- Reasoned rerouting with user confirmation, cooldown, and deduplication.
- Offline/intermittent-network recovery.
- Fare, accessibility, and transfer detail where data is trustworthy.
- Privacy-safe analytics and rider feedback.
- Rider accounts only if they provide enough value to justify the added privacy and security scope.

### P2 — Production hardening and launch

1. Complete Thai/English localization and VoiceOver/TalkBack accessibility review.
2. Test low/mid/high Android tiers and representative iPhones for startup, map performance, battery, network use, crashes, and ANRs.
3. Complete Thailand PDPA review, SDK/data-flow inventory, retention policy, log redaction, dependency/license review, and store disclosures.
4. Use HTTPS outside local development; remove production cleartext allowances.
5. Establish CI/CD, signed release candidates, monitoring, support ownership, incident response, and staged rollout controls.
6. Finish beta gates before app-store submission.

**Board path:** BAR-21 and BAR-22 remain blocked until foundation, device, privacy/security, and release prerequisites are complete.

## 5. Recommended delivery sequence for approval

### Milestone 0 — Make the current pilot reproducible

Close the Android build-wrapper gap, execute BAR-37 on one revision, and record passing or failing evidence for both platforms.

### Milestone 1 — Prove one honest live corridor

Connect Siam → ICONSIAM or Siam → Victory Monument to real replay/live data, propagate freshness and ETA provenance, and test graceful degradation. Success means a rider can see when information is live and can trust the fallback when it is not.

### Milestone 2 — Build the usable Bangkok-core MVP

Add general search, dynamic multimodal routing, map/nearby departures, wider validated coverage, and bilingual/accessibility quality. Keep unsupported areas explicit.

### Milestone 3 — Add recovery and engagement features

Add disruptions, active-journey guidance, rerouting, notifications, and offline recovery after the core route and ETA experience is trustworthy.

### Milestone 4 — Harden, beta, and launch

Complete device, security, privacy, operational, and app-store gates; then roll out in controlled stages with kill switches and measurable reliability thresholds.

## 6. Decisions Barkus still needs to make

These decisions should be proposed to the board rather than assumed:

1. Which single corridor and operators define the first live proof.
2. What ETA accuracy, freshness, route-success, crash, and performance thresholds permit pilot expansion.
3. Whether to use a paid map/place provider, OpenStreetMap-based services, or a hybrid—and who owns billing and credential rotation.
4. Which official agency partnerships are required before public launch.
5. Who owns mobile signing/device labs, privacy review, production operations, and rider support.
6. Whether accounts, fares, and notifications belong in the first public beta or a later release.

## 7. Definition of a credible first release

A first release is credible when a tester can install reproducible signed builds on supported iOS and Android devices, search broadly enough for the approved Bangkok-core coverage, receive at least one dynamically planned multimodal route, understand whether every ETA is live/estimated/scheduled/stale/unavailable, recover safely when feeds fail, and complete the trip without a crash or misleading live claim. The release must also have measured reliability, privacy/security review, operational ownership, and a rollback path.
