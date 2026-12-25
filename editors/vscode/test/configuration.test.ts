import assert from 'node:assert/strict'
import * as path from 'node:path'
import { test } from 'node:test'
import { extensionRoot, read } from './files.ts'

interface EnterRule {
    beforeText: string
    afterText?: string
    previousLineText?: string
    action: { indent: string; appendText?: string; removeText?: number }
}

const { onEnterRules }: { onEnterRules: EnterRule[] } = JSON.parse(read(path.join(extensionRoot, 'language-configuration.json')))

// What the first rule that fits does, as VS Code picks it.
function enter(before: string, after = '', previous = ''): EnterRule['action'] | undefined {
    const fits = (pattern: string | undefined, text: string) => pattern === undefined || new RegExp(pattern).test(text)
    return onEnterRules.find(r => fits(r.beforeText, before) && fits(r.afterText, after) && fits(r.previousLineText, previous))?.action
}

test('Enter continues comments', () => {
    assert.equal(enter('/// Adds.')?.appendText, '/// ')
    assert.equal(enter('    /// Adds', 'two')?.appendText, '/// ')
    assert.equal(enter('// Ordinary', 'two')?.appendText, '// ')
    assert.equal(enter('// Ordinary'), undefined)
    assert.equal(enter('//// Divider'), undefined)
    assert.deepEqual(enter('    /**', ' */'), { indent: 'indentOutdent', appendText: ' * ' })
    assert.deepEqual(enter('/** Adds.'), { indent: 'none', appendText: ' * ' })
    assert.deepEqual(enter(' * Adds.', '', '/**'), { indent: 'none', appendText: '* ' })
    assert.deepEqual(enter('     * b', '', '     * a'), { indent: 'none', appendText: '* ' })
    assert.deepEqual(enter(' */', '', ' * b'), { indent: 'none', removeText: 1 })
    assert.equal(enter('/** Adds. */'), undefined)
    assert.equal(enter('/***', ' */'), undefined)
    assert.equal(enter('    * b', '', 'let x = a'), undefined)
})
