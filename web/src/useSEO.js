import { useEffect } from 'react';

// Per-page metadata for the SPA. Googlebot renders JS, so it reads these values
// after React runs. Social scrapers (no JS) fall back to the static tags in
// index.html — so keep those as a sensible default.
// ponytail: plain DOM upserts, no react-helmet dependency. If we ever prerender
// to static HTML, swap this for a build-time head library (see plan).

const SITE = 'https://acrescope.app';

function upsertMeta(attr, key, content) {
  let el = document.head.querySelector(`meta[${attr}="${key}"]`);
  if (!el) {
    el = document.createElement('meta');
    el.setAttribute(attr, key);
    document.head.appendChild(el);
  }
  el.setAttribute('content', content);
}

function upsertCanonical(href) {
  let el = document.head.querySelector('link[rel="canonical"]');
  if (!el) {
    el = document.createElement('link');
    el.setAttribute('rel', 'canonical');
    document.head.appendChild(el);
  }
  el.setAttribute('href', href);
}

export function useSEO({ title, description, path = '/' }) {
  useEffect(() => {
    const url = SITE + path;
    document.title = title;
    upsertMeta('name', 'description', description);
    upsertCanonical(url);
    upsertMeta('property', 'og:title', title);
    upsertMeta('property', 'og:description', description);
    upsertMeta('property', 'og:url', url);
    upsertMeta('name', 'twitter:title', title);
    upsertMeta('name', 'twitter:description', description);
  }, [title, description, path]);
}
