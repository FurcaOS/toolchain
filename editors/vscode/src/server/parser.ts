// The syntactic grammar (docs/dev/grammar.md §4) as the compiler's parser
// reads it (compile/furca/compile/parse*.furca): the same rules, messages and
// recovery, so that both report the same errors. Beyond the compiler's, the
// tree keeps the readable parts of broken expressions, for completion.
import type {
    ActorMember, Argument, Block, Condition, Decl, EnumCase, EventDecl, Expr, FieldDecl, FnBody, FnDecl, Handler,
    HandlerHead, Ident, ImportDecl, ImportItem, MatchArm, Module, ModuleRef, NamedType, Param, Pattern, PatternArg,
    Stmt, TopItem, TypeExpr, TypeParam,
} from './ast.ts'
import {
    assignmentOperators, isInsertedSemicolon, isKeyword, lex, type Range, type SyntaxError, type Token,
    type TokenKind,
} from './lexer.ts'

export interface Parsed {
    module: Module
    tokens: Token[]
    comments: Range[]
    errors: SyntaxError[]
}

export function parse(text: string): Parsed {
    const { tokens, comments, errors } = lex(text)
    const module = new Parser(tokens, errors).module()
    return { module, tokens, comments, errors }
}

const comparisonLevel = 3
const binaryLevels = new Map<TokenKind, number>([
    ['||', 1], ['&&', 2],
    ...['==', '!=', '<', '<=', '>', '>=', 'is'].map((op): [string, number] => [op, comparisonLevel]),
    ['|>', 4], ['|', 5], ['^', 6], ['&', 7], ['<<', 8], ['>>', 8], ['>>>', 8], ['+', 9], ['-', 9],
    ['*', 10], ['/', 10], ['%', 10],
])

const literalKinds = new Set<TokenKind>(['integer', 'fixed', 'character', 'string literal', 'symbol', 'true', 'false', 'nil', 'undef'])
const identifierKinds = new Set<TokenKind>(['lower', 'upper', 'quoted'])
const lambdaOperandMessage =
    "a lambda is never an operand or a callee; put it in parentheses, as in '(fn (x) => x)(1)'"

const isAssignment = (kind: TokenKind) => assignmentOperators.includes(kind)
const ident = (t: Token): Ident => ({ name: t.text, start: t.start, end: t.end })

function describe(t: Token): string {
    if (isInsertedSemicolon(t)) return 'end of line'
    switch (t.kind) {
        case 'eof': return 'end of file'
        case 'lower': case 'upper': case 'quoted': return `name '${t.text}'`
        case 'integer': return 'integer literal'
        case 'fixed': return 'number with a point'
        case 'character': return 'character literal'
        case 'string literal': return 'string literal'
        case 'symbol': return `symbol '#${t.text}'`
        case 'invalid': return 'invalid token'
        default: return isKeyword(t.kind) ? `keyword '${t.kind}'` : `'${t.kind}'`
    }
}

class Parser {
    private readonly tokens: Token[]
    private readonly errors: SyntaxError[]
    private index = 0
    private lastEnd = 0
    // The start of the token of the last error: one bad token gives one error.
    private lastErrorStart = -1
    // The index where the last recovery stopped.
    private recoveredAt = -1

    constructor(tokens: Token[], errors: SyntaxError[]) {
        this.tokens = tokens.slice()
        this.errors = errors
    }

    // MARK: Cursor

    private get current(): Token {
        return this.tokens[this.index]
    }

    private peek(offset: number): TokenKind {
        return this.tokens[Math.min(this.index + offset, this.tokens.length - 1)].kind
    }

    private at(...kinds: TokenKind[]): boolean {
        return kinds.includes(this.current.kind)
    }

    private get atEnd(): boolean {
        return this.current.kind === 'eof'
    }

    // Takes the current token; the end of the file is never taken.
    private advance(): Token {
        const token = this.current
        if (!this.atEnd) {
            this.index++
            this.lastEnd = token.end
        }
        return token
    }

    private accept(kind: TokenKind): boolean {
        if (!this.at(kind)) return false
        this.advance()
        return true
    }

    private range(start: number): Range {
        return { start, end: Math.max(this.lastEnd, start) }
    }

    private expect(kind: TokenKind, what = `'${kind}'`): boolean {
        if (this.accept(kind)) return true
        this.errorExpected(what)
        return false
    }

    private skipSemicolons(): void {
        while (this.accept(';'));
    }

    private identifier(what: string, ...kinds: TokenKind[]): Ident | undefined {
        const ok = kinds.length ? this.at(...kinds) : identifierKinds.has(this.current.kind)
        if (ok) return ident(this.advance())
        this.errorExpected(what)
        return undefined
    }

    // MARK: Errors and recovery

    private report(message: string, start: number, end: number): void {
        if (start === this.lastErrorStart) return
        this.lastErrorStart = start
        this.errors.push({ message, start, end })
    }

    private errorHere(message: string): void {
        this.report(message, this.current.start, this.current.end)
    }

    private errorExpected(what: string): void {
        if (this.at('invalid')) {
            this.lastErrorStart = this.current.start  // the lexer reported it
        } else {
            this.errorHere(`expected ${what}, found ${describe(this.current)}`)
        }
    }

    // Skips to the end of the current statement or declaration: past the next
    // `;`, or up to the `}` of the enclosing block. `openBrackets` counts the
    // brackets that the statement opened before the error. A second call where
    // the last one stopped does nothing.
    private synchronize(openBrackets = 0): void {
        if (this.index === this.recoveredAt) return
        let depth = openBrackets
        while (!this.atEnd) {
            if (this.at('(', '[', '{')) {
                depth++
            } else if (this.at(')', ']')) {
                depth = Math.max(depth - 1, 0)
            } else if (this.at('}')) {
                if (depth === 0) break
                depth--
                if (depth === 0 && openBrackets === 0) {
                    this.advance()
                    break
                }
            } else if (this.at(';') && depth === 0) {
                this.advance()
                break
            }
            this.advance()
        }
        this.recoveredAt = this.index
    }

    // Takes a token if none was taken since `before`, so that no error stops
    // the parse from reaching the end.
    private ensureProgress(before: number): void {
        if (this.index === before) this.advance()
    }

    // `item ( ',' item )*`, up to the first item that fails.
    private commaSeparated<T>(item: () => T | undefined, separator: TokenKind = ','): T[] {
        const items: T[] = []
        do {
            const next = item()
            if (next === undefined) break
            items.push(next)
        } while (this.accept(separator))
        return items
    }

    // MARK: Modules (§4.1)

    module(): Module {
        const imports: ImportDecl[] = []
        const items: TopItem[] = []
        this.skipSemicolons()
        while (!this.atEnd) {
            const before = this.index
            if (this.at('}')) {
                this.errorHere("unmatched '}'")
                this.advance()
            } else if (this.at('import')) {
                if (items.length) this.errorHere('imports come before the declarations of a module')
                const decl = this.importDecl()
                if (decl) imports.push(decl)
            } else {
                const item = this.topItem()
                if (item) items.push(item)
                else this.synchronize()
            }
            this.skipSemicolons()
            this.ensureProgress(before)
        }
        return { imports, items }
    }

    private importDecl(): ImportDecl | undefined {
        const start = this.advance().start
        if (this.accept('{')) {
            const items = this.importItems()
            if (!items) {
                this.synchronize(1)
                return undefined
            }
            const source = this.expect('from') ? this.moduleRef() : 'failed'
            if (source === 'failed') {
                this.synchronize()
                return undefined
            }
            return { kind: 'items', items, source, ...this.range(start) }
        }
        if (this.at('lower') && this.peek(1) === 'from') {
            const local = ident(this.advance())
            this.advance()
            const source = this.moduleRef()
            if (source === 'failed') {
                this.synchronize()
                return undefined
            }
            return { kind: 'whole', local, source, ...this.range(start) }
        }
        const path = this.packagePath("a module name or '{'")
        if (!path) {
            this.synchronize()
            return undefined
        }
        return { kind: 'whole', local: path[path.length - 1], source: path, ...this.range(start) }
    }

    private importItems(): ImportItem[] | undefined {
        const items: ImportItem[] = []
        do {
            if (this.at('}') && items.length) break
            const item = this.importItem()
            if (!item) return undefined
            items.push(item)
        } while (this.accept(','))
        return this.expect('}') ? items : undefined
    }

    private importItem(): ImportItem | undefined {
        const start = this.current.start
        const name = this.identifier('a name to import')
        if (!name) return undefined
        let alias: Ident | undefined
        if (this.accept('as')) {
            alias = this.identifier("a local name after 'as'")
            if (!alias) return undefined
        }
        const type = this.annotation()
        return { name, alias, type, ...this.range(start) }
    }

    private moduleRef(): ModuleRef | 'failed' {
        if (this.accept('string literal')) return undefined
        return this.packagePath('a module: a string or a package path') ?? 'failed'
    }

    private packagePath(what: string): Ident[] | undefined {
        const first = this.identifier(what, 'lower')
        if (!first) return undefined
        const segments = [first]
        while (this.accept('.')) {
            const segment = this.identifier("a module name after '.'", 'lower')
            if (!segment) return undefined
            segments.push(segment)
        }
        return segments
    }

    private topItem(): TopItem | undefined {
        const token = this.current
        const exported = this.accept('export')
        if (exported && this.at('boot', 'test')) {
            this.report("'boot' and 'test' declarations are exported without 'export'; remove it", token.start, token.end)
        }
        const decl = this.declaration()
        return decl && { exported, decl }
    }

    // MARK: Declarations

    private declaration(): Decl | undefined {
        switch (this.current.kind) {
            case 'const': return this.constDecl()
            case 'type': return this.typeAlias()
            case 'fn': return this.fnDecl()
            case 'record': return this.record()
            case 'enum': return this.enum()
            case 'protocol': return this.protocol()
            case 'actor': return this.actor()
            case 'mixin': return this.mixin()
            case 'boot': return this.boot()
            case 'test': return this.test()
            default:
                this.errorExpected('a declaration')
                return undefined
        }
    }

    private constDecl(): Decl | undefined {
        const start = this.advance().start
        const name = this.identifier('the name of the constant', 'lower', 'upper')
        if (!name) return undefined
        const type = this.annotation()
        const headEnd = this.lastEnd
        if (!this.expect('=', "'=' and the value of the constant")) return undefined
        const value = this.expression()
        return { kind: 'const', name, type, value, headEnd, ...this.range(start) }
    }

    private typeAlias(): Decl | undefined {
        const start = this.advance().start
        const name = this.identifier('the name of the type')
        if (!name) return undefined
        const typeParams = this.typeParams()
        if (!this.expect('=', "'=' and a type")) return undefined
        const type = this.type()
        return { kind: 'alias', name, typeParams, type, headEnd: this.lastEnd, ...this.range(start) }
    }

    private record(): Decl | undefined {
        const start = this.advance().start
        const name = this.identifier('the name of the record')
        if (!name) return undefined
        const typeParams = this.typeParams()
        const fields = this.fieldList()
        if (fields === 'failed') return undefined
        const conformances = this.conformances()
        const headEnd = this.lastEnd
        const methods: FnDecl[] = []
        if (this.accept('{')) {
            this.memberList(() => {
                const method = this.at('fn') ? this.fnDecl()
                    : this.failExpected('a method; a record body holds only functions')
                if (method) methods.push(method)
                return method
            })
        }
        return { kind: 'record', name, typeParams, fields, conformances, methods, headEnd, ...this.range(start) }
    }

    private failExpected(what: string): undefined {
        this.errorExpected(what)
        return undefined
    }

    private enum(): Decl | undefined {
        const start = this.advance().start
        const name = this.identifier('the name of the enum')
        if (!name) return undefined
        const typeParams = this.typeParams()
        const conformances = this.conformances()
        const headEnd = this.lastEnd
        if (!this.expect('{', "'{' and the cases of the enum")) return undefined
        const cases: EnumCase[] = []
        const methods: FnDecl[] = []
        this.memberList(() => {
            if (this.at('fn')) {
                const method = this.fnDecl()
                if (method) methods.push(method)
                return method
            }
            if (this.accept('case')) {
                const more = this.enumCases()
                if (more) cases.push(...more)
                return more
            }
            if (this.at('upper')) this.errorHere(`a case starts with 'case', as in 'case ${this.current.text}'`)
            return this.failExpected("'case' or a method")
        })
        return { kind: 'enum', name, typeParams, conformances, cases, methods, headEnd, ...this.range(start) }
    }

    private enumCases(): EnumCase[] | undefined {
        const cases: EnumCase[] = []
        do {
            const start = this.current.start
            const name = this.identifier('the name of a case')
            if (!name) return undefined
            const fields = this.fieldList()
            if (fields === 'failed') return undefined
            cases.push({ name, fields, ...this.range(start) })
        } while (this.accept(','))
        return cases
    }

    private protocol(): Decl | undefined {
        const start = this.advance().start
        const name = this.identifier('the name of the protocol')
        if (!name) return undefined
        const typeParams = this.typeParams()
        if (this.accept('=')) return this.projection(start, name, typeParams)
        if (this.accept('at')) {
            this.accept('-')
            this.expect('integer', 'the first tag of the protocol, an integer')
        }
        const conformances = this.conformances()
        const headEnd = this.lastEnd
        if (!this.expect('{', "'{' and the members of the protocol")) return undefined
        const members: (FnDecl | Handler | EventDecl)[] = []
        this.memberList(() => {
            const member = this.protocolMember()
            if (member) members.push(member)
            return member
        })
        return { kind: 'protocol', name, typeParams, conformances, members, headEnd, ...this.range(start) }
    }

    private projection(start: number, name: Ident, typeParams: TypeParam[]): Decl | undefined {
        const base = this.namedType()
        if (!base || !this.expect('{', "'{' and the members of the projection")) return undefined
        const members: Ident[] = []
        do {
            if (this.at('}') && members.length) break
            const member = this.identifier('the name of a member', 'lower')
            if (!member) {
                this.synchronize(1)
                return undefined
            }
            members.push(member)
        } while (this.accept(','))
        if (!this.expect('}', "',' or '}'")) {
            this.synchronize(1)
            return undefined
        }
        return { kind: 'projection', name, typeParams, base, members, headEnd: this.lastEnd, ...this.range(start) }
    }

    private protocolMember(): FnDecl | Handler | EventDecl | undefined {
        const start = this.current.start
        if (this.at('fn')) return this.fnDecl(false)
        if (this.accept('on')) {
            const head = this.handlerSignature()
            if (!head) return undefined
            const headEnd = this.lastEnd
            const body = this.at('{') ? this.block() : undefined
            return { kind: 'handler', head, body, headEnd, ...this.range(start) }
        }
        if (this.accept('event')) {
            const name = this.identifier('the name of the event')
            if (!name || !this.expect('(', "'(' and the parameters of the event")) return undefined
            const params = this.paramList()
            if (!this.expect(')', "',' or ')'")) return undefined
            return { kind: 'event', name, params, headEnd: this.lastEnd, ...this.range(start) }
        }
        return this.failExpected("'on', 'fn' or 'event'")
    }

    private actor(): Decl | undefined {
        const start = this.advance().start
        const name = this.identifier('the name of the actor')
        if (!name) return undefined
        const typeParams = this.typeParams()
        let params: Param[] = []
        if (this.accept('(')) {
            params = this.paramList(true)
            if (!this.expect(')', "',' or ')'")) return undefined
        }
        const conformances = this.conformances()
        const mixins = this.accept('with') ? this.commaSeparated(() => this.namedType()) : []
        const headEnd = this.lastEnd
        const members = this.actorBody("'{' and the body of the actor")
        return members && { kind: 'actor', name, typeParams, params, conformances, mixins, members, headEnd, ...this.range(start) }
    }

    private mixin(): Decl | undefined {
        const start = this.advance().start
        const name = this.identifier('the name of the mixin')
        if (!name) return undefined
        const typeParams = this.typeParams()
        if (this.at('(')) {
            this.errorHere("a mixin has no state parameters; declare fields with 'let' or 'var'")
            return undefined
        }
        const conformances = this.conformances()
        const headEnd = this.lastEnd
        const members = this.actorBody("'{' and the body of the mixin")
        return members && { kind: 'mixin', name, typeParams, conformances, members, headEnd, ...this.range(start) }
    }

    private boot(): Decl | undefined {
        const start = this.advance().start
        if (!this.expect('(', "'(' and the pattern of the capabilities")) return undefined
        const parameter = this.pattern()
        if (!this.expect(')')) return undefined
        const headEnd = this.lastEnd
        const body = this.block("'{' and the body of 'boot'")
        return { kind: 'boot', parameter, body, headEnd, ...this.range(start) }
    }

    private test(): Decl | undefined {
        const start = this.advance().start
        if (!this.at('lower', 'string literal')) return this.failExpected('the name of the test, a name or a string')
        const name = ident(this.advance())
        let parameter: Pattern | undefined
        if (this.accept('(')) {
            parameter = this.pattern()
            if (!this.expect(')')) return undefined
        }
        const headEnd = this.lastEnd
        const body = this.block("'{' and the body of the test")
        return { kind: 'test', name, parameter, body, headEnd, ...this.range(start) }
    }

    // `( Member | ';' )* '}'` after the `{`. `member` gives undefined after an
    // error.
    private memberList(member: () => unknown): void {
        this.skipSemicolons()
        while (!this.at('}') && !this.atEnd) {
            const before = this.index
            if (member() === undefined) this.synchronize()
            this.skipSemicolons()
            this.ensureProgress(before)
        }
        this.expect('}')
    }

    // MARK: Types (§4.10)

    private annotation(): TypeExpr | undefined {
        return this.accept(':') ? this.type() : undefined
    }

    private type(): TypeExpr {
        const start = this.current.start
        if (this.at('fn')) return this.functionType()
        const primary = this.primaryType()
        return this.accept('?') ? { kind: 'optional', inner: primary, ...this.range(start) } : primary
    }

    private functionType(): TypeExpr {
        const start = this.advance().start
        const params: TypeExpr[] = []
        const failed = (): TypeExpr => ({ kind: 'error', children: params, ...this.range(start) })
        if (!this.expect('(')) return failed()
        if (!this.at(')')) params.push(...this.commaSeparated(() => this.type()))
        if (!this.expect(')')) return failed()
        if (!this.expect('->', "'->' and the result type of the function type")) return failed()
        const result = this.type()
        return { kind: 'function', params, result, ...this.range(start) }
    }

    private primaryType(): TypeExpr {
        const start = this.current.start
        if (this.accept('(')) {
            const elements = this.commaSeparated(() => this.type())
            if (!this.expect(')')) return { kind: 'error', children: elements, ...this.range(start) }
            return elements.length === 1 ? elements[0] : { kind: 'tuple', elements, ...this.range(start) }
        }
        if (this.accept('[')) {
            const element = this.type()
            const value = this.accept(':') ? this.type() : undefined
            if (!this.expect(']')) {
                return { kind: 'error', children: value ? [element, value] : [element], ...this.range(start) }
            }
            return value ? { kind: 'dict', key: element, value, ...this.range(start) }
                : { kind: 'list', element, ...this.range(start) }
        }
        return this.namedType() ?? { kind: 'error', children: [], ...this.range(start) }
    }

    private namedType(): NamedType | undefined {
        const start = this.current.start
        const path: Ident[] = []
        while (this.at('lower') && this.peek(1) === '.') {
            path.push(ident(this.advance()))
            this.advance()
        }
        const name = this.identifier(path.length ? "a type name after '.'" : 'a type', 'upper')
        if (!name) return undefined
        const args: TypeExpr[] = []
        if (this.accept('<')) {
            args.push(...this.commaSeparated(() => this.type()))
            this.closingAngle()
        }
        return { kind: 'named', path, name, args, ...this.range(start) }
    }

    private typeParams(): TypeParam[] {
        if (!this.accept('<')) return []
        const params = this.commaSeparated((): TypeParam | undefined => {
            const start = this.current.start
            const name = this.identifier('a type parameter')
            if (!name) return undefined
            const bounds = this.accept(':') ? this.commaSeparated(() => this.namedType(), '&') : []
            return { name, bounds, ...this.range(start) }
        })
        this.closingAngle()
        return params
    }

    // The `>` that closes type arguments. The first `>` of a `>>` or `>>>`
    // closes this list, and the rest stays for the enclosing ones (§3.6).
    private closingAngle(): void {
        const token = this.current
        if (token.kind === '>>' || token.kind === '>>>') {
            const split = token.start + 1
            this.tokens[this.index] = { ...token, kind: token.kind.slice(1), start: split, newline: false }
            this.lastEnd = split
        } else {
            this.expect('>')
        }
    }

    private conformances(): NamedType[] {
        return this.accept(':') ? this.commaSeparated(() => this.namedType()) : []
    }

    // MARK: Expressions (§4.8)

    private expression(): Expr {
        if (!this.at('fn')) return this.binary(0)
        const lambda = this.lambda()
        if (binaryLevels.has(this.current.kind) || this.at('(', '[', '.')) this.errorHere(lambdaOperandMessage)
        return lambda
    }

    // Precedence climbing: takes the operators that bind tighter than `minimum`.
    private binary(minimum: number): Expr {
        let left = this.unary()
        for (;;) {
            const op = this.current
            const level = binaryLevels.get(op.kind) ?? 0
            if (level <= minimum) return left
            this.advance()
            if (level === comparisonLevel && this.isComparison(left)) {
                this.report("comparisons do not chain; write 'a < b && b < c'", op.start, op.end)
            }
            const start = left.start
            if (op.kind === 'is') {
                const type = this.type()
                left = { kind: 'is', value: left, type, ...this.range(start) }
            } else {
                const right = this.binary(level)
                if (op.kind === '|>') this.checkPipeTarget(right)
                left = { kind: 'binary', op: op.kind, left, right, ...this.range(start) }
            }
        }
    }

    private checkPipeTarget(target: Expr): void {
        if (['literal', 'unary', 'binary', 'is', 'tuple', 'list', 'dict'].includes(target.kind)) {
            this.report("the right operand of '|>' is a function or a call, as in 'x |> f(a)'", target.start, target.end)
        }
    }

    private isComparison(e: Expr): boolean {
        return e.kind === 'is' || (e.kind === 'binary' && binaryLevels.get(e.op) === comparisonLevel)
    }

    private unary(): Expr {
        if (!this.at('-', '!', '~', 'create')) return this.postfix()
        const op = this.advance()
        const operand = this.unary()
        return { kind: 'unary', op: op.kind, operand, ...this.range(op.start) }
    }

    private postfix(): Expr {
        let e = this.primary()
        for (;;) {
            const start = e.start
            if (this.accept('(')) {
                const args = this.args()
                if (!this.expect(')', "',' or ')'")) return this.broken(start, e, ...args.map(a => a.value))
                e = { kind: 'call', callee: e, args, ...this.range(start) }
            } else if (this.at('.')) {
                const dot = this.advance().start
                const name = this.identifier("a member name after '.'")
                e = { kind: 'member', target: e, dot, name, ...this.range(start) }
                if (!name) return e
            } else if (this.accept('[')) {
                const key = this.expression()
                if (!this.expect(']')) return this.broken(start, e, key)
                e = { kind: 'index', target: e, key, ...this.range(start) }
            } else {
                return e
            }
        }
    }

    private broken(start: number, ...children: Expr[]): Expr {
        return { kind: 'error', children, ...this.range(start) }
    }

    private args(): Argument[] {
        const args: Argument[] = []
        while (!this.at(')') && !this.atEnd) {
            const label = this.label()
            args.push({ label, value: this.expression() })
            if (!this.accept(',')) break
        }
        return args
    }

    private label(): Ident | undefined {
        if (!this.at('lower') || this.peek(1) !== ':') return undefined
        const label = ident(this.advance())
        this.advance()
        return label
    }

    private primary(): Expr {
        const token = this.current
        const { kind, start } = token
        if (literalKinds.has(kind)) {
            this.advance()
            return { kind: 'literal', literal: kind, ...this.range(start) }
        }
        if (identifierKinds.has(kind)) {
            this.advance()
            return { kind: 'name', name: ident(token), ...this.range(start) }
        }
        switch (kind) {
            case 'self':
                this.advance()
                return { kind: 'self', ...this.range(start) }
            case '(': return this.parenthesized()
            case '[': return this.collection()
            case '{': return { kind: 'block', block: this.block(), ...this.range(start) }
            case 'if': return this.if()
            case 'match': return this.match()
            case 'fn':
                this.errorHere(lambdaOperandMessage)
                return this.lambda()
            case 'actor': {
                this.advance()
                const members = this.actorBody("'{' and the body of the behavior")
                return members ? { kind: 'behavior', members, ...this.range(start) } : this.broken(start)
            }
            case 'await':
                this.errorHere("'await' begins a 'let', 'var' or expression statement, and nothing else")
                return this.await()
            default:
                this.errorExpected('an expression')
                return this.broken(start)
        }
    }

    private parenthesized(): Expr {
        const start = this.advance().start
        if (this.at(')')) {
            this.errorHere("there is no empty tuple; '()' is not a value")
            this.advance()
            return this.broken(start)
        }
        const elements = [this.expression()]
        while (this.accept(',')) {
            if (this.at(')')) {
                if (elements.length === 1) this.errorHere("there is no one-element tuple; remove the ','")
                break
            }
            elements.push(this.expression())
        }
        if (!this.expect(')', "',' or ')'")) return this.broken(start, ...elements)
        return elements.length === 1 ? { kind: 'paren', inner: elements[0], ...this.range(start) }
            : { kind: 'tuple', elements, ...this.range(start) }
    }

    // The token after the first element tells a dict from a list (§5 rule 5).
    private collection(): Expr {
        const start = this.advance().start
        if (this.accept(']')) return { kind: 'list', elements: [], ...this.range(start) }
        if (this.at(':') && this.peek(1) === ']') {
            this.advance()
            this.advance()
            return { kind: 'dict', entries: [], ...this.range(start) }
        }
        if (this.at('...')) {
            this.errorHere("a list needs an element before '...'; '[...xs]' is written 'xs'")
            return this.broken(start)
        }
        const first = this.expression()
        return this.at(':') ? this.dict(start, first) : this.list(start, first)
    }

    private list(start: number, first: Expr): Expr {
        const elements = [first]
        let rest: Expr | undefined
        while (this.accept(',')) {
            if (this.at(']')) break
            if (this.accept('...')) {
                rest = this.expression()
                this.accept(',')
                break
            }
            elements.push(this.expression())
        }
        if (!this.expect(']', "',' or ']'")) return this.broken(start, ...elements, ...(rest ? [rest] : []))
        return { kind: 'list', elements, rest, ...this.range(start) }
    }

    private dict(start: number, first: Expr): Expr {
        const entries: { key: Expr; value: Expr }[] = []
        const children = () => entries.flatMap(e => [e.key, e.value])
        let key = first
        for (;;) {
            if (!this.expect(':', "':' and the value of the entry")) return this.broken(start, ...children(), key)
            entries.push({ key, value: this.expression() })
            if (!this.accept(',') || this.at(']')) break
            key = this.expression()
        }
        if (!this.expect(']', "',' or ']'")) return this.broken(start, ...children())
        return { kind: 'dict', entries, ...this.range(start) }
    }

    // An `else` before anything but `{` or `if` belongs to an `await` (§5 rule 10).
    private if(): Expr {
        const start = this.advance().start
        const condition = this.condition()
        const then = this.block("'{' and the block of the 'if'")
        let otherwise: Expr | undefined
        if (this.at('else') && (this.peek(1) === '{' || this.peek(1) === 'if')) {
            this.advance()
            const elseStart = this.current.start
            otherwise = this.at('if') ? this.if() : { kind: 'block', block: this.block(), ...this.range(elseStart) }
        }
        return { kind: 'if', condition, then, otherwise, ...this.range(start) }
    }

    private condition(): Condition {
        if (!this.accept('let')) return { value: this.expression() }
        const pattern = this.pattern()
        this.expect('=', "'=' and the value to match")
        return { pattern, value: this.expression() }
    }

    private match(): Expr {
        const start = this.advance().start
        const subject = this.expression()
        if (!this.expect('{', "'{' and the arms of the match")) return this.broken(start, subject)
        const arms: MatchArm[] = []
        this.skipArmSeparators()
        while (!this.at('}') && !this.atEnd) {
            const before = this.index
            arms.push(this.matchArm())
            if (this.at(',', ';')) {
                this.skipArmSeparators()
            } else if (!this.at('}')) {
                this.errorExpected("',' or a line break between match arms")
                this.synchronize()
                this.skipArmSeparators()
            }
            this.ensureProgress(before)
        }
        this.expect('}')
        return { kind: 'match', subject, arms, ...this.range(start) }
    }

    private skipArmSeparators(): void {
        while (this.at(',', ';')) this.advance()
    }

    private matchArm(): MatchArm {
        const start = this.current.start
        const pattern = this.pattern()
        const guard = this.guard()
        const body = this.expect('=>', "'=>' and the value of the arm") ? this.expression() : this.broken(this.current.start)
        return { pattern, guard, body, ...this.range(start) }
    }

    private guard(): Expr | undefined {
        return this.accept('if') ? this.expression() : undefined
    }

    private lambda(): Expr {
        const start = this.advance().start
        if (!this.expect('(', "'(' and the parameters of the lambda")) return this.broken(start)
        const params = this.paramList()
        if (!this.expect(')', "',' or ')'")) return this.broken(start)
        const returnType = this.returnType()
        let body: FnBody
        if (this.accept('=>')) {
            body = { expr: this.expression() }
        } else if (this.at('{')) {
            body = { block: this.block() }
        } else {
            this.errorExpected("'=>' or '{' and the body of the lambda")
            return this.broken(start)
        }
        return { kind: 'lambda', params, returnType, body, ...this.range(start) }
    }

    private returnType(): TypeExpr | undefined {
        return this.accept('->') ? this.type() : undefined
    }

    // MARK: Patterns (§4.9)

    private pattern(): Pattern {
        const start = this.current.start
        const first = this.asPattern()
        if (!this.at('|')) return first
        const alternatives = [first]
        while (this.accept('|')) alternatives.push(this.asPattern())
        return { kind: 'or', alternatives, ...this.range(start) }
    }

    private asPattern(): Pattern {
        const start = this.current.start
        const inner = this.typedPattern()
        if (!this.accept('as')) return inner
        const name = this.identifier("a name after 'as'", 'lower')
        return name ? { kind: 'as', inner, name, ...this.range(start) } : this.brokenPattern(start, inner)
    }

    private typedPattern(): Pattern {
        const start = this.current.start
        const inner = this.primaryPattern()
        if (!this.accept('is')) return inner
        const type = this.type()
        return { kind: 'typed', inner, type, ...this.range(start) }
    }

    private brokenPattern(start: number, ...children: Pattern[]): Pattern {
        return { kind: 'error', children, ...this.range(start) }
    }

    private primaryPattern(): Pattern {
        const token = this.current
        const { kind, start } = token
        if (literalKinds.has(kind)) {
            this.advance()
            return { kind: 'literal', ...this.range(start) }
        }
        if (this.accept('_')) return { kind: 'wildcard', ...this.range(start) }
        if (this.accept('-')) {
            const ok = this.accept('fixed') || this.expect('integer', "a number after '-' in a pattern")
            return ok ? { kind: 'literal', ...this.range(start) } : this.brokenPattern(start)
        }
        if (this.accept('$')) return this.tagPattern(start)
        if (kind === 'upper' || (kind === 'lower' && this.peek(1) === '.')) return this.constructorPattern()
        if (kind === 'lower' || kind === 'quoted') {
            this.advance()
            return { kind: 'binding', name: ident(token), ...this.range(start) }
        }
        if (this.accept('(')) {
            const elements = [this.pattern()]
            while (this.accept(',')) {
                if (this.at(')') && elements.length > 1) break
                elements.push(this.pattern())
            }
            if (!this.expect(')')) return this.brokenPattern(start, ...elements)
            return elements.length === 1 ? elements[0] : { kind: 'tuple', elements, ...this.range(start) }
        }
        if (this.accept('[')) return this.listPattern(start)
        this.errorExpected('a pattern')
        return this.brokenPattern(start)
    }

    private tagPattern(start: number): Pattern {
        if (this.accept('(')) {
            const value = this.expression()
            return this.expect(')') ? { kind: 'tagExpr', value, ...this.range(start) } : this.brokenPattern(start)
        }
        const path: Ident[] = []
        do {
            const segment = this.identifier(path.length ? "a name after '.'" : "a name or '(' after '$'")
            if (!segment) return this.brokenPattern(start)
            path.push(segment)
        } while (this.accept('.'))
        return { kind: 'tagPath', path, ...this.range(start) }
    }

    private constructorPattern(): Pattern {
        const start = this.current.start
        const path: Ident[] = []
        while (this.at('lower') && this.peek(1) === '.') {
            path.push(ident(this.advance()))
            this.advance()
        }
        const name = this.identifier(path.length ? "a type or case name after '.'" : 'a pattern', 'upper')
        if (!name) return this.brokenPattern(start)
        path.push(name)
        while (this.at('.') && this.peek(1) === 'upper') {
            this.advance()
            path.push(ident(this.advance()))
        }
        if (!this.accept('(')) return { kind: 'constructor', path, ...this.range(start) }
        const args: PatternArg[] = []
        while (!this.at(')')) {
            const label = this.label()
            args.push({ label, pattern: this.pattern() })
            if (!this.accept(',')) break
        }
        if (!this.expect(')')) return this.brokenPattern(start, ...args.map(a => a.pattern))
        return { kind: 'constructor', path, args, ...this.range(start) }
    }

    private listPattern(start: number): Pattern {
        const elements: Pattern[] = []
        let rest: Pattern | undefined
        if (!this.at(']')) {
            if (this.at('...')) {
                this.errorHere("a list pattern needs an element before '...'; '[...xs]' is written 'xs'")
                return this.brokenPattern(start)
            }
            elements.push(this.pattern())
            while (this.accept(',')) {
                if (this.at(']')) break
                if (this.accept('...')) {
                    rest = this.pattern()
                    this.accept(',')
                    break
                }
                elements.push(this.pattern())
            }
        }
        if (!this.expect(']')) return this.brokenPattern(start, ...elements, ...(rest ? [rest] : []))
        return { kind: 'list', elements, rest, ...this.range(start) }
    }

    // MARK: Blocks and statements (§4.7)

    private block(what = "'{'"): Block {
        const start = this.current.start
        const statements: Stmt[] = []
        if (!this.expect('{', what)) return { statements, ...this.range(start) }
        this.skipSemicolons()
        while (!this.at('}') && !this.atEnd) {
            const before = this.index
            statements.push(this.statement())
            if (!this.at(';', '}')) {
                this.errorExpected("a line break or ';' after the statement")
                this.synchronize()
            }
            this.skipSemicolons()
            this.ensureProgress(before)
        }
        this.expect('}')
        return { statements, ...this.range(start) }
    }

    private brokenStatement(start: number, ...children: Expr[]): Stmt {
        return { kind: 'expr', value: this.broken(start, ...children), ...this.range(start) }
    }

    private statement(): Stmt {
        const start = this.current.start
        const kind = this.current.kind
        switch (kind) {
            case 'let': {
                this.advance()
                const pattern = this.pattern()
                const type = this.annotation()
                this.expect('=', "'=' and the value")
                const value = this.initializer()
                return { kind: 'let', pattern, type, value, ...this.range(start) }
            }
            case 'var': {
                this.advance()
                const name = this.identifier('the name of the variable')
                if (!name) return this.brokenStatement(start)
                const type = this.annotation()
                this.expect('=', "'=' and the initial value")
                const value = this.initializer()
                return { kind: 'var', name, type, value, ...this.range(start) }
            }
            case 'return': case 'abort': {
                this.advance()
                const value = this.at(';', '}') || this.atEnd ? undefined : this.expression()
                return { kind: 'keyword', keyword: kind, value, ...this.range(start) }
            }
            case 'break': case 'continue':
                this.advance()
                return { kind: 'keyword', keyword: kind, ...this.range(start) }
            case 'become': case 'assert': {
                this.advance()
                const value = this.expression()
                return { kind: 'keyword', keyword: kind, value, ...this.range(start) }
            }
            case 'send': {
                this.advance()
                const message = this.expression()
                const receiver = this.accept('to') ? this.expression() : undefined
                const sponsor = this.accept('via') ? this.expression() : undefined
                return { kind: 'send', message, receiver, sponsor, ...this.range(start) }
            }
            case 'emit': return this.emit()
            case 'while': {
                this.advance()
                const condition = this.condition()
                const body = this.block("'{' and the body of the loop")
                return { kind: 'while', condition, body, ...this.range(start) }
            }
            case 'for': {
                this.advance()
                const pattern = this.pattern()
                this.expect('in', "'in' and the sequence")
                const sequence = this.expression()
                const body = this.block("'{' and the body of the loop")
                return { kind: 'for', pattern, sequence, body, ...this.range(start) }
            }
        }
        if (kind === 'lower' && isAssignment(this.peek(1))) {
            const target = ident(this.advance())
            this.advance()
            const value = this.expression()
            if (isAssignment(this.current.kind)) {
                this.errorHere('assignments do not chain; an assignment is a statement, not a value')
            }
            return { kind: 'assign', target, value, ...this.range(start) }
        }
        if (kind === 'fn' && this.peek(1) === 'lower') {
            const decl = this.fnDecl()
            return decl ? { kind: 'fn', decl, ...this.range(start) } : this.brokenStatement(start)
        }
        const value = this.initializer()
        if (isAssignment(this.current.kind)) {
            this.errorHere("only a variable is assigned, as in 'x = …'; fields of other values never change")
            this.synchronize()
        }
        return { kind: 'expr', value, ...this.range(start) }
    }

    private emit(): Stmt {
        const start = this.advance().start
        const name = this.identifier('the name of an event', 'lower')
        if (!name || !this.expect('(', "'(' and the arguments of the event")) return this.brokenStatement(start)
        const args = this.args()
        if (!this.expect(')', "',' or ')'")) return this.brokenStatement(start, ...args.map(a => a.value))
        return { kind: 'emit', name, args, ...this.range(start) }
    }

    private initializer(): Expr {
        return this.at('await') ? this.await() : this.expression()
    }

    private await(): Expr {
        const start = this.advance().start
        const operand = this.expression()
        let failure: { binding?: Ident; block: Block } | undefined
        if (this.at('else') && (this.peek(1) === 'lower' || this.peek(1) === '_')) {
            this.advance()
            const token = this.advance()
            const block = this.block("'{' and the block that handles the failure")
            failure = { binding: token.kind === 'lower' ? ident(token) : undefined, block }
        }
        return { kind: 'await', operand, failure, ...this.range(start) }
    }

    // MARK: Parameters and functions (§4.2)

    // `( Param ( ',' Param )* ','? )?` up to the `)`. Only the state
    // parameters of an actor are marked `var` or `let`.
    private paramList(state = false): Param[] {
        const params: Param[] = []
        while (!this.at(')') && !this.atEnd) {
            const param = this.param(state)
            if (!param) break
            params.push(param)
            if (!this.accept(',')) break
        }
        return params
    }

    private param(state: boolean): Param | undefined {
        const start = this.current.start
        let binding: 'var' | 'let' | undefined
        if (this.at('var', 'let')) {
            if (!state) this.errorHere("only the state parameters of an actor are marked 'var' or 'let'")
            binding = this.advance().kind as 'var' | 'let'
        }
        const name = this.identifier('a parameter name')
        if (!name) return undefined
        const type = this.annotation()
        const defaultValue = this.accept('=') ? this.expression() : undefined
        return { binding, name, type, defaultValue, ...this.range(start) }
    }

    private fieldList(): Param[] | undefined | 'failed' {
        if (!this.accept('(')) return undefined
        const fields = this.paramList()
        return this.expect(')', "',' or ')'") ? fields : 'failed'
    }

    private fnDecl(bodyRequired = true): FnDecl | undefined {
        const start = this.advance().start
        const name = this.identifier('the name of the function')
        if (!name) return undefined
        const typeParams = this.typeParams()
        if (!this.expect('(', "'(' and the parameters of the function")) return undefined
        const params = this.paramList()
        if (!this.expect(')', "',' or ')'")) return undefined
        const returnType = this.returnType()
        const headEnd = this.lastEnd
        let body: FnBody | undefined
        if (this.accept('=')) {
            body = { expr: this.expression() }
        } else if (this.at('{')) {
            body = { block: this.block() }
        } else if (bodyRequired) {
            return this.failExpected("'{' or '=' and the body of the function")
        }
        return { kind: 'fn', name, typeParams, params, returnType, body, headEnd, ...this.range(start) }
    }

    // MARK: Actors (§4.5)

    private actorBody(what: string): ActorMember[] | undefined {
        if (!this.expect('{', what)) return undefined
        const members: ActorMember[] = []
        this.memberList(() => {
            const member = this.actorMember()
            if (member) members.push(member)
            return member
        })
        return members
    }

    private actorMember(): ActorMember | undefined {
        if (this.at('var', 'let')) return this.field()
        if (this.at('fn')) return this.fnDecl()
        if (this.at('on')) return this.handler()
        return this.failExpected("'on', 'fn', 'let' or 'var'")
    }

    private field(): FieldDecl | undefined {
        const token = this.advance()
        const name = this.identifier('the name of the field')
        if (!name) return undefined
        const type = this.annotation()
        if (!this.expect('=', "'=' and the initial value of the field")) return undefined
        const value = this.expression()
        return { kind: 'field', mutable: token.kind === 'var', name, type, value, ...this.range(token.start) }
    }

    private handler(): Handler | undefined {
        const start = this.advance().start
        const head = this.handlerHead()
        if (!head) return undefined
        const guard = this.guard()
        const headEnd = this.lastEnd
        const body = this.block("'{' and the body of the handler")
        return { kind: 'handler', head, guard, body, headEnd, ...this.range(start) }
    }

    // `name(` starts a selector handler, `source.name(` an event handler;
    // anything else is a pattern (§5 rule 4).
    private handlerHead(): HandlerHead | undefined {
        if (this.at('lower') && this.peek(1) === '(') return this.handlerSignature()
        if (this.at('lower') && this.peek(1) === '.' && this.peek(2) === 'lower') {
            const source = ident(this.advance())
            this.advance()
            const name = ident(this.current)
            if (this.peek(1) !== '(') {
                this.report(`an event handler lists the parameters of the event, as in 'on ${source.name}.${name.name}(…)'`,
                    source.start, name.end)
                return undefined
            }
            this.advance()
            this.advance()
            const params = this.paramList()
            return this.expect(')', "',' or ')'") ? { kind: 'event', source, name, params } : undefined
        }
        return { kind: 'pattern', pattern: this.pattern() }
    }

    private handlerSignature(): HandlerHead | undefined {
        const name = this.identifier('the name of the handler')
        if (!name || !this.expect('(', "'(' and the parameters of the handler")) return undefined
        const params = this.paramList()
        if (!this.expect(')', "',' or ')'")) return undefined
        return { kind: 'selector', name, params, returnType: this.returnType() }
    }
}
