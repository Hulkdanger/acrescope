// Post-build prerender: renders each route in headless Chrome, scrolls through
// it to trip Framer Motion's whileInView reveals, then writes the fully-visible
// HTML to dist/<route>/index.html so non-JS crawlers (Bing, social scrapers,
// LLM bots) and Googlebot's first pass get real content instead of an empty
// <div id="root">. The app uses createRoot().render() (not hydrate), so real
// browsers discard this markup and re-render the normal SPA.
// ponytail: puppeteer over an SSG rewrite — 4 static pages, not worth a framework.
import { preview } from 'vite'
import puppeteer from 'puppeteer'
import { writeFileSync, mkdirSync } from 'node:fs'
import { dirname, join } from 'node:path'

const ROUTES = ['/', '/about', '/upload', '/contact']
const PORT = 4271
const DIST = 'dist'

const server = await preview({ preview: { port: PORT, strictPort: true } })
const browser = await puppeteer.launch({ headless: true })

let failed = false
for (const route of ROUTES) {
  const page = await browser.newPage()
  await page.setViewport({ width: 1280, height: 900 })
  try {
    await page.goto(`http://localhost:${PORT}${route}`, { waitUntil: 'domcontentloaded', timeout: 30000 })
    // wait for React to mount something into #root
    await page.waitForFunction('document.getElementById("root")?.children.length > 0', { timeout: 15000 })
    // scroll top→bottom in viewport steps to fire every whileInView (once:true), then settle
    await page.evaluate(() => new Promise((resolve) => {
      let y = 0
      const step = () => {
        window.scrollTo(0, y)
        y += Math.round(window.innerHeight * 0.8)
        if (y < document.body.scrollHeight) setTimeout(step, 120)
        else { window.scrollTo(0, 0); setTimeout(resolve, 900) }
      }
      step()
    }))
    // Strip Firebase App Check / reCAPTCHA nodes Firebase injects at runtime —
    // they carry the localhost prerender origin and don't belong in static HTML.
    await page.evaluate(() => {
      document.querySelectorAll(
        '[id^="fire_app_check"], .grecaptcha-badge, script[src*="recaptcha"], script[src*="gstatic.com/recaptcha"]'
      ).forEach((n) => n.remove())
    })
    const html = await page.content()
    const outPath = route === '/' ? join(DIST, 'index.html') : join(DIST, route, 'index.html')
    mkdirSync(dirname(outPath), { recursive: true })
    writeFileSync(outPath, html)
    const chars = html.replace(/<[^>]+>/g, '').replace(/\s+/g, ' ').trim().length
    console.log(`prerendered ${route} → ${outPath} (${chars} chars of text)`)
    if (chars < 400) { console.error(`  ⚠ suspiciously little text on ${route}`); failed = true }
  } catch (e) {
    console.error(`✗ prerender failed for ${route}: ${e.message}`)
    failed = true
  } finally {
    await page.close()
  }
}

await browser.close()
await server.httpServer.close()
process.exit(failed ? 1 : 0)
