# BAR-36 mobile-lab evidence

This directory records what was and was not validated for the native pilot.
It does not claim signed-device evidence from a Linux-only implementation
environment.

## Recorded automated evidence

| Check | Platform | Result | Evidence |
|---|---|---|---|
| Pilot API search and journey contract | Backend | PASS | `PYTHONPATH=src .venv/bin/pytest -q tests/test_server.py -k pilot`: 4 passed |
| Python source compilation | Backend | PASS | `python -m compileall -q transit-pipeline/src transit-pipeline/tests` |
| Scheduled, unknown-status, and empty-result mapping tests | Android | NOT RUN | Requires JDK 17, Android SDK 35, and Gradle dependency resolution |
| Scheduled, unknown-status, and empty-result mapping tests | iOS | NOT RUN | Requires macOS, Xcode 16, and an iOS simulator |
| Interactive Siam → ICONSIAM route | Android | NOT RUN | Requires Android emulator/device and running backend |
| Interactive Siam → ICONSIAM route | iOS | NOT RUN | Requires iOS simulator/device and running backend |

## Required completion run

The Barkus mobile release/lab owner must use one immutable revision and:

1. run `./gradlew testDebugUnitTest` and the Android app on an API 26+ emulator
   or device;
2. run the `RotDuam` XCTest target and app on an iOS 16+ simulator or device;
3. capture a screenshot or recording of search selection, the two journey legs,
   ETA, and scheduled freshness message on each platform;
4. stop the backend (or use an unsupported pair) and capture the non-crashing
   unavailable state on each platform;
5. record source revision, OS/device, commands, results, and evidence paths in
   `result.example.json`, then rename it to a run-specific JSON file.

Do not record credentials, tokens, signing material, device identifiers, or
unredacted logs.
