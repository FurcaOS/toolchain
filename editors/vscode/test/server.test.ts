// Talks to the built server as an editor does.
import assert from 'node:assert/strict'
import { spawn } from 'node:child_process'
import { chmod, mkdir, mkdtemp, readdir, rm, writeFile } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import * as path from 'node:path'
import { after, before, test } from 'node:test'
import { pathToFileURL } from 'node:url'
import {
    type CompletionItem, createProtocolConnection, type Diagnostic, type DocumentSymbol, type Hover, type Location,
    type ProtocolConnection, type PublishDiagnosticsParams, StreamMessageReader, StreamMessageWriter,
} from 'vscode-languageserver-protocol/node'
import { extensionRoot } from './files.ts'

const shapes = `// Shapes and their areas.

// A point in the plane.
export record Point(x: Fixnum, y: Fixnum) {
    fn plus(other: Point) -> Point = Point(x + other.x, y + other.y)
}

export enum Shape {
    // Round.
    case Circle(center: Point, radius: Fixnum)
    case Empty
}

export protocol Cell {
    on read() -> Point
}

export fn origin() -> Point = Point(0, 0)
fn hidden() -> Fixnum = 1
`
// `‸` marks positions: the n-th marker is at(uri, n).
const main = `import { Shape, ori‸gin as start } from geo.sha‸pes
import geo.shapes

/* 😀 */ const zero = sta‸rt()

actor Store(cell: Cell_) {
    var last = start()
    on get() -> Fixnum { la‸st.x }
}

type Cell_ = shapes.Ce‸ll

fn area(s: Shape) -> Fixnum = match s {
    Cir‸cle(c, r) => c.‸y * r,
    Shape.Em‸pty => 0,
}

boot(caps) {
    let store = create Store(caps)
    let got = await store.g‸et()
    let near = ze‸ro.plus(start())
    if near.x > 1 { send near to caps }
}
`
let folder: string
// Where the server runs the compiler.
let scratch: string
let connection: ProtocolConnection
const settings = { path: '', arguments: [], target: 'os', importPaths: [], emulator: '', timeout: 20 }
const received = new Map<string, PublishDiagnosticsParams[]>()
let notify = () => {}

const uri = (name: string) => pathToFileURL(path.join(folder, name)).toString()
const sources = new Map<string, string>()
const markers = new Map<string, { line: number; character: number }[]>()

async function open(name: string, marked: string): Promise<void> {
    const positions: { line: number; character: number }[] = []
    const parts = marked.split('‸')
    let text = parts[0]
    for (const part of parts.slice(1)) {
        const lines = text.split('\n')
        positions.push({ line: lines.length - 1, character: lines.at(-1)!.length })
        text += part
    }
    sources.set(name, text)
    markers.set(name, positions)
    await connection.sendNotification('textDocument/didOpen', {
        textDocument: { uri: uri(name), languageId: 'furca', version: 1, text },
    })
}

// The text of a range of a file.
function textAt(name: string, range: Location['range']): string {
    const line = sources.get(name)!.split('\n')[range.start.line]
    return line.slice(range.start.character, range.end.character)
}

const request = <T>(method: string, name: string, marker: number): Promise<T> =>
    connection.sendRequest(method, { textDocument: { uri: uri(name) }, position: markers.get(name)![marker] })

async function definitions(name: string, marker: number): Promise<string[]> {
    const locations = await request<Location[]>('textDocument/definition', name, marker)
    return locations.map(l => {
        const file = path.relative(pathToFileURL(folder).toString(), l.uri)
        return `${file}:${l.range.start.line + 1}:${textAt(file, l.range)}`
    })
}

async function hoverText(name: string, marker: number): Promise<string> {
    const hover = await request<Hover | null>('textDocument/hover', name, marker)
    return hover ? (hover.contents as { value: string }).value : ''
}

async function labels(name: string, marker: number): Promise<string[]> {
    return (await request<CompletionItem[]>('textDocument/completion', name, marker)).map(i => i.label)
}

// Waits for diagnostics that fit.
async function diagnostics(name: string, fits: (d: Diagnostic[]) => boolean): Promise<Diagnostic[]> {
    for (;;) {
        const last = received.get(uri(name))?.at(-1)?.diagnostics
        if (last && fits(last)) return last
        await new Promise<void>(resolve => { notify = resolve })
    }
}

before(async () => {
    folder = await mkdtemp(path.join(tmpdir(), 'furca-vscode-test-'))
    await mkdir(path.join(folder, 'geo'))
    await writeFile(path.join(folder, 'geo/shapes.furca'), shapes)
    sources.set('geo/shapes.furca', shapes)

    scratch = path.join(folder, 'scratch')
    await mkdir(scratch)
    const server = spawn(process.execPath, [path.join(extensionRoot, 'dist/server.js'), '--stdio'], {
        stdio: ['pipe', 'pipe', 'inherit'], env: { ...process.env, TMPDIR: scratch },
    })
    connection = createProtocolConnection(new StreamMessageReader(server.stdout), new StreamMessageWriter(server.stdin))
    connection.onRequest('workspace/configuration', ({ items }: { items: unknown[] }) => items.map(() => settings))
    connection.onRequest('client/registerCapability', () => null)
    connection.onNotification('textDocument/publishDiagnostics', (params: PublishDiagnosticsParams) => {
        received.set(params.uri, [...(received.get(params.uri) ?? []), params])
        notify()
    })
    connection.listen()
    await connection.sendRequest('initialize', {
        processId: process.pid, rootUri: null, workspaceFolders: [{ uri: pathToFileURL(folder).toString(), name: 'test' }],
        capabilities: { workspace: { configuration: true, workspaceFolders: true } },
    })
    await connection.sendNotification('initialized', {})
    await open('main.furca', main)
})

after(async () => {
    await connection.sendRequest('shutdown')
    await connection.sendNotification('exit')
    connection.dispose()
    await rm(folder, { recursive: true })
})

test('a valid file has no diagnostics', async () => {
    assert.deepEqual(await diagnostics('main.furca', () => true), [])
})

test('go to definition', async () => {
    assert.deepEqual(await definitions('main.furca', 0), ['geo/shapes.furca:18:origin'])
    assert.deepEqual(await definitions('main.furca', 1), ['geo/shapes.furca:1:'])
    assert.deepEqual(await definitions('main.furca', 2), ['geo/shapes.furca:18:origin'])
    assert.deepEqual(await definitions('main.furca', 3), ['main.furca:7:last'])
    assert.deepEqual(await definitions('main.furca', 4), ['geo/shapes.furca:14:Cell'])
    assert.deepEqual(await definitions('main.furca', 5), ['geo/shapes.furca:10:Circle'])
    assert.deepEqual(await definitions('main.furca', 7), ['geo/shapes.furca:11:Empty'])
    assert.deepEqual(await definitions('main.furca', 8), ['main.furca:8:get'])
    assert.deepEqual(await definitions('main.furca', 9), ['main.furca:4:zero'])
})

test('hover', async () => {
    assert.equal(await hoverText('main.furca', 0), '```furca\nexport fn origin() -> Point\n```')
    assert.equal(await hoverText('main.furca', 1), '```furca\nmodule geo.shapes\n```\n\nShapes and their areas.')
    assert.equal(await hoverText('main.furca', 5), '```furca\ncase Shape.Circle(center: Point, radius: Fixnum)\n```\n\nRound.')
    assert.equal(await hoverText('main.furca', 9), '```furca\nconst zero: Point\n```')
})

test('hover shows documentation comments', async () => {
    const adds = ['/// Adds.', '/// Never fails.', 'export fn add(a: Fixnum, b: Fixnum) -> Fixnum = a + b', '']
    const block = ['/**', ' * Subtracts **b**.', ' *', ' * - never fails', ' */', 'fn sub(a: Fixnum, b: Fixnum) -> Fixnum = a - b', '']
    await open('documented.furca', [...adds, ...block, 'const x = ad‸d(1, su‸b(2, 1))', ''].join('\n'))
    await open('user.furca', 'import { add } from documented\nconst y = ad‸d(1, 2)\n')
    const add = '```furca\nexport fn add(a: Fixnum, b: Fixnum) -> Fixnum\n```\n\nAdds.\nNever fails.'
    assert.equal(await hoverText('documented.furca', 0), add)
    assert.equal(await hoverText('user.furca', 0), add)
    assert.equal(await hoverText('documented.furca', 1),
        '```furca\nfn sub(a: Fixnum, b: Fixnum) -> Fixnum\n```\n\nSubtracts **b**.\n\n- never fails')
})

test('completion', async () => {
    assert.deepEqual(await labels('main.furca', 6), ['x', 'y', 'plus'])
    assert.deepEqual(await labels('main.furca', 4), ['Point', 'Shape', 'Cell', 'origin'])
    assert.deepEqual(await labels('main.furca', 7), ['Circle', 'Empty'])
    assert.deepEqual(await labels('main.furca', 8), ['get'])
    const names = await labels('main.furca', 9)
    for (const name of ['store', 'got', 'caps', 'start', 'Store', 'Fixnum', 'match']) assert.ok(names.includes(name), name)
    for (const name of ['near', 'last', 'origin', 'c']) assert.ok(!names.includes(name), name)
})

test('completion while typing', async () => {
    await open('typing.furca', [
        'import { ‸ } from geo.shapes', 'import geo.‸', 'fn f(p: Shape) -> Fixnum {', '    // a.‸', '    let s = "a.‸"',
        '    let q = Point(1, 2)', '    q.‸', '    g(q.‸', '}', 'fn g(n: Fixnum) = 1.‸', '',
    ].join('\n'))
    assert.deepEqual(await labels('typing.furca', 0), ['Point', 'Shape', 'Cell', 'origin'])
    assert.deepEqual(await labels('typing.furca', 1), ['shapes'])
    assert.deepEqual(await labels('typing.furca', 2), [])
    assert.deepEqual(await labels('typing.furca', 3), [])
    await open('typing2.furca', 'import { Point } from geo.shapes\nfn f(p: Point) {\n    let q = p.plus(p)\n    g(q.‸\n}\nfn h(p: Point) {\n    p.‸\n}\n')
    assert.deepEqual(await labels('typing2.furca', 0), ['x', 'y', 'plus'])
    assert.deepEqual(await labels('typing2.furca', 1), ['x', 'y', 'plus'])
})

test('document symbols', async () => {
    const symbols = await connection.sendRequest<DocumentSymbol[]>('textDocument/documentSymbol', { textDocument: { uri: uri('main.furca') } })
    const outline = symbols.map(s => [s.name, ...(s.children ?? []).map(c => c.name)].join(' '))
    assert.deepEqual(outline, ['zero', 'Store cell last on get', 'Cell_', 'area', 'boot'])
})

test('syntax errors follow the text', async () => {
    await open('broken.furca', 'fn f() -> Fixnum = 1 +\nfn g() = "a\n')
    const [first, second] = await diagnostics('broken.furca', d => d.length > 0)
    assert.equal(first.message, 'unterminated string literal; it must end on the same line, and \\n writes a line break')
    assert.equal(second.message, "a lambda is never an operand or a callee; put it in parentheses, as in '(fn (x) => x)(1)'")
    await connection.sendNotification('textDocument/didChange', {
        textDocument: { uri: uri('broken.furca'), version: 2 }, contentChanges: [{ text: 'fn f() -> Fixnum = one\n' }],
    })
    const [name] = await diagnostics('broken.furca', d => d.length === 1)
    assert.equal(name.message, "undeclared name 'one'")
    assert.deepEqual(name.range, { start: { line: 0, character: 19 }, end: { line: 0, character: 22 } })
})

test('files that change on disk', async () => {
    await writeFile(path.join(folder, 'later.furca'), 'export const answer = 42\n')
    sources.set('later.furca', 'export const answer = 42\n')
    await connection.sendNotification('workspace/didChangeWatchedFiles', { changes: [{ uri: uri('later.furca'), type: 1 }] })
    await open('user.furca', 'import { ans‸wer } from later\n')
    // Another notification may still be reading the file.
    let found: string[] = []
    for (let i = 0; i < 50 && !found[0]?.startsWith('later'); i++) found = await definitions('user.furca', 0)
    assert.deepEqual(found, ['later.furca:1:answer'])
})

// Stands in for the compiler: prints the output and ends with the status.
async function fakeCompiler(output: string, status: number, delay = 0): Promise<void> {
    const file = path.join(folder, 'fake compiler')
    await writeFile(file, `#!/bin/sh\nsleep ${delay}\necho "$@" > '${folder}/arguments'\nfile=$2\ncat >&2 <<END\n${output}\nEND\nexit ${status}\n`)
    await chmod(file, 0o755)
    Object.assign(settings, { path: 'fake compiler', arguments: ['compile'], importPaths: ['objects'] })
}

const save = (name: string) => connection.sendNotification('textDocument/didSave', { textDocument: { uri: uri(name) } })

test('compiler diagnostics on save', { skip: process.platform === 'win32' }, async () => {
    await open('checked.furca', '/* 😀 */ const a: Bool = 12\nconst b = 1\n')
    await fakeCompiler([
        "$file:1:25: error: expected 'Bool'", '/* 😀 */ const a: Bool = 12', '                         ^~',
        '$file:2:7: note: see this', 'const b = 1', '      ^', '$file: warning: about the file',
    ].join('\n'), 1)
    await save('checked.furca')
    const [error, warning, ...others] = await diagnostics('checked.furca', d => d.length > 0)
    assert.deepEqual(others, [])
    assert.equal(error.message, "expected 'Bool'")
    // The compiler counts the emoji as one, the editor as two.
    assert.deepEqual(error.range, { start: { line: 0, character: 25 }, end: { line: 0, character: 27 } })
    assert.equal(error.relatedInformation?.[0].message, 'see this')
    assert.equal(warning.message, 'about the file')

    // They go away when the text changes.
    await connection.sendNotification('textDocument/didChange', {
        textDocument: { uri: uri('checked.furca'), version: 2 }, contentChanges: [{ text: 'const a: Bool = true\n' }],
    })
    await diagnostics('checked.furca', d => d.length === 0)
})

test('without the object of an import, only that is reported', { skip: process.platform === 'win32' }, async () => {
    await open('importing.furca', 'import { x } from m\nconst y: Fixnum = x\n')
    await fakeCompiler([
        "$file:1:19: error: the module 'm' was not found: no 'm.o' in no directories (use -I)", 'import { x } from m',
        '                  ^', "$file:2:19: error: undeclared name 'x'", 'const y: Fixnum = x', '                  ^',
    ].join('\n'), 1)
    await save('importing.furca')
    const found = await diagnostics('importing.furca', d => d.length > 0)
    assert.deepEqual(found.map(d => d.message), ["the module 'm' was not found: no 'm.o' in no directories (use -I)"])
})

test('an edit stops the compiler, and nothing stays behind', { skip: process.platform === 'win32' }, async () => {
    await open('slow.furca', 'const a = 1\n')
    await fakeCompiler('$file: error: too late', 1, 1)
    await save('slow.furca')
    await new Promise(resolve => setTimeout(resolve, 300))
    await connection.sendNotification('textDocument/didChange', {
        textDocument: { uri: uri('slow.furca'), version: 2 }, contentChanges: [{ text: 'const a = 2\n' }],
    })
    await new Promise(resolve => setTimeout(resolve, 1500))
    assert.deepEqual(received.get(uri('slow.furca'))!.at(-1)!.diagnostics, [])
    assert.deepEqual(await readdir(scratch), [])
})
