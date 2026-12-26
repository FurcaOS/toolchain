import assert from 'node:assert/strict'
import { readdirSync } from 'node:fs'
import * as path from 'node:path'
import { test } from 'node:test'
import { formatTags, readText, isDocumentation } from '../src/server/doctext.ts'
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

test('tags', () => {
    const lines = (...l: string[]) => l.join('\n')
    assert.equal(formatTags(lines(
        'Divides.', '', '@param a the number,', '    over two lines', '@param b', '@param <T> what it is:', '- not `0`', '- a number',
        '@return the quotient', '@see remainder', '@see std.math.gcd', '@since 1.0', '@author Ada', '@author Grace', '@deprecated Use `div`.',
    )), lines(
        '**Deprecated** Use `div`.', '', 'Divides.', '', '**Parameters**', '', '- `a`: the number,', '  over two lines', '- `b`',
        '- `<T>`: what it is:', '  - not `0`', '  - a number', '', '**Returns** the quotient', '', '**See also** `remainder`, `std.math.gcd`', '',
        '**Since** 1.0', '', '**Author**', '', '- Ada', '- Grace',
    ))
    // Without a text.
    assert.equal(formatTags('@deprecated\n@return\n@param\n@see'), '**Deprecated**')
    // Any text after `@see`, and a name.
    assert.equal(formatTags('@see [uFork](https://ufork.org)\n@see gcd'), '**See also**\n\n- [uFork](https://ufork.org)\n- `gcd`')
    // No tags: inside a line, unknown ones, and in fenced code.
    for (const text of ['Not @param x.', '@unknown x', '@params x', '@ return', '```\n@param x\n```']) assert.equal(formatTags(text), text)
    assert.equal(formatTags('@return code:\n  ```\n  @since 1\n    x\n  ```\n@since 2'), '**Returns** code:\n```\n@since 1\n  x\n```\n\n**Since** 2')
})

test('tags of declarations', () => {
    assert.equal(documentationOf('/// Adds.\n///\n/// @param a a number\nfn add(a: Fixnum) = a', 'add'), 'Adds.\n\n**Parameters**\n\n- `a`: a number')
    // Only documentation comments have tags.
    assert.equal(documentationOf('// Adds.\n// @param a a number\nfn add(a: Fixnum) = a', 'add'), 'Adds.\n@param a a number')
})
