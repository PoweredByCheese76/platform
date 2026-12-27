#!/usr/bin/env node
// Watches what only the Mac mini can see and emails G when something stops or
// starts working: one email per change, never a reminder. A LaunchAgent runs it
// every five minutes (com.garyvalley.watch.plist). The Pis watch the apps
// themselves (poweredbycheese.com/status) and, by the check-in this sends,
// the mini; this watches the Pis back.
//
//   watch.mjs           one pass
//   watch.mjs --dry-run the same checks, printed: no email, repair, check-in or saved state
//   watch.mjs --test    sends one test email
//
// Where everything is (addresses, who to email, the keys' files) is in
// ~/dev/platform/secrets/watch.json: this repository is public. README,
// "The watcher".

import { execFile } from 'node:child_process'
import { createPrivateKey, sign } from 'node:crypto'
import { mkdirSync, readFileSync, renameSync, writeFileSync } from 'node:fs'
import { homedir } from 'node:os'
import { dirname, join } from 'node:path'
import { parseEnv, promisify } from 'node:util'

const HOUR = 3_600_000
// Two misses in a row: a restart or one lost request isn't an outage.
export const MISSES = 2
// A check that can't run says nothing about what it checks, so it gets an hour.
export const BLIND_MISSES = 12
// Backups run daily.
const BACKUP_HOURS = 26
// The status page checks every five minutes.
const STATUS_MS = 20 * 60_000
// An iPhone app signed with a free Apple account runs for 7 days; its reinstall gets a day's head start on this.
const SIGNATURE_HOURS = 48
// Phone apps that send Health data hear about new readings many times a day.
const SYNC_HOURS = 24

const exec = promisify(execFile)
const run = async (file, args, options = {}) => (await exec(file, args, { timeout: 45_000, maxBuffer: 32 * 1024 * 1024, ...options })).stdout
const path = p => p.replace(/^~(?=\/)/, homedir())
async function get(url) {
  const res = await fetch(url, { signal: AbortSignal.timeout(15_000) })
  if (!res.ok) throw new Error(`answered ${res.status}`)
  return res
}

// Each check gives a list of { id, name, problem }: `problem` finishes the
// sentence "<name> …", and is missing when all is well. One that throws
// couldn't look, and changes nothing about what it found before.

export function nodes(list) {
  return list.items.map((n) => {
    const ready = n.status.conditions.find(c => c.type === 'Ready')?.status === 'True'
    return { id: `node:${n.metadata.name}`, name: `The Pi ${n.metadata.name}`, ...(!ready && { problem: 'is down' }) }
  })
}

const age = (name, time, now) => {
  const hours = Math.round((now - time) / HOUR)
  return { id: `backup:${name}`, name: `${name}'s backup`, ...(now - time > BACKUP_HOURS * HOUR && { problem: `last worked ${hours} hours ago` }) }
}

/** Every CronJob named for a backup, so a new app is watched as soon as it has one. */
export function backupJobs(list, now) {
  return list.items.filter(j => /backup/.test(j.metadata.name) && !j.spec.suspend)
    .map(j => age(j.metadata.namespace, Date.parse(j.status.lastSuccessfulTime ?? j.metadata.creationTimestamp), now))
}

export function runners(list) {
  return list.runners.map(r => ({ id: `runner:${r.name}`, name: `The CI runner ${r.name}`, ...(r.status !== 'online' && { problem: 'is offline' }) }))
}

export function statusPage(report, now) {
  const stale = now - Date.parse(report.checked) > STATUS_MS
  return [{ id: 'status-page', name: 'The status page', ...(stale && { problem: 'has stopped checking the apps' }) }]
}

/**
 * iPhone apps the mini installs (`config.phones`): `expires` is when the installed app's signature runs out,
 * `synced` when the app last sent its server anything, and `renew` what G does to renew the signature.
 */
export function phoneApps(apps, now) {
  return apps.flatMap(({ name, expires, synced, renew }) => [
    { id: `signature:${name}`, name: `${name}'s signature`, ...(expires - now <= SIGNATURE_HOURS * HOUR && { problem: `${expires > now ? 'runs out' : 'ran out'} ${time(expires)}, and the mini hasn't renewed it`, fix: renew }) },
    { id: `sync:${name}`, name: `${name} on the iPhone`, ...(now - synced > SYNC_HOURS * HOUR && { problem: `hasn't sent anything for ${Math.round((now - synced) / HOUR)} hours` }) },
  ])
}

/** When a provisioning profile (as `security cms -D` prints it) runs out. */
export const profileExpires = plist => Date.parse(/<key>ExpirationDate<\/key>\s*<date>([^<]+)<\/date>/.exec(plist)?.[1])

function checks(config, now) {
  const kubectl = (...args) => run('kubectl', [...config.kubectl, '--request-timeout=30s', ...args])
  return {
    'the Pis': async () => nodes(JSON.parse(await kubectl('get', 'nodes', '-o', 'json'))),
    'the backups': async () => {
      const found = backupJobs(JSON.parse(await kubectl('get', 'cronjobs', '-A', '-o', 'json')), now)
      // Apps that copy continuously have no job to ask: the newest file's time instead.
      for (const { name, namespace, target, newest } of config.backups) {
        const seconds = Number((await kubectl('-n', namespace, 'exec', ...target, '--', 'sh', '-c', newest)).trim())
        if (!seconds) throw new Error(`no time for ${name}`)
        found.push(age(name, seconds * 1000, now))
      }
      return found
    },
    'the iPhone apps': async () => phoneApps(await Promise.all(config.phones.map(async ({ name, profile, namespace, target, synced, renew }) => {
      const app = {
        name,
        renew,
        expires: profileExpires(await run('security', ['cms', '-D', '-i', path(profile)])),
        synced: Date.parse((await kubectl('-n', namespace, 'exec', ...target, '--', 'sh', '-c', synced)).trim()),
      }
      if (Number.isNaN(app.expires) || Number.isNaN(app.synced)) throw new Error(`no times for ${name}`)
      return app
    })), now),
    'the CI runners': async () => runners(JSON.parse(await run('gh', ['api', `orgs/${config.org}/actions/runners?per_page=100`]))),
    'the status page': async () => {
      try { return statusPage(await (await get(config.status)).json(), now) }
      catch (e) {
        // Only the Pis' fault when the internet itself answers.
        await fetch(config.internet, { signal: AbortSignal.timeout(15_000) })
        return [{ id: 'status-page', name: 'The status page', problem: `can't be reached (${e.cause?.code ?? e.message})` }]
      }
    },
    'sign-up': async () => {
      // Down altogether is the status page's to say.
      await get(config.signup.health)
      const on = (await (await get(config.signup.page)).text()).includes(config.signup.link)
      return [{ id: 'sign-up', name: 'Cheese ID sign-up', ...(!on && { problem: 'is off' }) }]
    },
    'Claude': async () => {
      // -a: pgrep leaves out its own ancestors, and Claude is one when it runs this.
      const on = await run('pgrep', ['-a', '-x', config.claude]).then(() => true, (e) => { if (e.code === 1) return false; throw e })
      return [{ id: 'claude', name: 'The Claude app on the mini', ...(!on && { problem: 'isn\'t running, so Remote Control can\'t reach it' }) }]
    },
  }
}

/**
 * What this pass found, added to what was known. `state` maps an id to
 * { name, misses, since, problem, told, repaired }; `told` only once an email has gone.
 */
export function learn(state, found, now) {
  const next = { ...state }
  for (const [group, result] of Object.entries(found)) {
    const blind = `check:${group}`
    const seen = result.error
      ? [{ id: blind, name: `The watcher's look at ${group}`, problem: 'has failed for an hour (why: ~/dev/platform/artifacts/watch.log)', after: BLIND_MISSES }]
      : [...result.items, { id: blind, name: `The watcher's look at ${group}` }]
    for (const { id, name, problem, fix, after = MISSES } of seen) {
      const was = state[id]
      if (problem) next[id] = { ...was, name, problem: was?.repaired ? was.problem : problem, fix, after, misses: (was?.misses ?? 0) + 1, since: was?.misses ? was.since : now }
      else if (was) next[id] = { ...was, name, misses: 0 }
    }
    // Something that no longer exists (a runner taken away) isn't down.
    if (!result.error) {
      const kinds = new Set(result.items.map(i => i.id.split(':')[0]))
      for (const id of Object.keys(next)) if (kinds.has(id.split(':')[0]) && !result.items.some(i => i.id === id)) delete next[id]
    }
  }
  return next
}

/** The email for what changed since the last one, and the state once it has gone; null when nothing did. */
export function news(state, now, notes = []) {
  const all = Object.entries(state)
  const stopped = all.filter(([, s]) => !s.told && s.misses >= s.after)
  const back = all.filter(([, s]) => s.told && s.misses === 0)
  const after = Object.fromEntries(all.filter(([, s]) => s.misses).map(([id, s]) => [id, stopped.some(([x]) => x === id) ? { ...s, told: now } : s]))
  if (!stopped.length && !back.length && !notes.length) return { state: after }
  const first = stopped[0] ?? back[0]
  const more = stopped.length + back.length - 1
  const subject = first ? `${first[1].name}${more > 0 ? ` and ${more} more` : ''}: ${stopped.length ? 'not working' : 'back'}` : notes[0]
  const lines = [
    ...stopped.map(([, s]) => `${s.name} ${s.problem}, since ${time(s.since)}.${s.fix ? ` ${s.fix}` : ''}`),
    ...notes,
    ...back.map(([, s]) => `${s.name} is back to normal, after about ${lasted(now - s.since)}.`),
  ]
  return { state: after, email: { subject, text: `${lines.join('\n')}\n` } }
}

const time = t => new Intl.DateTimeFormat('en-US', { timeZone: 'America/Los_Angeles', weekday: 'short', hour: 'numeric', minute: '2-digit' }).format(t)
function lasted(ms) {
  const minutes = Math.max(1, Math.round(ms / 60_000))
  if (minutes < 120) return minutes === 1 ? '1 minute' : `${minutes} minutes`
  return `${Math.round(minutes / 60)} hours`
}

/**
 * Turns sign-up back on (Kanidm 1.12.2 forgets it whenever it restarts), once
 * per outage: the repair signs in, and a wrong password tried every five
 * minutes would lock the account. `repaired` is saved before it is tried.
 */
export async function repairSignup(state, { save, repair, recheck }) {
  const s = state['sign-up']
  if (!s || s.misses < MISSES || s.repaired) return { state, notes: [] }
  const tried = { ...state, 'sign-up': { ...s, repaired: true } }
  save(tried)
  try { await repair() }
  catch (e) { return { state: withProblem(tried, `is off, and turning it back on failed (${why(e)})`), notes: [] } }
  if (!await recheck()) return { state: withProblem(tried, 'is off, and turning it back on changed nothing'), notes: [] }
  const { 'sign-up': _, ...rest } = tried
  return { state: rest, notes: ['Cheese ID sign-up had turned off, as it does when its server restarts. The mini turned it back on.'] }
}
const withProblem = (state, problem) => ({ ...state, 'sign-up': { ...state['sign-up'], problem } })
// The command line can name private places, and stderr anything: the exit code is enough, the log has the rest.
const why = e => (e.killed ? 'timed out' : e.code ?? e.cause?.code ?? e.message)

// An old checkout would put old settings back, so only a current main will do.
async function turnSignupOn(repo) {
  if ((await run('git', ['-C', repo, 'branch', '--show-current'])).trim() !== 'main') throw new Error('its checkout isn\'t on main')
  await run('git', ['-C', repo, 'pull', '--ff-only', '--quiet'])
  // CI: pull images without the keychain, which a LaunchAgent can't open.
  await run('make', ['-C', repo, 'kanidm-init'], { timeout: 5 * 60_000, env: { ...process.env, CI: 'true' } })
}

/** The check-in: the time, signed with the key only the mini holds. */
export function checkIn(key, now) {
  return { at: now, sig: sign(null, Buffer.from(`heartbeat ${now}`), createPrivateKey(key)).toString('base64') }
}

async function send(config, { subject, text }) {
  const keys = parseEnv(readFileSync(path(config.mailjet), 'utf8'))
  const res = await fetch('https://api.mailjet.com/v3.1/send', {
    method: 'POST',
    headers: { 'content-type': 'application/json', 'authorization': `Basic ${Buffer.from(`${keys.API_KEY}:${keys.SECRET_KEY}`).toString('base64')}` },
    body: JSON.stringify({ Messages: [{ From: config.from, To: [{ Email: config.to }], Subject: subject, TextPart: text }] }),
    signal: AbortSignal.timeout(15_000),
  })
  if (!res.ok) throw new Error(`Mailjet answered ${res.status}`)
}

async function main(mode) {
  const config = JSON.parse(readFileSync(path('~/dev/platform/secrets/watch.json'), 'utf8'))
  const now = Date.now()
  const log = (...words) => console.log(new Date().toISOString(), ...words)
  if (mode === '--test') return send(config, { subject: 'Test: the mini\'s watcher can email you', text: 'Nothing is wrong. This is how an alert arrives.\n' })

  const dry = mode === '--dry-run'
  const file = path('~/dev/platform/artifacts/watch/state.json')
  mkdirSync(dirname(file), { recursive: true })
  const save = (state) => {
    writeFileSync(`${file}.new`, JSON.stringify(state, null, 1))
    renameSync(`${file}.new`, file)
  }
  let state = {}
  try { state = JSON.parse(readFileSync(file, 'utf8')) }
  catch (e) { if (e.code !== 'ENOENT') throw e }

  const all = checks(config, now)
  const found = Object.fromEntries(await Promise.all(Object.entries(all).map(async ([group, look]) => {
    try { return [group, { items: await look() }] }
    catch (e) {
      log(`couldn't look at ${group}:`, e.stderr || e.message)
      return [group, { error: true }]
    }
  })))
  if (dry) {
    for (const { items = [] } of Object.values(found)) for (const i of items) log(i.name, i.problem ?? 'ok')
    return
  }

  state = learn(state, found, now)
  const fixed = await repairSignup(state, {
    save,
    repair: () => turnSignupOn(path(config.signup.repo)).catch((e) => { log('sign-up repair failed:', e.stderr || e.message); throw e }),
    recheck: async () => !(await all['sign-up']())[0].problem,
  })
  state = fixed.state
  const { state: told, email } = news(state, now, fixed.notes)
  if (email) {
    log(email.text.trim())
    // Not sent: what it would have said is kept as untold, and goes next time.
    try { await send(config, email); state = told }
    catch (e) { log('not emailed:', why(e)) }
  }
  else state = told
  save(state)

  const res = await fetch(config.heartbeat.url, {
    method: 'POST', headers: { 'content-type': 'application/json' },
    body: JSON.stringify(checkIn(readFileSync(path(config.heartbeat.key)), Date.now())), signal: AbortSignal.timeout(15_000),
  }).catch(e => ({ status: why(e) }))
  if (res.status !== 204) log('check-in not taken:', res.status)
}

if (process.argv[1] === join(import.meta.dirname, 'watch.mjs')) await main(process.argv[2])
