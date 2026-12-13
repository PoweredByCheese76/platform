import { test } from 'node:test'
import assert from 'node:assert/strict'
import { totp } from './signed-in.mjs'

// RFC 6238, appendix B.
const uri = (secret, algorithm) => `otpauth://totp/x?secret=${secret}&digits=8&period=30&algorithm=${algorithm}`
test('the codes are an authenticator app\'s', () => {
  const sha1 = uri('GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ', 'SHA1')
  assert.equal(totp(sha1, 59_000), '94287082')
  assert.equal(totp(sha1, 1_111_111_109_000), '07081804')
  assert.equal(totp(uri('GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQGEZA', 'SHA256'), 59_000), '46119246')
})
