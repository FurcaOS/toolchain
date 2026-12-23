// Declares the names of a module in their scopes and resolves the uses of
// names, by the scope rules of the compiler (compile/furca/compile/resolve.furca).
// The result depends on this module's text alone: what an imported name or
// `x.member` stands for is left to types.ts, which knows the other modules.
import type {
    ActorMember, Argument, Block, CallExpr, Condition, ConstructorPattern, Decl, Expr, FnBody, FnDecl, Handler,
    Ident, ImportDecl, MemberExpr, NamedType, Param, Pattern, Stmt, TypeExpr, TypeParam,
} from './ast.ts'
import type { Range, SyntaxError, Token } from './lexer.ts'
import { parse } from './parser.ts'

export type SymbolKind =
    | 'builtin' | 'constant' | 'function' | 'record' | 'enum' | 'case' | 'protocol' | 'projection' | 'actor'
    | 'mixin' | 'alias' | 'type parameter' | 'parameter' | 'variable' | 'field' | 'state parameter' | 'handler'
    | 'event' | 'module' | 'import'

// Where the type of a variable without a type annotation comes from.
export type TypeSource =
    | { from: 'type'; type: TypeExpr }
    | { from: 'expr'; expr: Expr }
    // An element of a list, or the i-th of a tuple.
    | { from: 'element'; of: TypeSource }
    | { from: 'component'; of: TypeSource; index: number }
    // The argument of a constructor pattern, by label or position.
    | { from: 'argument'; of: TypeSource; pattern: ConstructorPattern; index: number; label?: string }
    // The value that a constructor pattern matched.
    | { from: 'constructor'; of: TypeSource; pattern: ConstructorPattern }
    | { from: 'unknown' }

export interface Sym {
    kind: SymbolKind
    name: string
    // The name in the declaration.
    nameRange: Range
    // The part of the declaration that a hover shows.
    head: Range
    module: Analysis
    parent?: Sym
    mutable?: boolean
    exported?: boolean
    members: Sym[]
    typeParams: Sym[]
    params: Sym[]
    conformances: NamedType[]
    mixins: NamedType[]
    bounds: NamedType[]
    // The type of a value, the result of a function, or what an alias names.
    type?: TypeExpr
    source?: TypeSource
    body?: FnBody
    // The actor or protocol that a projection projects, and its members.
    base?: NamedType
    baseMembers?: string[]
    // For an import: the module, undefined in another language, and the name
    // that is imported.
    importFrom?: string
    importName?: string
}

export interface Scope extends Range {
    parent?: Scope
    children: Scope[]
    // `from` is the offset from which on a name is visible.
    entries: { sym: Sym; from: number }[]
}

// A use of a name whose meaning types.ts finds out.
export type Reference = Range & (
    | { kind: 'symbols'; symbols: Sym[] }
    // `imported` of `import { imported as x } from module`.
    | { kind: 'export'; module: string; name: string; fallback: Sym }
    | { kind: 'module'; module: string }
    | { kind: 'member'; expr: MemberExpr }
    | { kind: 'typeMember'; module: Sym[]; name: string }
    // A segment of a path in a pattern.
    | { kind: 'pattern'; pattern: ConstructorPattern; subject: TypeSource; index: number }
    | { kind: 'tag'; owner: Sym[]; name: string }
    | { kind: 'argumentLabel'; call: CallExpr; label: string }
    | { kind: 'patternLabel'; pattern: ConstructorPattern; subject: TypeSource; label: string }
    // `on source.name(…)`, `emit name(…)` and the members of a projection.
    | { kind: 'event'; source: Sym[]; name: string }
    | { kind: 'emit'; actor?: Sym; name: string }
    | { kind: 'projected'; projection: Sym; name: string }
)

export interface Analysis {
    uri: string
    text: string
    tokens: Token[]
    comments: Range[]
    imports: ImportDecl[]
    decls: Decl[]
    syntaxErrors: SyntaxError[]
    nameErrors: SyntaxError[]
    // The symbols of the top level by name; several for overloads.
    top: Map<string, Sym[]>
    root: Scope
    // In the order of their positions.
    references: Reference[]
    // The symbols of names in expressions and types.
    symbolsOf: Map<Ident, Sym[]>
    // The first symbol of a constructor pattern's path, when it is in scope.
    patternRoots: Map<ConstructorPattern, Sym[]>
    // The types of the values that patterns and `self` are resolved with.
    members: Map<number, MemberExpr>
    selfOf: Map<Expr, Sym>
}

export const builtinNames = [
    'Any', 'Bool', 'Fixnum', 'Char', 'String', 'Symbol', 'Pair', 'List', 'Dict', 'Actor', 'Behavior', 'Requestor',
    'Service', 'Sponsor', 'Type', 'Undef',
]

const typeKinds = new Set<SymbolKind>([
    'builtin', 'record', 'enum', 'protocol', 'projection', 'actor', 'mixin', 'alias', 'type parameter',
])
export const isType = (sym: Sym) => typeKinds.has(sym.kind)

const nowhere: Range = { start: 0, end: 0 }

function emptyAnalysis(uri: string, text: string): Analysis {
    return {
        uri, text, tokens: [], comments: [], imports: [], decls: [], syntaxErrors: [], nameErrors: [], top: new Map(),
        root: { start: 0, end: text.length, children: [], entries: [] }, references: [], symbolsOf: new Map(),
        patternRoots: new Map(), members: new Map(), selfOf: new Map(),
    }
}

function newSym(kind: SymbolKind, name: string, nameRange: Range, head: Range, module: Analysis): Sym {
    return {
        kind, name, nameRange, head, module, members: [], typeParams: [], params: [], conformances: [], mixins: [],
        bounds: [],
    }
}

const prelude = emptyAnalysis('', '')
export const builtins = new Map(builtinNames.map(name => [name, newSym('builtin', name, nowhere, nowhere, prelude)]))

export function analyze(uri: string, text: string): Analysis {
    const { module, tokens, comments, errors } = parse(text)
    const analysis: Analysis = {
        ...emptyAnalysis(uri, text), tokens, comments, imports: module.imports, syntaxErrors: errors,
        decls: module.items.map(item => item.decl),
    }
    const resolver = new Resolver(analysis)
    module.imports.forEach(i => resolver.import(i))
    const symbols = module.items.map(item => resolver.declareTopLevel(item.decl, item.exported))
    module.items.forEach((item, i) => resolver.declaration(item.decl, symbols[i]))
    analysis.references.sort((a, b) => a.start - b.start)
    return analysis
}

export const moduleName = (path: Ident[]) => path.map(segment => segment.name).join('.')

class Resolver {
    private readonly analysis: Analysis
    private scope: Scope
    // The actor, record, enum, protocol or mixin around the current place.
    private owner: Sym | undefined
    // Whether names may come from a mixin that is not in this file.
    private foreignMixins = false

    constructor(analysis: Analysis) {
        this.analysis = analysis
        this.scope = analysis.root
    }

    // MARK: Scopes

    private scoped(range: Range, body: () => void): void {
        const parent = this.scope
        this.scope = { start: range.start, end: range.end, parent, children: [], entries: [] }
        parent.children.push(this.scope)
        body()
        this.scope = parent
    }

    private enter(sym: Sym, from = this.scope.start): Sym {
        this.scope.entries.push({ sym, from })
        return sym
    }

    private lookup(name: string): Sym[] | undefined {
        for (let scope: Scope | undefined = this.scope; scope; scope = scope.parent) {
            const found = scope.entries.filter(e => e.sym.name === name).map(e => e.sym)
            if (found.length) return found
        }
        const builtin = builtins.get(name)
        return builtin && [builtin]
    }

    private symbol(kind: SymbolKind, name: Ident, head: Range, details: Partial<Sym> = {}): Sym {
        const sym = Object.assign(newSym(kind, name.name, name, head, this.analysis), details)
        this.refer(name, [sym])
        return sym
    }

    private refer(at: Range, symbols: Sym[]): void {
        this.reference(at, { kind: 'symbols', symbols })
    }

    private reference(at: Range, reference: DistributiveOmit<Reference, 'start' | 'end'>): void {
        this.analysis.references.push({ ...reference, start: at.start, end: at.end } as Reference)
    }

    private error(message: string, at: Range): void {
        this.analysis.nameErrors.push({ message, start: at.start, end: at.end })
    }

    private use(name: Ident, wantType = false): Sym[] {
        const found = this.lookup(name.name)
        if (!found) {
            if (!this.foreignMixins) this.error(`undeclared ${wantType ? 'type' : 'name'} '${name.name}'`, name)
            return []
        }
        // An imported name may be a type of its module.
        if (wantType && !isType(found[0]) && found[0].kind !== 'import') this.error(`'${name.name}' is not a type`, name)
        this.analysis.symbolsOf.set(name, found)
        this.refer(name, found)
        return found
    }

    // MARK: Imports

    import(decl: ImportDecl): void {
        const module = decl.source && moduleName(decl.source)
        if (module !== undefined) {
            this.reference({ start: decl.source![0].start, end: decl.source!.at(-1)!.end }, { kind: 'module', module })
        }
        if (decl.kind === 'whole') {
            const sym = newSym('module', decl.local.name, decl.local, decl, this.analysis)
            sym.importFrom = module
            this.enter(sym)
            // The local name of `import a.b` is a part of its path.
            if (!decl.source?.includes(decl.local)) this.refer(decl.local, [sym])
            return
        }
        for (const item of decl.items) {
            const local = item.alias ?? item.name
            const sym = newSym('import', local.name, local, item, this.analysis)
            sym.type = item.type
            sym.importFrom = module
            sym.importName = item.name.name
            this.type(item.type)
            this.enter(sym)
            for (const at of item.alias ? [item.name, item.alias] : [item.name]) {
                if (module === undefined) this.refer(at, [sym])
                else this.reference(at, { kind: 'export', module, name: item.name.name, fallback: sym })
            }
        }
    }

    // MARK: Declarations

    // Declares the name of a top-level declaration and its members.
    declareTopLevel(decl: Decl, exported: boolean): Sym | undefined {
        if (decl.kind === 'boot' || decl.kind === 'test') return undefined
        const head = { start: decl.start, end: decl.headEnd }
        const kind = decl.kind === 'const' ? 'constant' : decl.kind === 'fn' ? 'function' : decl.kind
        const sym = this.enter(this.symbol(kind, decl.name, head, { exported }))
        const top = this.analysis.top
        top.set(sym.name, [...(top.get(sym.name) ?? []), sym])
        const member = (m: Sym) => {
            m.parent = sym
            sym.members.push(m)
        }
        const params = (kind: SymbolKind, list: Param[]) => list.map(p => this.param(kind, p))
        switch (decl.kind) {
            case 'const':
                sym.type = decl.type
                sym.source = { from: 'expr', expr: decl.value }
                break
            case 'fn': this.functionDetails(sym, decl); break
            case 'alias': sym.type = decl.type; break
            case 'record':
                sym.params = params('field', decl.fields ?? [])
                sym.params.forEach(member)
                decl.methods.forEach(m => member(this.functionSymbol(m)))
                break
            case 'enum':
                for (const c of decl.cases) {
                    const fields = c.fields && params('field', c.fields)
                    member(this.symbol('case', c.name, c, { params: fields ?? [] }))
                }
                decl.methods.forEach(m => member(this.functionSymbol(m)))
                break
            case 'protocol':
                for (const m of decl.members) {
                    if (m.kind === 'event') {
                        member(this.symbol('event', m.name, { start: m.start, end: m.headEnd }))
                    } else {
                        this.memberSymbols(m).forEach(member)
                    }
                }
                break
            case 'projection':
                sym.base = decl.base
                sym.baseMembers = decl.members.map(m => m.name)
                break
            case 'actor':
                sym.params = params('state parameter', decl.params)
                sym.params.forEach(member)
                sym.mixins = decl.mixins
                decl.members.flatMap(m => this.memberSymbols(m)).forEach(member)
                break
            case 'mixin':
                decl.members.flatMap(m => this.memberSymbols(m)).forEach(member)
                break
        }
        if ('conformances' in decl) sym.conformances = decl.conformances
        return sym
    }

    private param(kind: SymbolKind, param: Param): Sym {
        return this.symbol(kind, param.name, param, { type: param.type, mutable: param.binding === 'var' })
    }

    private functionSymbol(decl: FnDecl): Sym {
        const sym = this.symbol('function', decl.name, { start: decl.start, end: decl.headEnd })
        this.functionDetails(sym, decl)
        return sym
    }

    private functionDetails(sym: Sym, decl: FnDecl): void {
        sym.type = decl.returnType
        sym.body = decl.body
    }

    // The symbol of a field, method or selector handler; none for others.
    private memberSymbols(member: ActorMember): Sym[] {
        if (member.kind === 'fn') return [this.functionSymbol(member)]
        if (member.kind === 'field') {
            const value: TypeSource = { from: 'expr', expr: member.value }
            return [this.symbol('field', member.name, member, { type: member.type, source: value, mutable: member.mutable })]
        }
        if (member.head.kind !== 'selector') return []
        const head = { start: member.start, end: member.headEnd }
        return [this.symbol('handler', member.head.name, head, { type: member.head.returnType })]
    }

    // Resolves what a top-level declaration holds.
    declaration(decl: Decl, sym: Sym | undefined): void {
        if (decl.kind === 'const') {
            this.type(decl.type)
            this.expr(decl.value)
            return
        }
        if (decl.kind === 'fn') {
            this.function(decl, sym!)
            return
        }
        this.scoped(decl, () => {
            if (decl.kind === 'boot' || decl.kind === 'test') {
                if (decl.parameter) this.pattern(decl.parameter, { from: 'unknown' })
                this.block(decl.body)
                return
            }
            this.typeParams(decl.typeParams, sym!)
            switch (decl.kind) {
                case 'alias': this.type(decl.type); break
                case 'projection':
                    this.type(decl.base)
                    decl.members.forEach(m => this.reference(m, { kind: 'projected', projection: sym!, name: m.name }))
                    break
                case 'record': this.record(decl, sym!); break
                case 'enum': this.enum(decl, sym!); break
                case 'protocol':
                    decl.conformances.forEach(t => this.type(t))
                    this.membersOf(decl, sym!, ['function'], () => {
                        for (const m of decl.members) {
                            if (m.kind === 'fn') this.function(m, sym!.members.find(s => s.nameRange === m.name)!)
                            else if (m.kind === 'handler') this.handler(m)
                            else this.scoped(m, () => this.params(m.params))
                        }
                    })
                    break
                case 'actor': case 'mixin': this.actor(decl, sym!); break
            }
        })
    }

    private record(decl: Decl & { kind: 'record' }, sym: Sym): void {
        decl.fields?.forEach(f => this.paramParts(f))
        decl.conformances.forEach(t => this.type(t))
        this.membersOf(decl, sym, ['field', 'function'], () => this.methods(decl.methods, sym))
    }

    private enum(decl: Decl & { kind: 'enum' }, sym: Sym): void {
        decl.cases.forEach(c => c.fields?.forEach(f => this.paramParts(f)))
        decl.conformances.forEach(t => this.type(t))
        this.membersOf(decl, sym, ['case', 'function'], () => this.methods(decl.methods, sym))
    }

    private methods(methods: FnDecl[], owner: Sym): void {
        for (const m of methods) this.function(m, owner.members.find(s => s.nameRange === m.name)!)
    }

    private actor(decl: Decl & { kind: 'actor' | 'mixin' }, sym: Sym): void {
        if (decl.kind === 'actor') decl.params.forEach(p => this.paramParts(p))
        decl.conformances.forEach(t => this.type(t))
        const mixins = decl.kind === 'actor' ? decl.mixins : []
        mixins.forEach(t => this.type(t))
        const before = this.foreignMixins
        const kinds: SymbolKind[] = ['state parameter', 'field', 'function']
        this.membersOf(decl, sym, kinds, () => {
            // The actor's own definitions replace those of its mixins.
            for (const mixin of mixins) {
                const target = this.analysis.symbolsOf.get(mixin.name)?.[0]
                if (target?.kind !== 'mixin') this.foreignMixins = true
                for (const m of target?.members ?? []) {
                    const known = this.scope.entries.some(e => e.sym.name === m.name)
                    if (kinds.includes(m.kind) && !known) this.enter(m)
                }
            }
            this.actorMembers(decl.members, sym.members)
        })
        this.foreignMixins = before
    }

    // A scope with the members of the given kinds.
    private membersOf(range: Range, sym: Sym, kinds: SymbolKind[], body: () => void): void {
        const outer = this.owner
        this.owner = sym
        this.scoped(range, () => {
            sym.members.filter(m => kinds.includes(m.kind)).forEach(m => this.enter(m))
            body()
        })
        this.owner = outer
    }

    private actorMembers(members: ActorMember[], symbols: Sym[]): void {
        for (const m of members) {
            if (m.kind === 'field') {
                this.type(m.type)
                this.expr(m.value)
            } else if (m.kind === 'fn') {
                this.function(m, symbols.find(s => s.nameRange === m.name)!)
            } else {
                this.handler(m)
            }
        }
    }

    private typeParams(params: TypeParam[], owner: Sym): void {
        owner.typeParams = params.map(p => this.enter(this.symbol('type parameter', p.name, p, { bounds: p.bounds })))
        params.forEach(p => p.bounds.forEach(b => this.type(b)))
    }

    // The type and default value are resolved outside the parameters' scope.
    private paramParts(p: Param): void {
        this.type(p.type)
        if (p.defaultValue) this.expr(p.defaultValue)
    }

    private params(params: Param[]): Sym[] {
        return params.map(p => {
            this.paramParts(p)
            return this.enter(this.param('parameter', p), p.end)
        })
    }

    private function(decl: FnDecl, sym: Sym): void {
        this.scoped(decl, () => {
            this.typeParams(decl.typeParams, sym)
            sym.params = this.params(decl.params)
            this.type(decl.returnType)
            if (decl.body) this.body(decl.body)
        })
    }

    private body(body: FnBody): void {
        if ('block' in body) this.block(body.block)
        else this.expr(body.expr)
    }

    private handler(h: Handler): void {
        this.scoped(h, () => {
            if (h.head.kind === 'pattern') {
                this.pattern(h.head.pattern, { from: 'unknown' })
            } else if (h.head.kind === 'event') {
                const source = this.use(h.head.source)
                this.reference(h.head.name, { kind: 'event', source, name: h.head.name.name })
                this.params(h.head.params)
            } else {
                const name = h.head.name
                const params = this.params(h.head.params)
                const sym = this.owner?.members.find(m => m.nameRange === name)
                if (sym) sym.params = params
                this.type(h.head.returnType)
            }
            if (h.guard) this.expr(h.guard)
            if (h.body) this.block(h.body)
        })
    }

    // MARK: Types

    private type(t: TypeExpr | undefined): void {
        switch (t?.kind) {
            case 'named': this.namedType(t); break
            case 'function': t.params.forEach(p => this.type(p)); this.type(t.result); break
            case 'optional': this.type(t.inner); break
            case 'list': this.type(t.element); break
            case 'tuple': t.elements.forEach(e => this.type(e)); break
            case 'dict': this.type(t.key); this.type(t.value); break
            case 'error': t.children.forEach(c => this.type(c)); break
        }
    }

    private namedType(t: NamedType): void {
        t.args.forEach(a => this.type(a))
        if (!t.path.length) {
            this.use(t.name, true)
            return
        }
        const first = t.path[0]
        const module = this.lookup(first.name)
        if (!module) {
            this.error(`cannot find the module '${first.name}' in scope`, first)
        } else if (module[0].kind !== 'module') {
            this.error(`'${first.name}' is not a module`, first)
        } else {
            this.refer(first, module)
            this.analysis.symbolsOf.set(first, module)
            if (t.path.length === 1) this.reference(t.name, { kind: 'typeMember', module, name: t.name.name })
        }
    }

    // MARK: Statements

    private block(b: Block): void {
        this.scoped(b, () => b.statements.forEach(s => this.statement(s)))
    }

    private statement(s: Stmt): void {
        switch (s.kind) {
            case 'let':
                this.expr(s.value)
                this.type(s.type)
                this.pattern(s.pattern, s.type ? { from: 'type', type: s.type } : { from: 'expr', expr: s.value }, s.end)
                break
            case 'var': {
                this.expr(s.value)
                this.type(s.type)
                const source: TypeSource = { from: 'expr', expr: s.value }
                const head = { start: s.start, end: s.type?.end ?? s.name.end }
                this.enter(this.symbol('variable', s.name, head, { type: s.type, source, mutable: true }), s.end)
                break
            }
            case 'assign': this.use(s.target); this.expr(s.value); break
            case 'keyword': this.optional(s.value); break
            case 'expr': this.expr(s.value); break
            case 'send': this.expr(s.message); this.optional(s.receiver); this.optional(s.sponsor); break
            case 'emit':
                this.reference(s.name, { kind: 'emit', actor: this.owner, name: s.name.name })
                s.args.forEach(a => this.expr(a.value))
                break
            case 'while':
                this.scoped(s, () => {
                    this.condition(s.condition)
                    this.block(s.body)
                })
                break
            case 'for':
                this.expr(s.sequence)
                this.scoped({ start: s.sequence.end, end: s.end }, () => {
                    this.pattern(s.pattern, { from: 'element', of: { from: 'expr', expr: s.sequence } })
                    this.block(s.body)
                })
                break
            case 'fn': {
                const sym = this.enter(this.functionSymbol(s.decl), s.start)
                this.function(s.decl, sym)
                break
            }
        }
    }

    private condition(c: Condition): void {
        this.expr(c.value)
        if (c.pattern) this.pattern(c.pattern, { from: 'expr', expr: c.value }, c.value.end)
    }

    // MARK: Expressions

    private optional(e: Expr | undefined): void {
        if (e) this.expr(e)
    }

    private args(args: Argument[]): void {
        args.forEach(a => this.expr(a.value))
    }

    private expr(e: Expr): void {
        switch (e.kind) {
            case 'literal': break
            case 'self': if (this.owner) this.analysis.selfOf.set(e, this.owner); break
            case 'name': this.use(e.name); break
            case 'unary': this.expr(e.operand); break
            case 'paren': this.expr(e.inner); break
            case 'binary': this.expr(e.left); this.expr(e.right); break
            case 'index': this.expr(e.target); this.expr(e.key); break
            case 'is': this.expr(e.value); this.type(e.type); break
            case 'call':
                this.expr(e.callee)
                this.args(e.args)
                for (const { label } of e.args) {
                    if (label) this.reference(label, { kind: 'argumentLabel', call: e, label: label.name })
                }
                break
            case 'member':
                this.expr(e.target)
                this.analysis.members.set(e.dot, e)
                if (e.name) this.reference(e.name, { kind: 'member', expr: e })
                break
            case 'tuple': e.elements.forEach(x => this.expr(x)); break
            case 'list': e.elements.forEach(x => this.expr(x)); this.optional(e.rest); break
            case 'dict':
                for (const { key, value } of e.entries) {
                    this.expr(key)
                    this.expr(value)
                }
                break
            case 'block': this.block(e.block); break
            case 'if':
                this.scoped({ start: e.condition.value.start, end: e.then.end }, () => {
                    this.condition(e.condition)
                    this.block(e.then)
                })
                this.optional(e.otherwise)
                break
            case 'match':
                this.expr(e.subject)
                for (const arm of e.arms) {
                    this.scoped(arm, () => {
                        this.pattern(arm.pattern, { from: 'expr', expr: e.subject })
                        this.optional(arm.guard)
                        this.expr(arm.body)
                    })
                }
                break
            case 'behavior': this.behavior(e.members, e); break
            case 'lambda':
                this.scoped(e, () => {
                    this.params(e.params)
                    this.type(e.returnType)
                    this.body(e.body)
                })
                break
            case 'await':
                this.expr(e.operand)
                if (e.failure) {
                    const { binding, block } = e.failure
                    this.scoped(block, () => {
                        if (binding) this.enter(this.symbol('variable', binding, binding))
                        this.block(block)
                    })
                }
                break
            case 'error': e.children.forEach(c => this.expr(c)); break
        }
    }

    private behavior(members: ActorMember[], range: Range): void {
        const outer = this.owner
        const sym = newSym('actor', '', range, range, this.analysis)
        sym.members = members.flatMap(m => this.memberSymbols(m))
        this.owner = sym
        this.scoped(range, () => {
            sym.members.filter(m => m.kind !== 'handler').forEach(m => this.enter(m))
            this.actorMembers(members, sym.members)
        })
        this.owner = outer
    }

    // MARK: Patterns

    // Declares the names that a pattern binds, visible from `from` on.
    private pattern(p: Pattern, source: TypeSource, from = p.end): void {
        const bind = (name: Ident, type: TypeSource) => {
            const annotated = type.from === 'type' ? type.type : undefined
            this.enter(this.symbol('variable', name, name, { type: annotated, source: type }), from)
        }
        switch (p.kind) {
            case 'wildcard': case 'literal': break
            case 'binding': bind(p.name, source); break
            case 'as':
                this.pattern(p.inner, source, from)
                bind(p.name, p.inner.kind === 'typed' ? { from: 'type', type: p.inner.type }
                    : p.inner.kind === 'constructor' ? { from: 'constructor', of: source, pattern: p.inner } : source)
                break
            case 'typed':
                this.pattern(p.inner, { from: 'type', type: p.type }, from)
                this.type(p.type)
                break
            case 'tagPath': this.tagPath(p.path); break
            case 'tagExpr': this.expr(p.value); break
            case 'constructor': this.constructorPattern(p, source, from); break
            case 'tuple':
                p.elements.forEach((e, index) => this.pattern(e, { from: 'component', of: source, index }, from))
                break
            case 'list':
                p.elements.forEach(e => this.pattern(e, { from: 'element', of: source }, from))
                if (p.rest) this.pattern(p.rest, source, from)
                break
            case 'or': this.alternatives(p.alternatives, source, from); break
            case 'error': p.children.forEach(c => this.pattern(c, { from: 'unknown' }, from)); break
        }
    }

    private tagPath(path: Ident[]): void {
        const owner = this.use(path[0])
        if (path.length === 2 && owner.length) this.reference(path[1], { kind: 'tag', owner, name: path[1].name })
    }

    // A path that starts with no name in scope is a bare case name, which the
    // type of the value decides.
    private constructorPattern(p: ConstructorPattern, source: TypeSource, from: number): void {
        const root = this.lookup(p.path[0].name)
        if (root && (isType(root[0]) || ['module', 'import', 'constant'].includes(root[0].kind))) {
            this.analysis.patternRoots.set(p, root)
        }
        p.path.forEach((segment, index) => this.reference(segment, { kind: 'pattern', pattern: p, subject: source, index }))
        p.args?.forEach(({ label, pattern }, index) => {
            if (label) this.reference(label, { kind: 'patternLabel', pattern: p, subject: source, label: label.name })
            this.pattern(pattern, { from: 'argument', of: source, pattern: p, index, label: label?.name }, from)
        })
    }

    // The alternatives bind the same names, which are those of the first.
    private alternatives(alternatives: Pattern[], source: TypeSource, from: number): void {
        const scope = this.scope
        let first: Map<string, Sym> | undefined
        for (const alternative of alternatives) {
            const probe: Scope = { ...scope, parent: scope, children: [], entries: [] }
            this.scope = probe
            this.pattern(alternative, source, from)
            this.scope = scope
            const bound = new Map(probe.entries.map(e => [e.sym.name, e.sym]))
            if (!first) {
                first = bound
                probe.entries.forEach(e => scope.entries.push(e))
                continue
            }
            for (const reference of this.analysis.references) {
                if (reference.kind !== 'symbols' || bound.get(reference.symbols[0]?.name) !== reference.symbols[0]) continue
                const shared = first.get(reference.symbols[0].name)
                if (shared) reference.symbols = [shared]
            }
        }
    }
}

type DistributiveOmit<T, K extends PropertyKey> = T extends unknown ? Omit<T, K> : never
