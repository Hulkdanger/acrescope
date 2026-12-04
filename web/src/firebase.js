import { initializeApp } from "firebase/app";
import { getFirestore } from "firebase/firestore";
import { initializeAppCheck, ReCaptchaV3Provider } from "firebase/app-check";

const firebaseConfig = {
  apiKey: 'YOUR_FIREBASE_WEB_API_KEY',
  authDomain: 'swarmify-16a5a.firebaseapp.com',
  projectId: 'swarmify-16a5a',
  storageBucket: 'swarmify-16a5a.firebasestorage.app',
  messagingSenderId: '585338785973',
  appId: '1:585338785973:web:e2ea4aafe876f1caaa2efc'
};

const app = initializeApp(firebaseConfig);

// ---- App Check debug token (DEV ONLY) ----
// A debug token bypasses App Check, so it must NEVER ship to production — it
// gets printed in the browser console and anyone who copies it can defeat App
// Check enforcement. Gating on import.meta.env.DEV means Vite dead-code-strips
// this entire block from `vite build`, so prod always uses the reCAPTCHA
// provider below. Set VITE_APPCHECK_DEBUG_TOKEN to a fixed UUID for local dev
// (register it under Firebase → App Check → Apps → Manage debug tokens); unset
// falls back to an auto-generated throwaway token.
if (import.meta.env.DEV) {
  self.FIREBASE_APPCHECK_DEBUG_TOKEN = import.meta.env.VITE_APPCHECK_DEBUG_TOKEN || true;
}

export const appCheck = initializeAppCheck(app, {
  // Real reCAPTCHA v3 site key comes from VITE_RECAPTCHA_SITE_KEY for production
  // web deployments; the dummy below only keeps local dev (with a debug token) working.
  provider: new ReCaptchaV3Provider(
    import.meta.env.VITE_RECAPTCHA_SITE_KEY || '6LdummyKeyForLocalDevOrReplaceWithReal'
  ),
  isTokenAutoRefreshEnabled: true
});

export const db = getFirestore(app);
