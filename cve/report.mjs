#!/usr/bin/env node
// Sends one CI scan's CVEs to the admin's Vulnerabilities page
// (admin.poweredbycheese.com/vulnerabilities), so the ones that keep turning
// up across the apps stand out. app-ci.yml's image job runs it after the CVE
// scan, on main's runs and the weekly pass only, from the app's checkout:
//
//   node "$PLATFORM/cve/report.mjs" [DIR]     # DIR: default .ci/cve
//
// ci.mk's trivy-fs and trivy-image leave a Trivy JSON report per scan there
// (fs.json, image-<name>.json), with the findings a .trivyignore skips. The
// job proves who it is with its GitHub Actions OIDC token (the stub's
// `id-token: write`), so no secret is involved; the admin takes the app from
// the token. Never fails the job: a report that can't be sent is a warning.
import { readdirSync, readFileSync } from 'node:fs'
import { join } from 'node:path'
import { pathToFileURL } from 'node:url'

export const AUDIENCE = 'https://admin.poweredbycheese.com/api/cves'
const URL_ = process.env.CVE_REPORT_URL || `${AUDIENCE}/report`

/** Which part of the scan a report file is: `dependencies` or `image <name>`. */
export function partOf(file) {
  if (file === 'fs.json') return 'dependencies'
  const m = /^image-(.+)\.json$/.exec(file)
  return m ? `image ${m[1]}` : null
}

const one = (v, part, target, skipped) => ({
  cve: v.VulnerabilityID,
  severity: v.Severity,
  pkg: v.PkgName ?? '',
  installed: v.InstalledVersion ?? '',
  fixed: v.FixedVersion ?? '',
  title: v.Title ?? '',
  url: v.PrimaryURL ?? '',
  part,
  target,
  skipped,
})

/** The findings of one Trivy JSON report, those it skipped included. */
export function findingsOf(report, part) {
  const out = []
  for (const r of report.Results ?? []) {
    // An image read from a file is named after the file: the part says which image.
    const target = /^\/in\/scan\.tar/.test(r.Target ?? '') ? r.Target.replace(/^\/in\/scan\.tar\s*/, '').replace(/^\((.*)\)$/, '$1') : (r.Target ?? '').replace(/^\/src\//, '')
    for (const v of r.Vulnerabilities ?? []) out.push(one(v, part, target, false))
    for (const m of r.ExperimentalModifiedFindings ?? []) {
      if (m.Type === 'vulnerability' && m.Finding?.VulnerabilityID) out.push(one(m.Finding, part, target, true))
    }
  }
  return out
}

/** Every report in `dir`: its parts and their findings. */
export function readReports(dir) {
  let files
  try { files = readdirSync(dir) }
  catch { return { parts: [], findings: [] } }
  const parts = [], findings = []
  for (const file of files.sort()) {
    const part = partOf(file)
    if (!part) continue
    try {
      findings.push(...findingsOf(JSON.parse(readFileSync(join(dir, file), 'utf8')), part))
      parts.push(part)
    }
    catch (e) { console.log(`::warning::${file} isn't a Trivy report (${e.message}): left out`) }
  }
  return { parts, findings }
}

async function oidcToken() {
  const { ACTIONS_ID_TOKEN_REQUEST_URL: url, ACTIONS_ID_TOKEN_REQUEST_TOKEN: bearer } = process.env
  if (!url || !bearer) throw new Error('no OIDC token: the caller\'s stub needs `id-token: write`')
  const res = await fetch(`${url}&audience=${encodeURIComponent(AUDIENCE)}`, { headers: { authorization: `Bearer ${bearer}` }, signal: AbortSignal.timeout(15_000) })
  if (!res.ok) throw new Error(`GitHub gave no OIDC token (${res.status})`)
  return (await res.json()).value
}

async function main() {
  const { parts, findings } = readReports(process.argv[2] || '.ci/cve')
  if (!parts.length) return console.log('No CVE scan reports here: nothing to send.')
  const cves = new Set(findings.map(f => f.cve))
  console.log(`${parts.join(', ')}: ${cves.size} critical or high ${cves.size === 1 ? 'CVE' : 'CVEs'} (${findings.filter(f => f.skipped).length} findings skipped in CI)`)
  try {
    const res = await fetch(URL_, {
      method: 'POST',
      headers: { 'content-type': 'application/json', authorization: `Bearer ${await oidcToken()}` },
      body: JSON.stringify({ parts, findings }),
      signal: AbortSignal.timeout(30_000),
    })
    if (!res.ok) throw new Error(`the admin answered ${res.status} ${(await res.text()).slice(0, 200)}`)
    console.log(`Sent to the admin's Vulnerabilities page: ${JSON.stringify(await res.json())}`)
  }
  catch (e) {
    console.log(`::warning::The CVE report wasn't sent to the admin: ${e.message}`)
  }
}

if (import.meta.url === pathToFileURL(process.argv[1] ?? '').href) await main()
