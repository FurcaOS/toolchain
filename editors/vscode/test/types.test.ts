import assert from 'node:assert/strict'
import * as path from 'node:path'
import { test } from 'node:test'
import { pathToFileURL } from 'node:url'
import { analyze } from '../src/server/resolver.ts'
import { Types } from '../src/server/types.ts'
import { Workspace } from '../src/server/workspace.ts'
import { read, repository, validFiles } from './files.ts'

// The type of the constant or function that is declared as `name`, as
// hovers show it. `modules` are the sources of the modules that are found.
function typeIn(source: string, name: string, modules: Record<string, string> = {}): string | undefined {
    const analysis = analyze('file:///test.furca', source)
    const found = new Map(Object.entries(modules).map(([m, text]) => [m, analyze(`file:///${m}.furca`, text)]))
    const types = new Types(m => found.get(m))
    const type = types.valueType(analysis.top.get(name)![0])
    return types.describe(type?.kind === 'function' ? type.result : type)
}

test('operators on records and enums have the type of their method', () => {
    const type = (operation: string) => typeIn(`
        record Money(cents: Fixnum) {
            fn plus(other: Money) -> Money = Money(cents + other.cents)
            fn times(n: Fixnum) = Money(cents * n)
            fn over(n: Fixnum) -> Money = Money(cents / n)
            fn over(other: Money) -> Fixnum = cents / other.cents
            fn negated() -> Money = Money(0 - cents)
            fn compare(other: Money) -> Fixnum = cents - other.cents
        }
        enum Level {
            case Low
            case High
            fn plus(n: Fixnum) -> Level = Level.High
        }
        record Box<T>(value: T) {
            fn plus(other: Box<T>) -> [T] = [value, other.value]
            fn minus<U>(other: Box<U>) -> (T, U) = (value, other.value)
        }
        fn result(a: Money, b: Money, n: Fixnum, l: Level, x: Box<Bool>, y: Box<Fixnum>, z: Money?) = ${operation}
    `, 'result')
    assert.equal(type('a + b'), 'Money')
    assert.equal(type('a * 3'), 'Money')
    assert.equal(type('-a'), 'Money')
    assert.equal(type('-(a * 3 + b)'), 'Money')
    assert.equal(type('l + 1'), 'Level')
    assert.equal(type('x + x'), 'List<Bool>')
    assert.equal(type('x - y'), '(Bool, Fixnum)')
    assert.equal(type('a < b'), 'Bool')
    assert.equal(type('a == b'), 'Bool')
    // As before for numbers.
    assert.equal(type('n + 1'), 'Fixnum')
    assert.equal(type('-n'), 'Fixnum')
    assert.equal(type('a.cents % 7'), 'Fixnum')
    assert.equal(type('n & 1'), 'Fixnum')
    // The overloads differ, or there is no such method.
    assert.equal(type('a / b'), undefined)
    assert.equal(type('a % b'), undefined)
})

test('numbers with a point have the type of the standard library', () => {
    const modules = { 'std.fixed': read(path.join(repository, 'std/fixed.furca')) }
    // The module does not import the record, and may have one of that name.
    const type = (operation: string) => typeIn(`
        record Fixed(other: Bool)
        record Item(price: Fixnum)
        fn result(item: Item) = ${operation}
    `, 'result', modules)
    assert.equal(type('12.99'), 'Fixed')
    assert.equal(type('-0.5'), 'Fixed')
    assert.equal(type('(12.99 * 3.0 + 1.5) / 2.0'), 'Fixed')
    assert.equal(type('12.99.raw'), 'Fixnum')
    assert.equal(type('12.99.round()'), 'Fixnum')
    assert.equal(type('1.5 < 2.5'), 'Bool')
    assert.equal(type('[1.5, 2.5]'), 'List<Fixed>')
    assert.equal(type('item.price * 3'), 'Fixnum')
    // The compiler reports the missing module; the type is not known.
    assert.equal(typeIn('const price = 12.99', 'price'), undefined)
})

// The files are valid, so every member that is looked up exists. A type
// that is inferred wrongly rarely has a member of the right name.
test('names and members in the repository resolve', async t => {
    const workspace = new Workspace()
    await workspace.addFolder(pathToFileURL(repository).toString())
    const types = new Types((name, from) => workspace.findModule(name, from))
    const count = { imports: 0, members: 0, openMembers: 0, patterns: 0 }
    for (const file of validFiles) {
        const uri = pathToFileURL(file).toString()
        const analysis = analyze(uri, read(file))
        for (const r of analysis.references) {
            const symbols = types.resolve(analysis, r)
            const line = () => `${file}:${analysis.text.slice(0, r.start).split('\n').length}`
            if (r.kind === 'export' && workspace.findModule(r.module, uri)) {
                assert.ok(symbols.every(s => s.kind !== 'import'), `${line()}: ${r.name}`)
                count.imports++
            } else if (r.kind === 'pattern') {
                assert.ok(symbols.length, line())
                count.patterns++
            } else if (r.kind === 'member') {
                count.members++
                if (!symbols.length) count.openMembers++
            }
        }
    }
    t.diagnostic(JSON.stringify(count))
    assert.ok(count.imports > 1000 && count.patterns > 1000)
    assert.ok(count.openMembers < count.members / 100)
})
