# Environment Variables Setup

This document explains how to configure environment variables for the AcreScope app, particularly for Google Maps API keys.

## Google Maps API Key Configuration

The Google Maps API key is required for the web version of the app to display maps. The key is stored in a `.env` file (which is gitignored) and injected into the HTML at build/run time.

### Setup Steps

1. **Create `.env` file:**
   ```bash
   cp .env.example .env
   ```

2. **Add your Google Maps API key:**
   Edit `.env` and set:
   ```
   GOOGLE_MAPS_API_KEY=your_actual_api_key_here
   ```

3. **Use the provided scripts:**
   - For development: `./scripts/run_web.sh`
   - For production builds: `./scripts/build_web.sh`

### API Key Restrictions (Recommended)

To secure your Google Maps API key, configure restrictions in the [Google Cloud Console](https://console.cloud.google.com/):

1. **Application restrictions:**
   - **HTTP referrers (web sites):** Add your domain(s)
     - Example: `https://yourdomain.com/*`
     - Example: `https://*.yourdomain.com/*`
     - For local development: `http://localhost:*/*`
     - For Flutter web dev server: `http://127.0.0.1:*/*`

2. **API restrictions:**
   - Restrict to only the APIs you need:
     - ✅ Maps JavaScript API
     - ✅ Maps SDK for Android (if building Android)
     - ✅ Maps SDK for iOS (if building iOS)
     - ❌ Do not enable unnecessary APIs

### Security Notes

- **Never commit `.env` to version control** - it's already in `.gitignore`
- **Use different keys for development and production** if possible
- **Rotate keys regularly** if they're exposed
- **Monitor API usage** in Google Cloud Console for unexpected activity
- **Set up billing alerts** to avoid unexpected charges

### Troubleshooting

**"RefererNotAllowedMapError" or "This page didn't load Google Maps correctly" (console: "Your site URL to be authorized: http://localhost:XXXXX/")**  
Your API key's **HTTP referrer restrictions** are blocking localhost. Fix it:

1. Open [Google Cloud Console → APIs & Services → Credentials](https://console.cloud.google.com/apis/credentials).
2. Click your **Maps API key** (the one in `.env`).
3. Under **Application restrictions** → **HTTP referrers (web sites)**, add:
   - `http://localhost:*/*`
   - `http://127.0.0.1:*/*`
4. Save. Reload your app (the port may change each run; the `*` covers any port).

**Maps not loading (other)?**
- Check that `.env` exists and contains `GOOGLE_MAPS_API_KEY`
- Verify the key is valid in Google Cloud Console
- Check browser console for API key errors
- Ensure the key has the correct API restrictions enabled
- Verify HTTP referrer restrictions include the URL you're using (see above for localhost)

**Still seeing "Unable to load asset: AssetManifest.json" or google_fonts errors with `./scripts/run_web.sh`?**  
The Flutter **web dev server** sometimes doesn’t serve `AssetManifest.json` (and fonts that depend on it) correctly. Use either:

- **Option 1 – Use the built app for demos (recommended):** No AssetManifest errors, and Maps will work once the key’s referrer is fixed (see above).
  ```bash
  ./scripts/build_web.sh
  ./scripts/serve_web.sh
  ```
  Then open **http://localhost:8080** and add `http://localhost:8080/*` to your API key’s HTTP referrers if needed.

- **Option 2 – Keep using the dev server:** Run a clean build and wait for the first compile before using the app:
  ```bash
  FLUTTER_CLEAN=1 ./scripts/run_web.sh
  ```
  Wait until Flutter reports the app is running, then open only the URL Flutter prints (e.g. `http://localhost:XXXXX`). If the error persists, use Option 1.

**Script permission errors?**
```bash
chmod +x scripts/*.sh
```

---

## Chrome / browser testing and "AssetManifest.json" error

If you see:

```text
Uncaught (in promise) DartError: Unable to load asset: "AssetManifest.json".
The asset does not exist or has empty data.
```

the app is being loaded from a context where Flutter’s assets are not served correctly. The web app **must** be run in one of these ways:

### Option A: Development (recommended for local Chrome testing)

Use the dev server so Flutter serves the app and assets (including `AssetManifest.json`):

```bash
./scripts/run_web.sh
```

Then in Chrome open the URL printed by Flutter (e.g. `http://localhost:12345`). Do **not** open `web/index.html` directly or serve the raw `web/` folder with another server.

### Option B: Built app (for demos or CI)

Build, then serve the **built** output from the **document root** so asset paths like `/AssetManifest.json` resolve:

```bash
./scripts/build_web.sh
./scripts/serve_web.sh
```

Then open **http://localhost:8080** in Chrome. The build uses `--base-href "/"` so assets load correctly.

### What goes wrong

- Opening `file:///.../web/index.html` or serving the **source** `web/` folder: there is no compiled app and no `AssetManifest.json` in that tree, so the error appears.
- Serving the **built** app from a subpath (e.g. `https://example.com/app/`) without building with `--base-href "/app/"`: the app requests `/AssetManifest.json` instead of `/app/AssetManifest.json` and gets a 404.

For subpath deployment, build with:

```bash
flutter build web --base-href "/your-subpath/"
```

Then serve the app so its document root is at that subpath.
