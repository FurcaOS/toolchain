import assert from 'node:assert/strict'
import { readdirSync } from 'node:fs'
import * as path from 'node:path'
import { test } from 'node:test'
import { readText, isDocumentation } from '../src/server/doctext.ts'
import { documentation } from '../src/server/features.ts'
import { analyze } from '../src/server/resolver.ts'
import { read, repository } from './files.ts'

// The same examples as in docc/run-tests.sh.
test('the text of documentation comments', () => {
    const folder = path.join(repository, 'docc/tests/text')
    const examples = readdirSync(folder).filter(f => f.endsWith('.furca'))
    assert.ok(examples.length >= 10)
    for (const example of examples) {
        const a = analyze(example, read(path.join(folder, example)))
        const comments = a.comments.map(c => a.text.slice(c.start, c.end)).filter(isDocumentation)
        assert.equal(`${readText(comments)}\n`, read(path.join(folder, example.replace(/furca$/, 'txt'))), example)
    }
})

const documentationOf = (text: string, name: string) => {
    const symbols = [...analyze('test', text).top.values()].flat().flatMap(s => [s, ...s.members])
    return documentation(symbols.find(s => s.name === name)!)
}

test('comments belong to the next declaration', () => {
    const source = [
        '/// Of the module\'s first.', 'export fn first() = 1 /// Trailing.', '', '//// Divider', '/// Second.', '// Ordinary.', '/* x */ /** Block. */',
        'fn second() = "/// no"', '', '/** Both. */ enum E {', '    /// Two cases.', '    case A(x: Fixnum), B', '    // Ordinary.', '    case C', '    case D', '}',
        'const x = 0; /// Not first.', 'const y = 1', '/**/', 'const z = 1',
    ].join('\n')
    const texts = Object.fromEntries(['first', 'second', 'E', 'A', 'B', 'C', 'D', 'z'].map(n => [n, documentationOf(source, n)]))
    assert.deepEqual(texts, {
        first: 'Of the module\'s first.', second: 'Second.\nBlock.', E: 'Both.', A: 'Two cases.', B: 'Two cases.', C: 'Ordinary.', D: '', z: '',
    })
    assert.equal(documentationOf(source, 'y'), '')
})
