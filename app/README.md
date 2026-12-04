# AcreScope

AcreScope Flutter project.

## Getting Started

FlutterFlow projects are built to run on the Flutter _stable_ release.

### Install Flutter (if you get "command not found: flutter")

On macOS with Homebrew, run in your terminal:

```bash
brew install --cask flutter
```

This downloads the Flutter SDK (may take a few minutes). When it finishes, either open a **new terminal** or run:

```bash
export PATH="$PATH:/opt/homebrew/Caskroom/flutter/latest/flutter/bin"
```

Check that it works:

```bash
flutter doctor
```

### Environment Setup

Before running the app, you need to configure environment variables:

1. **Copy the example environment file:**
   ```bash
   cp .env.example .env
   ```

2. **Edit `.env` and add your API keys:**
   - `GOOGLE_MAPS_API_KEY`: Your Google Maps SDK API key for web demos
   - The `.env` file is gitignored and will not be committed to version control

### Run the app

From this directory (`field_friend`):

- **In the browser (web - recommended):**
  ```bash
  ./scripts/run_web.sh
  ```
  This script automatically injects environment variables before running.

- **Or use Flutter directly (after running inject script once):**
  ```bash
  ./scripts/inject_env.sh
  flutter run -d chrome
  ```

- **For other platforms:** `flutter devices` then `flutter run -d <device_id>`

### Risk vector tiles (MVT) — iOS / Android store builds

Production MapLibre tiles are served by **Martin** on Cloud Run. Release/profile builds read **`RISK_TILES_PRODUCTION_URL`** and **`RISK_TILES_CACHE_VERSION`** (see `lib/custom_code/widgets/risk_vector_map_config.dart`).

From this directory, build with the pinned tile URL and cache version:

```bash
chmod +x scripts/build_production_risk_tiles.sh   # once
./scripts/build_production_risk_tiles.sh ipa      # or: appbundle | apk
```

After large **`riskTiles`** / PostGIS updates, bump the cache version in that script (and in CI) so clients fetch fresh tiles.

### Build for production

To build the web app for production:

```bash
./scripts/build_web.sh
```

This will inject environment variables and build the app. The output will be in `build/web/`.

To serve the built app locally (e.g. for Chrome testing at http://localhost:8080):

```bash
./scripts/serve_web.sh
```

If you see **"Unable to load asset: AssetManifest.json"** in Chrome, you are not using the Flutter dev server or the built app correctly. Use `./scripts/run_web.sh` or build then `./scripts/serve_web.sh` and open the URL they print. See [ENV_SETUP.md](ENV_SETUP.md#chrome--browser-testing-and-assetmanifestjson-error) for details.
