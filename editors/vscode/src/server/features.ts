// The answers to the editor's questions about a position in a module.
import {
    CompletionItemKind, type CompletionItem, type DocumentSymbol, type Hover, type Location, MarkupKind, SymbolKind as DocumentSymbolKind,
} from 'vscode-languageserver/node'
import { TextDocument } from 'vscode-languageserver-textdocument'
import type { ActorMember, Decl, EventDecl, FnDecl, Handler, HandlerHead, Param } from './ast.ts'
import { documentationAt, formatTags, isDocumentation } from './doctext.ts'
import { keywords, type Range, type Token } from './lexer.ts'
import { type Analysis, builtins, type Reference, type Scope, type Sym, type SymbolKind } from './resolver.ts'
import type { Types } from './types.ts'

export type ModuleFinder = (name: string) => Analysis | undefined

const document = (a: Analysis) => TextDocument.create(a.uri, 'furca', 0, a.text)

const toRange = (d: TextDocument, r: Range) => ({ start: d.positionAt(r.start), end: d.positionAt(r.end) })

const contains = (r: Range, offset: number) => r.start <= offset && offset <= r.end

// The reference at the offset. Where two touch, the one that starts there
// counts; of nested ones, the innermost.
function referenceAt(a: Analysis, offset: number): Reference | undefined {
    return a.references.filter(r => contains(r, offset)).sort((x, y) => y.start - x.start || x.end - y.end)[0]
}

// MARK: Go to definition

export function definition(a: Analysis, offset: number, types: Types, find: ModuleFinder): Location[] {
    const reference = referenceAt(a, offset)
    if (!reference) return []
    if (reference.kind === 'module') {
        const module = find(reference.module)
        return module ? [{ uri: module.uri, range: toRange(document(module), { start: 0, end: 0 }) }] : []
    }
    return [...new Set(types.resolve(a, reference))].filter(s => s.kind !== 'builtin')
        .map(s => ({ uri: s.module.uri, range: toRange(document(s.module), s.nameRange) }))
}

// MARK: Hover

// The predefined types (grammar §4.10).
const builtinDocs: Record<string, string> = {
    Any: 'The type of a value that the compiler knows nothing about. An `is` pattern narrows it.',
    Bool: '`true` or `false`.',
    Fixnum: 'An integer of the width of the target.',
    Char: 'A code point, which is a `Fixnum`.',
    String: 'A list of code points, `List<Fixnum>`.',
    Symbol: 'An interned atom such as `#name`, compared by identity.',
    Pair: 'A pair of a head and a tail.',
    List: 'A list, also written `[T]`.',
    Dict: 'A dictionary, also written `[K: V]`. A lookup gives `V?`.',
    Actor: 'A capability for any actor. It accepts any message, and a reply awaited from it is an `Any`.',
    Behavior: 'Code plus state that is not yet an actor. `create` turns a `Behavior<P>` into a `P`.',
    Requestor: 'An actor that takes `to_cancel,callback,input` and replies `#t,output` or `#f,error`.',
    Service: 'An actor that takes a customer and a request, and replies to the customer.',
    Sponsor: 'Limits the memory, events and cycles of the messages sent under it.',
    Type: 'The type of a custom type.',
    Undef: 'The type of `undef`.',
}
const builtinParameters: Record<string, string> = {
    Pair: '<H, T>', List: '<T>', Dict: '<K, V>', Behavior: '<P>', Requestor: '<I, O>', Service: '<A, R>',
}

export function hover(a: Analysis, offset: number, types: Types, find: ModuleFinder): Hover | undefined {
    const reference = referenceAt(a, offset)
    if (!reference) return undefined
    let value: string
    if (reference.kind === 'module') {
        const module = find(reference.module)
        value = fenced(`module ${reference.module}`) + (module ? paragraph(moduleComment(module)) : '')
    } else {
        const symbols = [...new Set(types.resolve(a, reference))]
        if (!symbols.length) return undefined
        value = symbols.map(s => fenced(signature(s, types)) + paragraph(documentation(s))).join('\n\n---\n\n')
    }
    return { contents: { kind: MarkupKind.Markdown, value }, range: toRange(document(a), reference) }
}

const fenced = (code: string) => '```furca\n' + code + '\n```'
const paragraph = (text: string) => text && '\n\n' + text

export function signature(sym: Sym, types: Types): string {
    // The head without its comments, on one line.
    const { module, head } = sym
    const tokens = module.tokens.filter(t => t.start >= head.start && t.end <= head.end && t.end > t.start)
    let text = ''
    tokens.forEach((t, i) => {
        const gap = i > 0 && t.start > tokens[i - 1].end
        const opensList = i > 0 && t.newline && ['(', '['].includes(tokens[i - 1].kind)
        const closesList = t.newline && [')', ']'].includes(t.kind)
        if (closesList) text = text.replace(/,$/, '')
        text += (gap && !opensList && !closesList ? ' ' : '') + module.text.slice(t.start, t.end)
    })
    const exported = sym.exported ? 'export ' : ''
    const typed = (keyword: string) => {
        if (sym.type) return `${keyword}${text}`
        const type = types.describe(types.valueType(sym))
        return `${keyword}${text}${type ? `: ${type}` : ''}`
    }
    switch (sym.kind) {
        case 'builtin': return `type ${sym.name}${builtinParameters[sym.name] ?? ''}`
        case 'constant': return exported + typed('')
        case 'variable': {
            const type = types.describe(types.valueType(sym))
            return `${sym.mutable ? 'var' : 'let'} ${sym.name}${type ? `: ${type}` : ''}`
        }
        case 'parameter': case 'state parameter': return typed('')
        // Of a field in an actor or mixin, the head is the declaration.
        case 'field': return text
        case 'case': return `case ${sym.parent!.name}.${text}`
        case 'type parameter': return `<${text}>`
        case 'module': return `module ${sym.importFrom ?? sym.name}`
        case 'import': return `import ${text}`
        default: return exported + text
    }
}

export function documentation(sym: Sym): string {
    if (sym.kind === 'builtin') return builtinDocs[sym.name]
    if (['module', 'import', 'variable', 'type parameter'].includes(sym.kind)) return ''
    const text = documentationAt(sym.module, sym.head.start, sym.kind === 'case')
    return text === undefined ? commentAt(sym.module, sym.head.start) : formatTags(text)
}

const lineStart = (text: string, offset: number) => text.lastIndexOf('\n', offset - 1) + 1

// The ordinary comment lines right above the line of the offset. A line such
// as `// MARK: Types` is a heading of the file and not a comment on what
// follows.
function commentAt(a: Analysis, offset: number): string {
    const lines: string[] = []
    let line = lineStart(a.text, offset)
    while (line > 0) {
        const previous = lineStart(a.text, line - 1)
        const comment = a.comments.find(c => c.start >= previous && c.start < line)
        const text = a.text.slice(previous, line).trim()
        if (!comment || !text.startsWith('//') || text.startsWith('// MARK:') || isDocumentation(text)) break
        lines.unshift(text.replace(/^\/\/ ?/, ''))
        line = previous
    }
    return lines.join('\n')
}

// The comment at the top of the module.
function moduleComment(a: Analysis): string {
    const lines = a.text.split(/\r?\n/)
    const end = lines.findIndex(l => !l.startsWith('//') || isDocumentation(l))
    return lines.slice(0, end < 0 ? lines.length : end).map(l => l.replace(/^\/\/ ?/, '')).join('\n')
}

// MARK: Completion

const completionKinds: Record<SymbolKind, CompletionItemKind> = {
    builtin: CompletionItemKind.Class, constant: CompletionItemKind.Constant, function: CompletionItemKind.Function,
    record: CompletionItemKind.Struct, enum: CompletionItemKind.Enum, case: CompletionItemKind.EnumMember,
    protocol: CompletionItemKind.Interface, projection: CompletionItemKind.Interface, actor: CompletionItemKind.Class,
    mixin: CompletionItemKind.Class, alias: CompletionItemKind.Class, 'type parameter': CompletionItemKind.TypeParameter,
    parameter: CompletionItemKind.Variable, variable: CompletionItemKind.Variable, field: CompletionItemKind.Field,
    'state parameter': CompletionItemKind.Field, handler: CompletionItemKind.Method, event: CompletionItemKind.Event,
    module: CompletionItemKind.Module, import: CompletionItemKind.Reference,
}

export function completion(a: Analysis, offset: number, types: Types, modules: () => string[]): CompletionItem[] {
    if (a.comments.some(c => c.start < offset && (offset < c.end || (offset === c.end && a.text.startsWith('//', c.start))))) return []
    const tokens = a.tokens.filter(t => t.end > t.start && t.start < offset)
    // The word under the cursor is what the completion replaces.
    if (tokens.length && tokens.at(-1)!.end >= offset && isWord(a, tokens.at(-1)!)) tokens.pop()
    const last = tokens.at(-1)
    if (last && last.end > offset - (last.kind === 'invalid' ? 1 : 0) && isLiteral(a, last)) return []

    const importing = importAt(a, tokens)
    if (importing?.at === 'module') return modulePaths(modules(), importing.prefix)
    if (importing?.at === 'names') {
        return importing.module ? symbolItems(types.exportsOf(importing.module, a.uri), types) : []
    }
    if (last?.kind === '.') return symbolItems(membersAt(a, tokens, offset, types), types)
    const words = keywords.map(label => ({ label, kind: CompletionItemKind.Keyword }))
    return [...symbolItems(visible(a, offset), types), ...words]
}

const isWord = (a: Analysis, t: Token) => /^[A-Za-z_][A-Za-z0-9_]*$/.test(a.text.slice(t.start, t.end))
// A number, or a string, character, quoted name or symbol.
const isLiteral = (a: Analysis, t: Token) => /^[0-9"'`#]/.test(a.text.slice(t.start, t.end))

function symbolItems(symbols: Sym[], types: Types): CompletionItem[] {
    const items = new Map<string, CompletionItem>()
    for (const declared of symbols) {
        if (items.has(declared.name)) continue
        const sym = types.imported(declared)[0]
        const documentationText = documentation(sym)
        items.set(declared.name, {
            label: declared.name,
            kind: completionKinds[sym.kind],
            detail: signature(sym, types),
            documentation: documentationText ? { kind: MarkupKind.Markdown, value: documentationText } : undefined,
            // A name that is no identifier is quoted.
            insertText: /^[A-Za-z_][A-Za-z0-9_]*$/.test(declared.name) && !keywords.includes(declared.name)
                ? undefined : `\`${declared.name}\``,
        })
    }
    return [...items.values()]
}

// The names in scope at the offset, the innermost first.
function visible(a: Analysis, offset: number): Sym[] {
    let scope: Scope = a.root
    for (;;) {
        const inner = scope.children.find(c => c.start < offset && offset < c.end)
        if (!inner) break
        scope = inner
    }
    const symbols: Sym[] = []
    for (let s: Scope | undefined = scope; s; s = s.parent) {
        symbols.push(...s.entries.filter(e => e.from <= offset).map(e => e.sym).reverse())
    }
    return [...symbols, ...builtins.values()]
}

function membersAt(a: Analysis, tokens: Token[], offset: number, types: Types): Sym[] {
    const member = a.members.get(tokens.at(-1)!.start)
    if (member) return types.membersAfter(a, member.target)
    // In a type or pattern: `Shape.` or `module.`, after no other name.
    const [before, name] = tokens.slice(-3, -1)
    if (!name || before?.kind === '.' || !['lower', 'upper'].includes(name.kind)) return []
    const sym = visible(a, offset).find(s => s.name === name.text)
    return sym ? types.staticMembers(types.imported(sym)[0]) : []
}

type ImportPlace = { at: 'module'; prefix: string } | { at: 'names'; module?: string }

// Where in an import declaration the text after `tokens` stands, if it does.
function importAt(a: Analysis, tokens: Token[]): ImportPlace | undefined {
    const start = tokens.findLastIndex(t => t.kind === 'import')
    if (start < 0) return undefined
    const taken = tokens.slice(start + 1)
    const path = (ts: Token[]) => ts.every((t, i) => t.kind === (i % 2 ? '.' : 'lower'))
        ? ts.map(t => t.kind === '.' ? '.' : t.text).join('') : undefined
    const from = taken.findIndex(t => t.kind === 'from')
    if (from >= 0 || taken[0]?.kind !== '{') {
        const segments = taken.slice(from + 1)
        const prefix = path(segments)
        const complete = segments.length > 0 && segments.at(-1)!.kind !== '.'
        return prefix === undefined || complete ? undefined : { at: 'module', prefix }
    }
    if (taken.some(t => t.kind === '}')) return { at: 'names' }
    // The module is named after the list, on the same declaration.
    const rest = a.tokens.slice(a.tokens.indexOf(taken.at(-1)!) + 1)
    const end = rest.findIndex(t => t.kind === 'from')
    if (end < 0 || rest.slice(0, end).some(t => t.kind === 'import')) return { at: 'names' }
    const after = rest.slice(end + 1)
    const module = path(after.slice(0, after.findIndex(t => t.kind !== 'lower' && t.kind !== '.')))
    return { at: 'names', module }
}

// The next segments of the module paths that start with `prefix`.
function modulePaths(modules: string[], prefix: string): CompletionItem[] {
    const segments = modules.filter(m => m.startsWith(prefix)).map(m => m.slice(prefix.length).split('.')[0])
    return [...new Set(segments)].map(label => ({ label, kind: CompletionItemKind.Module }))
}

// MARK: Document symbols

const declarationKinds: Record<Decl['kind'], DocumentSymbolKind> = {
    const: DocumentSymbolKind.Constant, alias: DocumentSymbolKind.Class, fn: DocumentSymbolKind.Function,
    record: DocumentSymbolKind.Struct, enum: DocumentSymbolKind.Enum, protocol: DocumentSymbolKind.Interface,
    projection: DocumentSymbolKind.Interface, actor: DocumentSymbolKind.Class, mixin: DocumentSymbolKind.Class,
    boot: DocumentSymbolKind.Function, test: DocumentSymbolKind.Function,
}

export function documentSymbols(a: Analysis): DocumentSymbol[] {
    const d = document(a)
    const text = (r: Range) => a.text.slice(r.start, r.end).replace(/\s+/g, ' ')
    const node = (name: string, kind: DocumentSymbolKind, whole: Range, selection: Range, children?: DocumentSymbol[]): DocumentSymbol =>
        ({ name, kind, range: toRange(d, whole), selectionRange: toRange(d, selection), children })
    const fields = (params: Param[] | undefined) =>
        (params ?? []).map(p => node(p.name.name, DocumentSymbolKind.Field, p, p.name))
    const headName = (head: HandlerHead): Range => head.kind === 'pattern' ? head.pattern
        : head.kind === 'event' ? { start: head.source.start, end: head.name.end } : head.name
    const member = (m: ActorMember | EventDecl | FnDecl | Handler): DocumentSymbol => {
        switch (m.kind) {
            case 'fn': return node(m.name.name, DocumentSymbolKind.Method, m, m.name)
            case 'field': return node(m.name.name, DocumentSymbolKind.Field, m, m.name)
            case 'event': return node(m.name.name, DocumentSymbolKind.Event, m, m.name)
            case 'handler': return node(`on ${text(headName(m.head))}`, DocumentSymbolKind.Method, m, headName(m.head))
        }
    }
    const children = (decl: Decl): DocumentSymbol[] => {
        switch (decl.kind) {
            case 'record': return [...fields(decl.fields), ...decl.methods.map(member)]
            case 'enum': return [
                ...decl.cases.map(c => node(c.name.name, DocumentSymbolKind.EnumMember, c, c.name)),
                ...decl.methods.map(member),
            ]
            case 'protocol': case 'mixin': return decl.members.map(member)
            case 'actor': return [...fields(decl.params), ...decl.members.map(member)]
            default: return []
        }
    }
    return a.decls.map(decl => {
        const kind = declarationKinds[decl.kind]
        if (decl.kind === 'boot') return node('boot', kind, decl, { start: decl.start, end: decl.start + 'boot'.length })
        const name = decl.kind === 'test' ? `test ${text(decl.name)}` : decl.name.name
        return node(name, kind, decl, decl.name, children(decl))
    })
}
