import { test } from 'node:test'
import assert from 'node:assert/strict'
import { generateKeyPairSync, verify } from 'node:crypto'
import { BLIND_MISSES, backupJobs, checkIn, learn, news, nodes, phoneApps, profileExpires, repairSignup, runners, statusPage } from './watch.mjs'

const HOUR = 3_600_000
const T = Date.parse('2026-12-13T20:00:00Z')
const ok = (...items) => ({ group: { items } })
const pi = problem => ({ id: 'node:one', name: 'The Pi one', ...(problem && { problem }) })
/** Runs passes five minutes apart; gives the emails and the last state. */
function passes(founds, state = {}) {
  const emails = []
  founds.forEach((found, i) => {
    const now = T + i * 300_000
    const n = news(learn(state, found, now), now)
    if (n.email) emails.push(n.email)
    state = n.state
  })
  return { emails, state }
}

test('one email when something stops, one when it is back, none between', () => {
  const { emails, state } = passes([ok(pi()), ok(pi('is down')), ok(pi('is down')), ok(pi('is down')), ok(pi('is down')), ok(pi()), ok(pi())])
  assert.deepEqual(emails.map(e => e.subject), ['The Pi one: not working', 'The Pi one: back'])
  assert.match(emails[0].text, /^The Pi one is down, since Sun 12:05\sPM\.\n$/)
  assert.match(emails[1].text, /^The Pi one is back to normal, after about 20 minutes\.\n$/)
  assert.deepEqual(state, {})
})

test('one miss says nothing', () => {
  assert.deepEqual(passes([ok(pi('is down')), ok(pi()), ok(pi('is down')), ok(pi())]).emails, [])
})

test('an email that could not be sent is tried again', () => {
  const down = learn(learn({}, ok(pi('is down')), T), ok(pi('is down')), T + 300_000)
  assert.ok(news(down, T + 300_000).email)
  // Not sent: the untold state is kept, as main() does.
  assert.ok(news(learn(down, ok(pi('is down')), T + 600_000), T + 600_000).email)
})

test('a check that cannot run forgets nothing, and is news after an hour', () => {
  const blind = { group: { error: true } }
  const { emails } = passes([ok(pi('is down')), ok(pi('is down')), ...Array(BLIND_MISSES).fill(blind), ok(pi('is down')), ok(pi())])
  assert.deepEqual(emails.map(e => e.subject), ['The Pi one: not working', 'The watcher\'s look at group: not working', 'The watcher\'s look at group: back', 'The Pi one: back'])
})

test('a runner taken away is not down', () => {
  const r = (name, status) => ({ name, status })
  const at = (...list) => ({ runners: { items: runners({ runners: list }) } })
  const { emails, state } = passes([at(r('a', 'online'), r('b', 'offline')), at(r('a', 'online'), r('b', 'offline')), at(r('a', 'online'))])
  assert.deepEqual(emails.map(e => e.subject), ['The CI runner b: not working'])
  assert.deepEqual(state, {})
})

test('what each check calls a problem', () => {
  const node = status => ({ metadata: { name: 'one' }, status: { conditions: [{ type: 'Ready', status }] } })
  assert.equal(nodes({ items: [node('True')] })[0].problem, undefined)
  assert.equal(nodes({ items: [node('Unknown')] })[0].problem, 'is down')

  const job = (name, hours, suspend = false) => ({ metadata: { namespace: 'app', name, creationTimestamp: new Date(T - 99 * HOUR).toISOString() }, spec: { suspend }, status: hours === null ? {} : { lastSuccessfulTime: new Date(T - hours * HOUR).toISOString() } })
  assert.equal(backupJobs({ items: [job('backup-nas', 25)] }, T)[0].problem, undefined)
  assert.equal(backupJobs({ items: [job('backup-nas', 30)] }, T)[0].problem, 'last worked 30 hours ago')
  assert.equal(backupJobs({ items: [job('backup-nas', null)] }, T)[0].problem, 'last worked 99 hours ago')
  assert.deepEqual(backupJobs({ items: [job('cleanup', 99), job('backup-nas', 99, true)] }, T), [])

  assert.equal(statusPage({ checked: new Date(T - 6 * 60_000).toISOString() }, T)[0].problem, undefined)
  assert.ok(statusPage({ checked: new Date(T - 21 * 60_000).toISOString() }, T)[0].problem)
})

test('sign-up is turned back on once per outage, however the try goes', async () => {
  const off = { 'sign-up': { items: [{ id: 'sign-up', name: 'Cheese ID sign-up', problem: 'is off' }] } }
  const once = learn({}, off, T)
  const twice = learn(once, off, T)
  let tries = 0
  const saved = []
  const how = (works, after = works) => ({ save: s => saved.push(s), repair: async () => { tries++; if (!works) throw Object.assign(new Error('secret detail'), { code: 2 }) }, recheck: async () => after })

  assert.deepEqual((await repairSignup(once, how(true))).notes, [], 'not at the first miss')
  assert.equal(tries, 0)

  const fixed = await repairSignup(twice, how(true))
  assert.equal(tries, 1)
  assert.equal(saved[0]['sign-up'].repaired, true, 'saved as tried before trying')
  const n = news(fixed.state, T, fixed.notes)
  assert.match(n.email.text, /turned it back on/)
  assert.deepEqual(n.state, {})

  const broken = await repairSignup(twice, how(false))
  assert.equal(tries, 2)
  const told = news(broken.state, T, broken.notes)
  assert.match(told.email.text, /Cheese ID sign-up is off, and turning it back on failed \(2\), since/)
  assert.doesNotMatch(told.email.text, /secret/)
  await repairSignup(learn(told.state, off, T), how(false))
  assert.equal(tries, 2, 'never a second try in the same outage')

  assert.match(news((await repairSignup(twice, how(true, false))).state, T).email.text, /changed nothing/)
})

test('the check-in is what the status service verifies', () => {
  const { privateKey, publicKey } = generateKeyPairSync('ed25519')
  const { at, sig } = checkIn(privateKey.export({ type: 'pkcs8', format: 'pem' }), T)
  assert.ok(verify(null, Buffer.from(`heartbeat ${at}`), publicKey, Buffer.from(sig, 'base64')))
})

test('an iPhone app: its signature 2 days before it runs out, and a day without a sync', () => {
  const app = (expiresIn, syncedAgo) => phoneApps([{ name: 'Whey Sync', expires: T + expiresIn * HOUR, synced: T - syncedAgo * HOUR }], T)
  assert.deepEqual(app(49, 23).map(i => i.problem), [undefined, undefined])
  const [signature, sync] = app(47, 25)
  assert.equal(signature.id, 'signature:Whey Sync')
  assert.match(signature.problem, /^runs out Tue 11:00\sAM, and the mini hasn't renewed it$/)
  assert.deepEqual(sync, { id: 'sync:Whey Sync', name: 'Whey Sync on the iPhone', problem: 'hasn\'t sent anything for 25 hours' })
  assert.match(app(-1, 0)[0].problem, /^ran out/)
})

test('a provisioning profile\'s expiry', () => {
  const plist = '<dict><key>CreationDate</key>\n\t<date>2026-12-25T17:58:51Z</date>\n\t<key>ExpirationDate</key>\n\t<date>2027-01-01T17:58:51Z</date></dict>'
  assert.equal(profileExpires(plist), Date.parse('2027-01-01T17:58:51Z'))
  assert.ok(Number.isNaN(profileExpires('<dict/>')))
})

test('an email says what G does to fix it, when the check knows', () => {
  const renew = 'To renew it, sign in to Xcode on the mini.'
  const app = { name: 'Whey Sync', expires: T + 47 * HOUR, synced: T, renew }
  const found = now => ({ phones: { items: phoneApps([app], now) } })
  const state = learn(learn({}, found(T), T), found(T + 300_000), T + 300_000)
  const { email } = news(state, T + 300_000)
  assert.match(email.text, /^Whey Sync's signature runs out Tue 11:00\sAM, and the mini hasn't renewed it, since Sun 12:00\sPM\. To renew it, sign in to Xcode on the mini\.\n$/)
})
