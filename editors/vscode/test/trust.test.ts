// An untrusted workspace gets no compiler, whoever configured it.
import assert from 'node:assert/strict'
import { test } from 'node:test'
import { withoutCompiler } from '../src/trust.ts'

test('without trust the server gets no compiler settings', () => {
    const settings = [{ path: 'compile/furca-compile' }, { server: 'off' }]
    assert.deepEqual(withoutCompiler(['furca.compiler', 'furca.trace'], settings), [null, { server: 'off' }])
})
