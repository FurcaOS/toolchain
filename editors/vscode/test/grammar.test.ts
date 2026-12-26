import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { createRequire } from 'node:module'
import * as path from 'node:path'
import { test } from 'node:test'
import oniguruma from 'vscode-oniguruma'
import textmate from 'vscode-textmate'
import { keywords, lex } from '../src/server/lexer.ts'
import { builtinNames } from '../src/server/resolver.ts'
import { extensionRoot, read, relative, validFiles } from './files.ts'

const grammarFile = path.join(extensionRoot, 'syntaxes/furca.tmLanguage.json')
const wasm = createRequire(import.meta.url).resolve('vscode-oniguruma/release/onig.wasm')
await oniguruma.loadWASM(readFileSync(wasm))
const registry = new textmate.Registry({
    onigLib: Promise.resolve({
        createOnigScanner: patterns => new oniguruma.OnigScanner(patterns),
        createOnigString: text => new oniguruma.OnigString(text),
    }),
    loadGrammar: async () => textmate.parseRawGrammar(readFileSync(grammarFile, 'utf8'), grammarFile),
})
const grammar = (await registry.loadGrammar('source.furca'))!

interface Scoped {
    start: number
    end: number
    text: string
    // The innermost scope, without `.furca`.
    scope: string
    scopes: string[]
}

function tokenize(source: string): Scoped[] {
    const result: Scoped[] = []
    let state = textmate.INITIAL
    let offset = 0
    for (const line of source.split('\n')) {
        const { tokens, ruleStack } = grammar.tokenizeLine(line, state)
        for (const t of tokens) {
            const end = Math.min(t.endIndex, line.length)
            result.push({
                start: offset + t.startIndex, end: offset + end, text: line.slice(t.startIndex, end),
                scope: t.scopes.at(-1)!.replace(/\.furca$/, ''), scopes: t.scopes,
            })
        }
        state = ruleStack
        offset += line.length + 1
    }
    return result
}

function scopeOf(source: string, text: string): string {
    const found = tokenize(source).find(t => t.text.trim() === text)
    assert.ok(found, `no token '${text}' in ${source}`)
    return found.scope
}

const cases: [source: string, text: string, scope: string][] = [
    ['fn area() -> Fixnum', 'area', 'entity.name.function'],
    ['fn area() -> Fixnum', 'Fixnum', 'support.type'],
    ['fn area() -> Fixnum', '->', 'keyword.operator.arrow'],
    ['export actor Fib {', 'export', 'keyword.control.import'],
    ['export actor Fib {', 'Fib', 'entity.name.type'],
    ['    on read() -> Any {', 'read', 'entity.name.function.handler'],
    ['    on timer.tick(count: Fixnum) {', 'timer', 'variable.other'],
    ['    on timer.tick(count: Fixnum) {', 'tick', 'entity.name.function.handler'],
    ['    on (cust is Actor, n) {', 'on', 'storage.type'],
    ['    case Rect(corner: Point), Empty', 'Rect', 'variable.other.enummember'],
    ['    case Rect(corner: Point), Empty', 'corner', 'variable.parameter'],
    ['    case Rect(corner: Point), Empty', 'Point', 'entity.name.type'],
    ['    case Rect(corner: Point), Empty', 'Empty', 'variable.other.enummember'],
    ['const limit = 16#FFFF_FFFF', 'limit', 'variable.other.constant'],
    ['const limit = 16#FFFF_FFFF', '16#FFFF_FFFF', 'constant.numeric.radix'],
    ['x = 1_000', '1_000', 'constant.numeric.decimal'],
    ['x = 1_000.25', '1_000.25', 'constant.numeric.fixed'],
    ['x = -0.0001', '0.0001', 'constant.numeric.fixed'],
    ['x = 12.negated()', '12', 'constant.numeric.decimal'],
    ['send (#wake, 1) to timer', 'wake', 'constant.other.symbol'],
    ['send (#wake, 1) to timer', 'to', 'keyword.other.actor'],
    ['x |> sum()', '|>', 'keyword.operator'],
    ['x >>>= 1', '>>>=', 'keyword.operator.assignment'],
    ['a == undef', '==', 'keyword.operator.comparison'],
    ['a == undef', 'undef', 'constant.language'],
    ['lib.`test`', '`test`', 'variable.other.quoted'],
    ['"a\\n\\u{1F600}"', '\\n', 'constant.character.escape'],
    ['"a\\n\\u{1F600}"', '\\u{1F600}', 'constant.character.escape'],
    ['"\\q"', '\\q', 'invalid.illegal.escape'],
    ["c == '\\''", "\\'", 'constant.character.escape'],
    ['/// Adds.', 'Adds.', 'comment.line.documentation'],
    ['x = 1 /// Adds.', 'Adds.', 'comment.line.documentation'],
    ['/** Adds. */', 'Adds.', 'comment.block.documentation'],
    ['/** Adds. */', '*/', 'punctuation.definition.comment.end'],
    ['// Adds.', 'Adds.', 'comment.line.double-slash'],
    ['//// Adds.', '// Adds.', 'comment.line.double-slash'],
    ['/*** Adds. */', '** Adds.', 'comment.block'],
    ['/**/ let', 'let', 'storage.type'],
    ['/** a */ let', 'let', 'storage.type'],
]

test('constructs get their scopes', () => {
    for (const [source, text, scope] of cases) assert.equal(scopeOf(source, text), scope, `'${text}' in ${source}`)
})

test('block comments nest', () => {
    const tokens = tokenize('/* a /* b */ c\n d */ let')
    assert.equal(tokens.find(t => t.text.includes('d'))!.scope, 'comment.block')
    assert.equal(tokens.at(-1)!.scope, 'storage.type')
    const documentation = tokenize('/** a /* b */ c\n * d\n */ let')
    assert.equal(documentation.find(t => t.text.includes('d'))!.scope, 'comment.block.documentation')
    assert.equal(documentation.at(-1)!.scope, 'storage.type')
})

test('an unterminated string ends with its line', () => {
    assert.equal(tokenize('"abc\nlet').at(-1)!.scope, 'storage.type')
})

test('every keyword and predefined type has a scope of its own', () => {
    for (const keyword of keywords) {
        assert.doesNotMatch(scopeOf(` ${keyword} `, keyword), /^(variable\.other|variable\.parameter|entity|source)/, keyword)
    }
    for (const name of builtinNames) assert.equal(scopeOf(name, name), 'support.type')
})

// The lexer is right about where comments, strings and other tokens are.
test('the grammar agrees with the lexer on all valid files', t => {
    let count = 0
    for (const file of validFiles) {
        const source = read(file)
        const { tokens, comments } = lex(source)
        const scoped = tokenize(source)
        const at = new Map<number, Scoped>()
        for (const s of scoped) for (let i = s.start; i < s.end; i++) at.set(i, s)
        const check = (offset: number, pattern: RegExp) => {
            const scopes = at.get(offset)?.scopes ?? []
            assert.ok(scopes.some(s => pattern.test(s)),
                `${relative(file)}, offset ${offset}, '${source.slice(offset, offset + 20)}': ${scopes.join(' ')}`)
            count++
        }
        for (const c of comments) {
            check(c.start, /^comment/)
            check(c.end - 1, /^comment/)
        }
        for (const token of tokens) {
            if (token.end === token.start) continue
            assert.ok(!at.get(token.start)!.scopes.some(s => /^(comment|invalid)/.test(s)), `${relative(file)}: ${token.start}`)
            if (token.kind === 'string literal' || token.kind === 'character') {
                check(token.start, /^string/)
                check(token.end - 1, /^string/)
            } else if (token.kind === 'integer') check(token.start, /^constant\.numeric/)
            else if (token.kind === 'fixed') check(token.end - 1, /^constant\.numeric\.fixed/)
            else if (token.kind === 'symbol') check(token.start, /^constant\.other\.symbol/)
            else if (keywords.includes(token.kind)) check(token.start, /^(keyword|storage|constant\.language|variable\.language)/)
            else if (token.kind === 'lower' || token.kind === 'upper') check(token.start, /^(variable|entity|support)/)
        }
    }
    t.diagnostic(`${count} places in ${validFiles.length} files`)
})
