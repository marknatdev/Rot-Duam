# Rot Duam Problem Summary

**Company:** Barkus
**Mission:** Create software that helps fix problems in people's daily lives
**Task:** BAR-43
**Date:** 26 July 2026

## Problem

Bangkok riders must piece together trips across BTS, MRT, buses, boats, and vans using fragmented information from different operators. Arrival information is often scheduled, stale, or unavailable, which creates the “ghost bus” problem: a rider waits without knowing whether the vehicle is really coming, how trustworthy the ETA is, or what alternative to take.

The cost is practical and frequent: wasted time, missed connections, uncertain transfers, and lower trust in public transport.

## Product truth today

Rot Duam already demonstrates the basic experience on web, iOS, and Android: bilingual place search, multimodal journey results, and honest labels when an ETA is scheduled rather than live.

However, the current pilot covers only six curated places and two curated corridors. It does not yet prove live vehicle data, dynamic Bangkok-wide routing, reliable ETA accuracy, or production-ready mobile builds.

## What the team should develop next

Proposed first target: prove one useful Bangkok corridor end to end before expanding coverage.

That proof should:

1. Generate the journey from real routing and transit data rather than curated legs.
2. Show the source and freshness of each ETA, including observed time, confidence, and fallback reason.
3. Handle fresh, stale, scheduled-only, and unavailable data without presenting false certainty.
4. Run reproducibly on both iOS and Android with recorded device or simulator evidence.
5. Measure ETA error, route success, API reliability, and client stability against explicit pilot thresholds.

## Scope guard

Maps, alerts, accounts, fares, broad city coverage, and personalization can add value later. They should not distract from the first trust question: can a rider complete one real multimodal trip and understand whether the information is live, estimated, scheduled, stale, or unavailable?

## Success signal

The first development milestone is credible when a tester can install both mobile clients, plan the selected corridor dynamically, receive truthful freshness information, recover safely when a feed fails, and complete the trip without a crash or misleading live claim.

## Decision requested

Barkus should choose the first live proof corridor and approve measurable thresholds for ETA accuracy, data freshness, route success, API availability, and mobile stability. The team can then turn that decision into a bounded implementation milestone.
