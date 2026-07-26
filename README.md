# Rot Duam Bangkok native pilot

BAR-36 adds the first credential-free rider slice for native iOS and Android.
A rider can search a small Bangkok core place corpus, select an origin and
destination, and view a BTS plus public boat or BMTA bus journey. Every result
labels whether its ETA is live, estimated, scheduled, stale, or unavailable.

This is a deliberately narrow pilot. It proves the end-to-end client/API
contract without pretending that public sources provide reliable live data.

## What is included

- `transit-pipeline`: FastAPI backend with bilingual `GET /api/v1/places` and
  multimodal `GET /api/v1/plan` pilot endpoints.
- `web`: dependency-free responsive rider client for the same pilot contract.
- `mobile/ios`: native SwiftUI app for iOS 16 and later.
- `mobile/android`: native Kotlin/Android Views app for API 26 and later.
- `ops/mobile-lab/bar-36`: local validation checklist and the evidence recorded
  in this environment.

The pilot corridors are:

- Siam → Saphan Taksin by BTS, then selected public boat → ICONSIAM.
- Siam → Sanam Pao by BTS, then selected BMTA connection → Victory Monument.

Both can be requested in reverse. Other known place pairs return an empty
journey list so clients show an honest unavailable state.

## Run the backend

Prerequisites: Docker with Compose, or Python 3.11 plus PostgreSQL and Redis.

The simplest complete local setup is:

```bash
docker compose -f transit-pipeline/docker/docker-compose.yml up --build
```

Check the pilot without credentials:

```bash
curl 'http://localhost:8080/api/v1/places?q=Siam'
curl 'http://localhost:8080/api/v1/plan?origin_id=siam&destination_id=icon-siam'
```

For Python development with local PostgreSQL and Redis already running:

```bash
cd transit-pipeline
python3 -m venv .venv
.venv/bin/pip install -e '.[dev]'
PYTHONPATH=src .venv/bin/uvicorn pipeline.api_server:app --reload --port 8080
```

No credential or `.env` file is needed for the pilot endpoints.

## Run the web rider

Start the backend first, then serve the static client from a second terminal:

```bash
cd web
npm run build
npm run dev
```

Open `http://localhost:4173`. The client defaults to the API at
`http://localhost:8080`; use `http://localhost:4173/?apiBase=http://YOUR_HOST:8080`
to point it at another backend. The browser client starts on the supported Siam
→ ICONSIAM corridor, lets riders search and swap Bangkok core places, and shows
an explicit unavailable state when the API returns no journey. Scheduled
results retain the API's “live feed is unavailable” message; the client never
turns missing or unknown freshness into a live claim.

Run the focused web checks with:

```bash
cd web
npm test
```

## Run iOS

Prerequisites: macOS, Xcode 16, and an iOS 16+ simulator.

1. Start the backend on the Mac.
2. Open `mobile/ios/RotDuam.xcodeproj`.
3. Choose the `RotDuam` scheme and an iPhone simulator.
4. Run. Search `Siam` and `ICONSIAM`, select both, then find a route.

The simulator defaults to `http://localhost:8080`. To use another backend, add
`ROTDUAM_API_BASE_URL` to the scheme's Run environment variables. Local HTTP is
allowed only through the plist's local-network exception; use HTTPS outside
local development.

Run iOS mapping tests:

```bash
xcodebuild test \
  -project mobile/ios/RotDuam.xcodeproj \
  -scheme RotDuam \
  -destination 'platform=iOS Simulator,name=iPhone 16'
```

## Run Android

Prerequisites: Android Studio Ladybug or later, JDK 17, and Android SDK 35.

1. Start the backend.
2. Open `mobile/android` in Android Studio and let Gradle sync.
3. Run the `app` configuration on an API 26+ emulator.
4. Search `Siam` and `ICONSIAM`, select both, then find a route.

The Android emulator defaults to `http://10.0.2.2:8080`. A physical device or
different host can be configured without changing source:

```bash
cd mobile/android
./gradlew installDebug -ProtduamApiBaseUrl=http://YOUR_HOST:8080
./gradlew testDebugUnitTest
./gradlew assembleDebug
```

The debug APK is written to
`mobile/android/app/build/outputs/apk/debug/app-debug.apk`. Debug builds permit
cleartext traffic so the emulator can reach the local pilot backend. Release
builds reject cleartext traffic; configure an HTTPS endpoint with
`-ProtduamApiBaseUrl=https://YOUR_HOST` when producing a release build.

## Backend tests

```bash
cd transit-pipeline
PYTHONPATH=src .venv/bin/pytest -q tests/test_server.py -k pilot
```

The client tests cover scheduled freshness, unknown future statuses, empty
journeys, and rail/boat leg mapping. The backend tests cover Thai/English search,
multimodal shape, unsupported pairs, and unknown places.

## Public-data limitations and known gaps

- Journey durations are curated public-timetable estimates, not live vehicle
  predictions. Responses set `status=scheduled`, `confidence=null`, and
  `observed_at=null`, with a clear live-feed-unavailable message.
- Only six Bangkok core places and two pilot corridors are included.
- The repository does not yet contain the full OpenTripPlanner BAR-7 router;
  this additive API is the smallest usable bridge to that future surface.
- No fares, accessibility routing, map, disruption alerts, background tracking,
  push notifications, analytics, or rider accounts are included.
- No credential is stored in source. This pilot does not need one.
- Signed physical-device evidence still requires the mobile release/lab owner;
  see `ops/mobile-lab/bar-36/README.md`.
