import assert from 'node:assert/strict'
import { test } from 'node:test'
import { parseDiagnostics } from '../src/server/compiler.ts'
import type { SyntaxError } from '../src/server/lexer.ts'
import { analyze } from '../src/server/resolver.ts'
import { errorFiles, isUtf8, read, relative, validFiles } from './files.ts'

// `line:column: message` as the compiler counts, in code points.
function located(text: string, e: SyntaxError): string {
    const before = text.slice(0, e.start).split(/\r\n|\r|\n/)
    return `${before.length}:${[...before.at(-1)!].length + 1}: ${e.message}`
}

const syntaxMessage = new RegExp([
    '^expected ', '^unexpected character', '^unterminated', '^unmatched', '^unknown escape', '^imports come before',
    'without .export.', '^only the state parameters', '^only a variable is assigned', '^a lambda is never',
    'do not chain', '^the right operand of', '^there is no (empty|one-element) tuple', "needs an element before '...'", "^'await' begins",
    '^a mixin has no state', "^a case starts with 'case'", '^an event handler lists', 'is not a symbol',
    '^leading zeros', 'is not valid after the point', 'at most four places', 'number is too large$', 'must stand between two digits', '^radix ', '^the digit ', 'literal is too large',
    '^empty ', '^a character literal holds', 'is not a Unicode scalar value', 'takes 1 to 6 hex',
    'is not allowed in Furca source', "^'#\\?' is not Furca",
].join('|'))
const nameMessage = /^undeclared |is not a type$|in scope$|is not a module$/

test('valid files have no errors', t => {
    assert.ok(validFiles.length > 100, `found only ${validFiles.length} files`)
    for (const file of validFiles) {
        const text = read(file)
        const { syntaxErrors, nameErrors } = analyze(file, text)
        assert.deepEqual([...syntaxErrors, ...nameErrors].map(e => `${relative(file)}:${located(text, e)}`), [])
    }
    t.diagnostic(`${validFiles.length} files`)
})

test('error cases give the errors of the compiler', t => {
    assert.ok(errorFiles.length > 200, `found only ${errorFiles.length} files`)
    let syntax = 0
    let names = 0
    let skipped = 0
    const wrong: unknown[] = []
    for (const file of errorFiles) {
        // The editor decodes files, so the server never sees invalid UTF-8.
        if (!isUtf8(file)) {
            skipped++
            continue
        }
        const text = read(file)
        const reported = parseDiagnostics(read(file.replace(/furca$/, 'expected')))
        const compare = (what: string, errors: SyntaxError[], pattern: RegExp) => {
            const actual = errors.map(e => located(text, e))
            const expected = reported.filter(d => d.severity === 'error' && pattern.test(d.message))
                .map(d => `${d.line}:${d.column}: ${d.message}`)
            if (actual.join('\n') !== expected.join('\n')) wrong.push({ file: relative(file), what, actual, expected })
        }
        const { syntaxErrors, nameErrors } = analyze(file, text)
        compare('syntax', syntaxErrors, syntaxMessage)
        syntax += syntaxErrors.length
        // Without the module, the compiler knows no imported name.
        if (syntaxErrors.length || reported.some(d => d.message.includes('on the import search path'))) continue
        compare('names', nameErrors, nameMessage)
        names += nameErrors.length
    }
    assert.deepEqual(wrong, [])
    t.diagnostic(`${errorFiles.length} cases, ${skipped} skipped, ${syntax} syntax errors, ${names} name errors`)
})

test('every prefix of a file parses to the end', () => {
    const file = validFiles.find(f => f.endsWith('examples/blinker.furca')) ?? validFiles[0]
    const text = read(file)
    for (let end = 0; end < text.length; end += 7) analyze(file, text.slice(0, end))
})
