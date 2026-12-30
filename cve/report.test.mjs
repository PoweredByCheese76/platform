import { test } from 'node:test'
import assert from 'node:assert/strict'
import { mkdtempSync, writeFileSync, rmSync } from 'node:fs'
import { join } from 'node:path'
import { tmpdir } from 'node:os'
import { findingsOf, partOf, readReports } from './report.mjs'

const v = (id, more = {}) => ({ VulnerabilityID: id, PkgName: 'busybox', InstalledVersion: '1.37.0-r30', FixedVersion: '', Severity: 'HIGH', Title: 'A flaw', PrimaryURL: `https://avd.aquasec.com/nvd/${id.toLowerCase()}`, ...more })

test('a report file names its part', () => {
  assert.equal(partOf('fs.json'), 'dependencies')
  assert.equal(partOf('image-web.json'), 'image web')
  assert.equal(partOf('scan.tar'), null)
})

test('found and skipped findings, with the image named by its part, not its file', () => {
  const report = { Results: [
    { Target: '/in/scan.tar (alpine 3.24.1)', Vulnerabilities: [v('CVE-1')], ExperimentalModifiedFindings: [{ Type: 'vulnerability', Status: 'ignored', Finding: v('CVE-2') }, { Type: 'secret', Finding: {} }] },
    { Target: 'usr/local/bin/pocketbase', Vulnerabilities: [v('CVE-3', { PkgName: 'golang.org/x/net', FixedVersion: '0.64.0' })] },
    { Target: 'Node.js' },
  ] }
  const f = findingsOf(report, 'image web')
  assert.deepEqual(f.map(x => [x.cve, x.target, x.skipped]), [['CVE-1', 'alpine 3.24.1', false], ['CVE-2', 'alpine 3.24.1', true], ['CVE-3', 'usr/local/bin/pocketbase', false]])
  assert.deepEqual(f[2], { cve: 'CVE-3', severity: 'HIGH', pkg: 'golang.org/x/net', installed: '1.37.0-r30', fixed: '0.64.0', title: 'A flaw', url: 'https://avd.aquasec.com/nvd/cve-3', part: 'image web', target: 'usr/local/bin/pocketbase', skipped: false })
  assert.equal(findingsOf({ Results: [{ Target: '/src/pnpm-lock.yaml', Vulnerabilities: [v('CVE-4')] }] }, 'dependencies')[0].target, 'pnpm-lock.yaml')
})

test('a scan with no findings is still a part; a broken file or a missing folder is none', () => {
  const dir = mkdtempSync(join(tmpdir(), 'cve-'))
  try {
    writeFileSync(join(dir, 'fs.json'), JSON.stringify({ Results: [] }))
    writeFileSync(join(dir, 'image-admin.json'), '{ broken')
    writeFileSync(join(dir, 'notes.txt'), 'x')
    assert.deepEqual(readReports(dir), { parts: ['dependencies'], findings: [] })
    assert.deepEqual(readReports(join(dir, 'nope')), { parts: [], findings: [] })
  }
  finally { rmSync(dir, { recursive: true, force: true }) }
})
