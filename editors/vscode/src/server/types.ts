// What names stand for across modules, and as much of the types of values as
// finding members needs. It follows the compiler's rules where it gives an
// answer, and gives none where it would have to guess: undefined is a type
// that is not known here.
import type { Argument, Block, CallExpr, ConstructorPattern, Expr, FnBody, NamedType, TypeExpr } from './ast.ts'
import { type Analysis, builtins, isType, type Reference, type Sym, type TypeSource } from './resolver.ts'

export type Type =
    // A predefined type, a record, enum, protocol, projection, actor or type
    // parameter.
    | { kind: 'nominal'; sym: Sym; args: (Type | undefined)[] }
    | { kind: 'function'; params: (Type | undefined)[]; result: Type | undefined }
    | { kind: 'optional'; inner: Type }
    | { kind: 'tuple'; elements: (Type | undefined)[] }
    // The message `target.name(…)` of a handler, with the type of its reply.
    | { kind: 'message'; reply: Type | undefined }
    // The type of a block that ends with `return` or `abort`.
    | { kind: 'never' }

type Bindings = Map<Sym, Type | undefined>

// Finds the module `name` that the file `from` imports.
export type ModuleFinder = (name: string, from: string) => Analysis | undefined

const builtin = (name: string, ...args: (Type | undefined)[]): Type =>
    ({ kind: 'nominal', sym: builtins.get(name)!, args })

const isBuiltin = (t: Type | undefined, name: string): t is Type & { kind: 'nominal' } =>
    t?.kind === 'nominal' && t.sym === builtins.get(name)

const comparisons = ['==', '!=', '<', '<=', '>', '>=']

// The methods that operators call when the left operand is a record or an
// enum value (grammar §4.8), as far as they decide the type of the result.
const operatorMethods = new Map([['+', 'plus'], ['-', 'minus'], ['*', 'times'], ['/', 'over'], ['%', 'remainder']])

// Answers for the workspace as it is: a change of a file calls for a new
// instance.
export class Types {
    private readonly findModule: ModuleFinder
    private readonly known = new Map<object, Type | undefined>()
    private readonly exports = new Map<string, Sym[]>()

    constructor(findModule: ModuleFinder) {
        this.findModule = findModule
    }

    // MARK: References

    resolve(module: Analysis, r: Reference): Sym[] {
        switch (r.kind) {
            case 'symbols': return r.symbols.flatMap(s => this.imported(s))
            case 'export': return this.imported(r.fallback)
            case 'module': return []
            case 'member': return this.member(module, r.expr.target, r.expr.name?.name)
            case 'typeMember': return this.staticMembers(r.module[0]).filter(m => m.name === r.name)
            case 'pattern': return this.patternPath(module, r.pattern, r.subject)[r.index] ?? []
            case 'tag': return this.staticNamed(this.imported(r.owner[0])[0], r.name)
            case 'argumentLabel': return this.callees(module, r.call).flatMap(s => s.params.filter(p => p.name === r.label))
            case 'patternLabel': {
                const target = this.patternPath(module, r.pattern, r.subject).at(-1)
                return target?.flatMap(s => s.params.filter(p => p.name === r.label)) ?? []
            }
            case 'event': return r.source.length ? this.events(this.valueType(r.source[0]), r.name) : []
            case 'emit': return r.actor ? this.events(this.typeOfSymbol(r.actor), r.name) : []
            case 'projected': return this.membersOf(this.typeOfSymbol(r.projection)).filter(m => m.name === r.name)
        }
    }

    // The declarations that an imported name stands for; other symbols, and
    // names that are not found, stand for themselves.
    imported(sym: Sym): Sym[] {
        if (sym.kind !== 'import' || sym.importFrom === undefined) return [sym]
        const exported = this.exportsOf(sym.importFrom, sym.module.uri).filter(s => s.name === sym.importName)
        return exported.length ? exported : [sym]
    }

    exportsOf(module: string, from: string): Sym[] {
        const key = `${module} ${from}`
        let exported = this.exports.get(key)
        if (!exported) {
            exported = [...(this.findModule(module, from)?.top.values() ?? [])].flat().filter(s => s.exported)
            this.exports.set(key, exported)
        }
        return exported
    }

    private events(t: Type | undefined, name: string): Sym[] {
        return this.membersOf(t).filter(m => m.kind === 'event' && m.name === name)
    }

    // MARK: Members

    // The names after `Type.` or `module.`.
    staticMembers(sym: Sym): Sym[] {
        switch (sym.kind) {
            case 'module': return sym.importFrom === undefined ? [] : this.exportsOf(sym.importFrom, sym.module.uri)
            case 'enum': return sym.members.filter(m => m.kind === 'case')
            case 'protocol': case 'actor': case 'projection':
                return this.membersOf(this.typeOfSymbol(sym)).filter(m => m.kind === 'handler' || m.kind === 'event')
            default: return []
        }
    }

    private staticNamed(sym: Sym | undefined, name: string): Sym[] {
        return sym ? this.staticMembers(sym).filter(m => m.name === name) : []
    }

    // The type or module that an expression names, for `Shape.Circle`.
    private staticOwner(module: Analysis, e: Expr): Sym | undefined {
        if (e.kind !== 'name') return undefined
        const symbols = module.symbolsOf.get(e.name)?.flatMap(s => this.imported(s)) ?? []
        return symbols.length === 1 && (isType(symbols[0]) || symbols[0].kind === 'module') ? symbols[0] : undefined
    }

    // The names that may follow the dot after `target`.
    membersAfter(module: Analysis, target: Expr): Sym[] {
        const owner = this.staticOwner(module, target)
        return owner ? this.staticMembers(owner) : this.membersOf(this.typeOf(module, target))
    }

    private member(module: Analysis, target: Expr, name: string | undefined): Sym[] {
        return this.membersAfter(module, target).filter(m => m.name === name)
    }

    // The members of the values of a type. For an actor these are its
    // messages: its state is private.
    membersOf(t: Type | undefined, visited = new Set<Sym>()): Sym[] {
        if (t?.kind === 'optional') return this.membersOf(t.inner, visited)
        if (t?.kind !== 'nominal' || visited.has(t.sym)) return []
        const sym = t.sym
        visited.add(sym)
        const inherited = (types: NamedType[]) =>
            types.flatMap(n => this.membersOf(this.typeOfExpr(sym.module, n, new Map()), visited))
        switch (sym.kind) {
            case 'record': case 'enum': {
                const own = sym.members.filter(m => m.kind === 'field' || m.kind === 'function')
                return this.withInherited(own, inherited(sym.conformances))
            }
            case 'protocol': return this.withInherited(sym.members, inherited(sym.conformances))
            case 'actor': case 'mixin': {
                const own = sym.members.filter(m => m.kind === 'handler')
                return this.withInherited(own, inherited([...sym.mixins, ...sym.conformances]))
            }
            case 'projection':
                return inherited(sym.base ? [sym.base] : []).filter(m => sym.baseMembers!.includes(m.name))
            case 'type parameter': return inherited(sym.bounds)
            default: return []
        }
    }

    private withInherited(own: Sym[], inherited: Sym[]): Sym[] {
        return [...own, ...inherited.filter(m => !own.some(o => o.name === m.name))]
    }

    // MARK: Patterns

    // The symbols that the segments of a constructor pattern's path stand for.
    private patternPath(module: Analysis, p: ConstructorPattern, subject: TypeSource): Sym[][] {
        const root = module.patternRoots.get(p)
        if (!root) {
            const t = this.unwrapped(this.sourceType(module, subject))
            if (p.path.length > 1 || t?.kind !== 'nominal') return []
            return [t.sym.members.filter(m => m.kind === 'case' && m.name === p.path[0].name)]
        }
        const path = [root.flatMap(s => this.imported(s))]
        for (const segment of p.path.slice(1)) {
            const owner = path.at(-1)![0]
            path.push(owner ? this.staticNamed(owner, segment.name) : [])
        }
        return path
    }

    private unwrapped(t: Type | undefined): Type | undefined {
        return t?.kind === 'optional' ? t.inner : t
    }

    private sourceType(module: Analysis, source: TypeSource): Type | undefined {
        switch (source.from) {
            case 'unknown': return undefined
            case 'type': return this.typeOfExpr(module, source.type)
            case 'expr': return this.typeOf(module, source.expr)
            case 'element': return this.elementOf(this.sourceType(module, source.of))
            case 'component': {
                const t = this.sourceType(module, source.of)
                if (t?.kind === 'tuple') return t.elements[source.index]
                return isBuiltin(t, 'Pair') ? t.args[source.index] : undefined
            }
            case 'constructor': {
                const target = this.patternPath(module, source.pattern, source.of).at(-1)?.[0]
                const subject = this.unwrapped(this.sourceType(module, source.of))
                const owner = target?.kind === 'case' ? target.parent! : target
                if (subject?.kind === 'nominal' && subject.sym === owner) return subject
                return owner?.kind === 'record' || owner?.kind === 'enum' ? this.typeOfSymbol(owner) : undefined
            }
            case 'argument': {
                const target = this.patternPath(module, source.pattern, source.of).at(-1)?.[0]
                const field = source.label ? target?.params.find(p => p.name === source.label) : target?.params[source.index]
                if (!target || !field?.type) return undefined
                const subject = this.unwrapped(this.sourceType(module, source.of))
                const owner = target.kind === 'case' ? target.parent! : target
                return this.typeOfExpr(target.module, field.type, this.bindings(owner, subject))
            }
        }
    }

    private elementOf(t: Type | undefined): Type | undefined {
        const list = this.unwrapped(t)
        if (isBuiltin(list, 'List')) return list.args[0]
        return isBuiltin(list, 'String') ? builtin('Char') : undefined
    }

    // MARK: Types of types

    private typeOfSymbol(sym: Sym): Type {
        return { kind: 'nominal', sym, args: sym.typeParams.map(p => this.typeOfSymbol(p)) }
    }

    // What the type parameters of `owner` are in the type `t`.
    private bindings(owner: Sym, t: Type | undefined): Bindings {
        const args = t?.kind === 'nominal' && t.sym === owner ? t.args : []
        return new Map(owner.typeParams.map((p, i) => [p, args[i]]))
    }

    private typeOfExpr(module: Analysis, t: TypeExpr, bindings: Bindings = new Map()): Type | undefined {
        const inner = (x: TypeExpr) => this.typeOfExpr(module, x, bindings)
        switch (t.kind) {
            case 'error': return undefined
            case 'function': return { kind: 'function', params: t.params.map(inner), result: inner(t.result) }
            case 'tuple': return { kind: 'tuple', elements: t.elements.map(inner) }
            case 'list': return builtin('List', inner(t.element))
            case 'dict': return builtin('Dict', inner(t.key), inner(t.value))
            case 'optional': {
                const wrapped = inner(t.inner)
                return wrapped && { kind: 'optional', inner: wrapped }
            }
            case 'named': {
                const sym = this.namedSymbol(module, t)
                if (!sym) return undefined
                if (bindings.has(sym)) return bindings.get(sym)
                const args = t.args.map(inner)
                if (sym.kind !== 'alias') return { kind: 'nominal', sym, args }
                return this.once(t, () =>
                    this.typeOfExpr(sym.module, sym.type!, new Map(sym.typeParams.map((p, i) => [p, args[i]]))), false)
            }
        }
    }

    private namedSymbol(module: Analysis, t: NamedType): Sym | undefined {
        if (!t.path.length) {
            const found = module.symbolsOf.get(t.name)?.flatMap(s => this.imported(s))[0]
            return found && isType(found) ? found : undefined
        }
        const owner = t.path.length === 1 ? module.symbolsOf.get(t.path[0])?.[0] : undefined
        return this.staticNamed(owner, t.name.name).find(isType)
    }

    // MARK: Types of values

    // Computes the type of `key` unless that is under way already, which a
    // declaration that refers to itself causes. `keep` remembers the result.
    private once(key: object, compute: () => Type | undefined, keep = true): Type | undefined {
        if (this.known.has(key)) return this.known.get(key)
        this.known.set(key, undefined)
        const t = compute()
        if (keep) this.known.set(key, t)
        else this.known.delete(key)
        return t
    }

    // The type of the value that a symbol names.
    valueType(symbol: Sym): Type | undefined {
        const [sym, ...overloads] = this.imported(symbol)
        if (overloads.length) return undefined
        switch (sym.kind) {
            case 'function':
                return {
                    kind: 'function', result: this.resultType(sym),
                    params: sym.params.map(p => p.type && this.typeOfExpr(sym.module, p.type)),
                }
            case 'case': {
                const owner = this.typeOfSymbol(sym.parent!)
                return sym.params.length ? this.constructorType(sym, owner) : owner
            }
            case 'record': return sym.params.length ? this.constructorType(sym, this.typeOfSymbol(sym)) : this.typeOfSymbol(sym)
            case 'actor': return this.constructorType(sym, builtin('Behavior', this.typeOfSymbol(sym)))
            default:
                if (isType(sym) || sym.kind === 'module') return undefined
                if (sym.type) return this.typeOfExpr(sym.module, sym.type)
                return sym.source && this.once(sym, () => this.sourceType(sym.module, sym.source!))
        }
    }

    private constructorType(sym: Sym, result: Type): Type {
        return { kind: 'function', params: sym.params.map(p => p.type && this.typeOfExpr(sym.module, p.type)), result }
    }

    private resultType(sym: Sym): Type | undefined {
        if (sym.type) return this.typeOfExpr(sym.module, sym.type)
        // `return` statements also decide the result of a block.
        const body = sym.body
        return body && 'expr' in body ? this.once(sym, () => this.typeOf(sym.module, body.expr)) : undefined
    }

    typeOf(module: Analysis, e: Expr): Type | undefined {
        return this.once(e, () => this.infer(module, e))
    }

    private infer(module: Analysis, e: Expr): Type | undefined {
        const of = (x: Expr) => this.typeOf(module, x)
        switch (e.kind) {
            case 'literal':
                switch (e.literal) {
                    case 'integer': case 'character': return builtin('Fixnum')
                    case 'fixed': return this.fixedType(module)
                    case 'string literal': return builtin('String')
                    case 'symbol': return builtin('Symbol')
                    case 'true': case 'false': return builtin('Bool')
                    case 'undef': return builtin('Undef')
                    default: return undefined
                }
            case 'name': {
                const symbols = module.symbolsOf.get(e.name)
                return symbols?.length === 1 ? this.valueType(symbols[0]) : undefined
            }
            case 'self': {
                const owner = module.selfOf.get(e)
                return owner?.name ? this.typeOfSymbol(owner) : undefined
            }
            case 'paren': return of(e.inner)
            case 'is': return builtin('Bool')
            case 'unary': {
                if (e.op === '-') return this.operationType(module, e.operand, 'negated', [])
                if (e.op !== 'create') return builtin(e.op === '!' ? 'Bool' : 'Fixnum')
                const behavior = of(e.operand)
                return isBuiltin(behavior, 'Behavior') ? behavior.args[0] : undefined
            }
            case 'binary':
                if (comparisons.includes(e.op)) return builtin('Bool')
                if (e.op === '&&' || e.op === '||') return this.join([of(e.left), of(e.right)])
                if (operatorMethods.has(e.op)) {
                    return this.operationType(module, e.left, operatorMethods.get(e.op)!, [{ value: e.right }])
                }
                if (e.op !== '|>') return builtin('Fixnum')
                return e.right.kind === 'call' ? this.callType(module, e.right.callee, [{ value: e.left }, ...e.right.args])
                    : this.callType(module, e.right, [{ value: e.left }])
            case 'tuple': return { kind: 'tuple', elements: e.elements.map(of) }
            case 'list': return e.elements.length ? builtin('List', this.join(e.elements.map(of))) : undefined
            case 'dict':
                if (!e.entries.length) return undefined
                return builtin('Dict', this.join(e.entries.map(x => of(x.key))), this.join(e.entries.map(x => of(x.value))))
            case 'index': {
                const target = this.unwrapped(of(e.target))
                if (!isBuiltin(target, 'Dict')) return this.elementOf(target)
                return target.args[1] && { kind: 'optional', inner: target.args[1] }
            }
            case 'member': return this.memberType(module, e.target, e.name?.name)
            case 'call': return this.callType(module, e.callee, e.args)
            case 'block': return this.blockType(module, e.block)
            case 'if': {
                const then = this.blockType(module, e.then)
                if (e.otherwise) return this.join([then, of(e.otherwise)])
                return then && this.join([then, builtin('Undef')])
            }
            case 'match': return this.join(e.arms.map(arm => of(arm.body)))
            case 'await': {
                const message = of(e.operand)
                return message?.kind === 'message' ? message.reply : undefined
            }
            case 'lambda': return { kind: 'function', params: e.params.map(p => p.type && this.typeOfExpr(module, p.type)), result: this.lambdaResult(module, e) }
            case 'behavior': case 'error': return undefined
        }
    }

    // The type of a number with a point: the record of the standard library,
    // which such a number needs without an import.
    private fixedType(module: Analysis): Type | undefined {
        const sym = this.exportsOf('std.fixed', module.uri).find(s => s.kind === 'record' && s.name === 'Fixed')
        return sym && this.typeOfSymbol(sym)
    }

    // The type of an operation whose left operand is `target`: a `Fixnum`, or
    // what the method returns that the operator calls.
    private operationType(module: Analysis, target: Expr, method: string, args: Argument[]): Type | undefined {
        const t = this.unwrapped(this.typeOf(module, target))
        if (!t) return undefined
        if (t.kind !== 'nominal' || (t.sym.kind !== 'record' && t.sym.kind !== 'enum')) return builtin('Fixnum')
        const { start, end } = target
        const callee: Expr = { kind: 'member', target, dot: end, name: { name: method, start, end }, start, end }
        return this.callType(module, callee, args)
    }

    private lambdaResult(module: Analysis, e: { returnType?: TypeExpr; body: FnBody }): Type | undefined {
        if (e.returnType) return this.typeOfExpr(module, e.returnType)
        return 'expr' in e.body ? this.typeOf(module, e.body.expr) : undefined
    }

    private blockType(module: Analysis, block: Block): Type | undefined {
        const last = block.statements.at(-1)
        if (last?.kind === 'expr') return this.typeOf(module, last.value)
        if (last?.kind === 'keyword' && ['return', 'abort', 'break', 'continue'].includes(last.keyword)) {
            return { kind: 'never' }
        }
        return builtin('Undef')
    }

    // The type of branches that agree, `undef` aside; undefined otherwise.
    private join(branches: (Type | undefined)[]): Type | undefined {
        const types = branches.filter(t => t?.kind !== 'never')
        const values = types.filter(t => !isBuiltin(t, 'Undef'))
        if (values.some(t => t === undefined)) return undefined
        if (!values.length) return types[0] ?? branches[0]
        const [first, ...others] = values.map(t => this.unwrapped(t)!)
        if (others.some(t => this.describe(t) !== this.describe(first) || symOf(t) !== symOf(first))) return undefined
        const optional = values.length < types.length || values.some(t => t!.kind === 'optional')
        return optional ? { kind: 'optional', inner: first } : first
    }

    private memberType(module: Analysis, target: Expr, name: string | undefined): Type | undefined {
        const owner = this.staticOwner(module, target)
        if (owner) {
            const [member] = this.staticNamed(owner, name ?? '')
            return member && (member.kind === 'handler' || member.kind === 'event') ? builtin('Fixnum') : member && this.valueType(member)
        }
        const t = this.unwrapped(this.typeOf(module, target))
        if (t?.kind !== 'nominal') return undefined
        const field = t.sym.members.find(m => m.kind === 'field' && m.name === name)
        if (t.sym.kind !== 'record' || !field?.type) return undefined
        return this.typeOfExpr(field.module, field.type, this.bindings(t.sym, t))
    }

    // The functions, constructors or handlers that a call may mean.
    callees(module: Analysis, call: Pick<CallExpr, 'callee'>): Sym[] {
        const callee = call.callee
        if (callee.kind === 'name') return module.symbolsOf.get(callee.name)?.flatMap(s => this.imported(s)) ?? []
        return callee.kind === 'member' ? this.member(module, callee.target, callee.name?.name) : []
    }

    private callType(module: Analysis, callee: Expr, args: Argument[]): Type | undefined {
        const symbols = this.callees(module, { callee })
        const [sym] = symbols
        if (sym && ['function', 'handler', 'record', 'case', 'actor'].includes(sym.kind)) {
            // Overloads agree on the result, or the call is left open.
            const results = symbols.map(s => this.resultOfCall(module, s, callee, args))
            return results.length === 1 ? results[0] : this.join(results)
        }
        const t = this.typeOf(module, callee)
        if (t?.kind === 'function') return t.result
        if (isBuiltin(t, 'Requestor') || isBuiltin(t, 'Service')) return { kind: 'message', reply: t.args[1] }
        return undefined
    }

    private resultOfCall(module: Analysis, sym: Sym, callee: Expr, args: Argument[]): Type | undefined {
        const bindings: Bindings = new Map()
        const owner = sym.kind === 'case' ? sym.parent! : sym
        for (const p of owner.typeParams) bindings.set(p, undefined)
        // A method knows the type arguments of the value it is called on.
        if (callee.kind === 'member' && sym.kind !== 'case' && sym.parent) {
            const target = this.unwrapped(this.typeOf(module, callee.target))
            this.bindings(sym.parent, target).forEach((t, p) => bindings.set(p, t))
        }
        args.forEach(({ label, value }, i) => {
            const param = label ? sym.params.find(p => p.name === label.name) : sym.params[i]
            if (param?.type) this.bind(bindings, sym.module, param.type, this.typeOf(module, value))
        })
        if (sym.kind === 'handler') {
            return { kind: 'message', reply: sym.type && this.typeOfExpr(sym.module, sym.type, bindings) }
        }
        if (sym.kind === 'function') {
            return sym.type ? this.typeOfExpr(sym.module, sym.type, bindings) : this.resultType(sym)
        }
        const result: Type = { kind: 'nominal', sym: owner, args: owner.typeParams.map(p => bindings.get(p)) }
        return sym.kind === 'actor' ? builtin('Behavior', result) : result
    }

    // Infers type parameters by matching the type of a parameter with that of
    // its argument.
    private bind(bindings: Bindings, module: Analysis, param: TypeExpr, arg: Type | undefined): void {
        if (!arg) return
        const elements = (params: TypeExpr[], args: (Type | undefined)[]) =>
            params.forEach((p, i) => this.bind(bindings, module, p, args[i]))
        switch (param.kind) {
            case 'named': {
                const sym = this.namedSymbol(module, param)
                if (sym && bindings.has(sym)) {
                    if (!bindings.get(sym)) bindings.set(sym, arg)
                } else if (arg.kind === 'nominal' && arg.sym === sym) {
                    elements(param.args, arg.args)
                }
                break
            }
            case 'optional': this.bind(bindings, module, param.inner, this.unwrapped(arg)); break
            case 'list': this.bind(bindings, module, param.element, this.elementOf(arg)); break
            case 'dict': if (isBuiltin(arg, 'Dict')) elements([param.key, param.value], arg.args); break
            case 'tuple': if (arg.kind === 'tuple') elements(param.elements, arg.elements); break
            case 'function': if (arg.kind === 'function') elements([...param.params, param.result], [...arg.params, arg.result]); break
        }
    }

    // MARK: Text

    // The type as Furca writes it, or undefined when a part is not known.
    describe(t: Type | undefined): string | undefined {
        const all = (types: (Type | undefined)[]) => {
            const texts = types.map(x => this.describe(x))
            return texts.includes(undefined) ? undefined : texts.join(', ')
        }
        switch (t?.kind) {
            case 'nominal': {
                if (!t.args.length) return t.sym.name
                const args = all(t.args)
                return args === undefined ? undefined : `${t.sym.name}<${args}>`
            }
            case 'optional': {
                const inner = this.describe(t.inner)
                return inner && (t.inner.kind === 'function' ? `(${inner})?` : `${inner}?`)
            }
            case 'tuple': {
                const elements = all(t.elements)
                return elements && `(${elements})`
            }
            case 'function': {
                const params = all(t.params)
                const result = this.describe(t.result)
                return params === undefined || !result ? undefined : `fn(${params}) -> ${result}`
            }
            default: return undefined
        }
    }
}

const symOf = (t: Type) => t.kind === 'nominal' ? t.sym : undefined
