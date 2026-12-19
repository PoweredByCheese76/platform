// Signs in to a live app as a person on an iPhone does, after its deploy:
// WebKit at Safari's size, "Continue with Cheese ID", and the app must then
// know who it is, still after a reload, without an error. signed-in runs it.
//
//   signed-in.mjs APP     with TEST_PASSWORD and TEST_TOTP in the environment
//
// The account, `signed-in-check`, is in no limited group, so only apps open to
// any Cheese ID can be checked. Its Cheese ID session is kept between runs
// (SESSION_FILE): most runs type no password, and two close together don't
// spend the same code twice.

import { createHmac } from 'node:crypto'
import { readFileSync, rmSync, writeFileSync } from 'node:fs'
import { devices, webkit } from 'playwright-core'

const CHEESE_ID = 'https://auth.poweredbycheese.com'
const PERSON = 'signed-in-check'
export const APPS = {
  homefile: 'https://homefile.poweredbycheese.com/login',
  gather: 'https://gather.poweredbycheese.com/',
  sat_track: 'https://satellite.poweredbycheese.com/login',
}

/** What an authenticator app shows at `now` for an otpauth:// address. */
export function totp(uri, now = Date.now()) {
  const q = new URL(uri).searchParams
  const digits = Number(q.get('digits') ?? 6)
  let bits = ''
  for (const c of q.get('secret').replace(/=+$/, '')) bits += 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567'.indexOf(c).toString(2).padStart(5, '0')
  const key = Buffer.from(bits.match(/.{8}/g).map(b => parseInt(b, 2)))
  const step = Buffer.alloc(8)
  step.writeBigUInt64BE(BigInt(Math.floor(now / 1000 / Number(q.get('period') ?? 30))))
  const mac = createHmac((q.get('algorithm') ?? 'SHA1').toLowerCase(), key).update(step).digest()
  const code = mac.readUInt32BE(mac[mac.length - 1] & 15) & 0x7FFFFFFF
  return String(code % 10 ** digits).padStart(digits, '0')
}

/**
 * WebKit's message for a request the page at `url` began as it was being left.
 * It blames access control, which never applies to a site's own address; a
 * request refused elsewhere, by redirect too, names that other address.
 */
export const leftBehind = (message, url) => message.startsWith(`/${new URL(url).host}/`) && message.endsWith(' due to access control checks.')

/** Until the page has what it asked for; an app that keeps a connection open never goes quiet. */
const settled = page => page.waitForLoadState('networkidle', { timeout: 10_000 }).catch(() => {})

/** Cheese ID's own pages: the name, the code, the password. Once: a second wrong try would lock the account. */
async function signInToCheeseId(page) {
  await page.goto(`${CHEESE_ID}/ui/login`)
  const box = name => page.locator(`input[name="${name}"]:visible`)
  const go = () => page.locator('form button[type="submit"]:visible').first().click()
  await box('username').fill(PERSON)
  await go()
  await box('totp').fill(totp(process.env.TEST_TOTP))
  await go()
  await box('password').fill(process.env.TEST_PASSWORD)
  await go()
  await page.waitForURL(u => !u.pathname.startsWith('/ui/login'))
    .catch(() => { throw new Error('Cheese ID didn\'t take the test account\'s password and code') })
}

async function signedIn(page) {
  await page.goto(`${CHEESE_ID}/ui/apps`)
  return !new URL(page.url()).pathname.startsWith('/ui/login') && !await page.locator('input[name="username"]:visible').count()
}

async function main(app) {
  const url = APPS[app]
  const file = process.env.SESSION_FILE
  let storageState
  try { storageState = JSON.parse(readFileSync(file, 'utf8')) }
  catch { /* none yet */ }

  const browser = await webkit.launch(process.env.TEST_PROXY ? { proxy: { server: process.env.TEST_PROXY } } : {})
  const context = await browser.newContext({ ...devices['iPhone 15'], storageState, ignoreHTTPSErrors: !!process.env.TEST_PROXY })
  context.setDefaultTimeout(30_000)
  let page = await context.newPage()
  try {
    if (!await signedIn(page)) {
      rmSync(file, { force: true })
      await signInToCheeseId(page)
    }
    // Cheese ID's cookies only: the app's own sign-in is what is being checked.
    const { cookies } = await context.storageState()
    writeFileSync(file, JSON.stringify({ cookies: cookies.filter(c => c.domain.includes('auth.')), origins: [] }), { mode: 0o600 })

    const errors = []
    context.on('weberror', (e) => {
      const { message } = e.error()
      if (!leftBehind(message, url)) errors.push(message)
    })
    await page.close()
    page = await context.newPage()
    await page.goto(url)
    await page.waitForFunction(() => window.useNuxtApp?.().isHydrating === false)
    const who = page.getByRole('button', { name: /^signed-in.check: profile/i })
    // Already in when the app signs a known Cheese ID in by itself.
    const button = page.locator('.cheese-button', { hasText: 'Continue with Cheese ID' })
    await who.or(button).first().waitFor()
    // An app that signs a known Cheese ID in by itself covers its sign-in button while it does
    // (Space Tasking's "Signing in with Cheese ID…" layer): the click then never lands, and needn't.
    // Whether the person ends up signed in is what the loop below checks.
    if (!await who.count()) await button.first().click({ timeout: 10_000 }).catch(() => {})
    // The first time, Cheese ID asks whether the app may know who this is, here or in a pop-up.
    const consent = p => p.locator('form[action*="consent"] button[type="submit"]:visible')
    for (const until = Date.now() + 45_000; !await who.count();) {
      if (Date.now() > until) throw new Error(`${app} didn't sign the person in (stopped at ${new URL(page.url()).origin}${new URL(page.url()).pathname})`)
      for (const p of context.pages()) if (p.url().startsWith(CHEESE_ID) && await consent(p).count()) await consent(p).first().click().catch(() => {})
      await page.waitForTimeout(250)
    }
    await settled(page)
    await page.reload()
    await who.waitFor()
    await settled(page)
    if (errors.length) throw new Error(`errors on the page: ${errors.join('; ')}`)
    console.log(`signed-in: ${app} signs a person in, and knows them after a reload.`)
  }
  catch (e) {
    if (process.env.SCREENSHOT) await page.screenshot({ path: process.env.SCREENSHOT }).catch(() => {})
    console.error(`::error::signed-in: ${e.message}`)
    process.exitCode = 1
  }
  finally { await browser.close() }
}

if (import.meta.filename === process.argv[1]) await main(process.argv[2])
