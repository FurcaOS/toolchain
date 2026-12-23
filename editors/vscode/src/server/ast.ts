// The syntax tree (docs/dev/grammar.md §4). Ranges are UTF-16 offsets.
import type { Range } from './lexer.ts'

export interface Ident extends Range {
    name: string
}

export interface NamedType extends Range {
    kind: 'named'
    // The modules before the name, as in `build.Package`.
    path: Ident[]
    name: Ident
    args: TypeExpr[]
}

export type TypeExpr = NamedType | (Range & (
    | { kind: 'function'; params: TypeExpr[]; result: TypeExpr }
    | { kind: 'optional'; inner: TypeExpr }
    | { kind: 'tuple'; elements: TypeExpr[] }
    | { kind: 'list'; element: TypeExpr }
    | { kind: 'dict'; key: TypeExpr; value: TypeExpr }
    | { kind: 'error'; children: TypeExpr[] }
))

export interface PatternArg {
    label?: Ident
    pattern: Pattern
}

export type ConstructorPattern = Range & { kind: 'constructor'; path: Ident[]; args?: PatternArg[] }

export type Pattern = ConstructorPattern | (Range & (
    | { kind: 'wildcard' }
    | { kind: 'binding'; name: Ident }
    | { kind: 'literal' }
    | { kind: 'tagPath'; path: Ident[] }
    | { kind: 'tagExpr'; value: Expr }
    | { kind: 'tuple'; elements: Pattern[] }
    | { kind: 'list'; elements: Pattern[]; rest?: Pattern }
    | { kind: 'or'; alternatives: Pattern[] }
    | { kind: 'as'; inner: Pattern; name: Ident }
    | { kind: 'typed'; inner: Pattern; type: TypeExpr }
    | { kind: 'error'; children: Pattern[] }
))

export interface Argument {
    label?: Ident
    value: Expr
}

export interface MatchArm extends Range {
    pattern: Pattern
    guard?: Expr
    body: Expr
}

export type Condition = { pattern?: Pattern; value: Expr }

export type NameExpr = Range & { kind: 'name'; name: Ident }
// `name` is missing when no name follows the dot.
export type MemberExpr = Range & { kind: 'member'; target: Expr; dot: number; name?: Ident }
export type CallExpr = Range & { kind: 'call'; callee: Expr; args: Argument[] }

export type Expr = NameExpr | MemberExpr | CallExpr | (Range & (
    | { kind: 'literal'; literal: string }
    | { kind: 'self' }
    | { kind: 'unary'; op: string; operand: Expr }
    | { kind: 'binary'; op: string; left: Expr; right: Expr }
    | { kind: 'is'; value: Expr; type: TypeExpr }
    | { kind: 'index'; target: Expr; key: Expr }
    | { kind: 'paren'; inner: Expr }
    | { kind: 'tuple'; elements: Expr[] }
    | { kind: 'list'; elements: Expr[]; rest?: Expr }
    | { kind: 'dict'; entries: { key: Expr; value: Expr }[] }
    | { kind: 'block'; block: Block }
    | { kind: 'if'; condition: Condition; then: Block; otherwise?: Expr }
    | { kind: 'match'; subject: Expr; arms: MatchArm[] }
    | { kind: 'behavior'; members: ActorMember[] }
    | { kind: 'lambda'; params: Param[]; returnType?: TypeExpr; body: FnBody }
    | { kind: 'await'; operand: Expr; failure?: { binding?: Ident; block: Block } }
    // What the parser could read of a broken expression.
    | { kind: 'error'; children: Expr[] }
))

export interface Block extends Range {
    statements: Stmt[]
}

export type Stmt = Range & (
    | { kind: 'let'; pattern: Pattern; type?: TypeExpr; value: Expr }
    | { kind: 'var'; name: Ident; type?: TypeExpr; value: Expr }
    | { kind: 'assign'; target: Ident; value: Expr }
    // `return`, `break`, `continue`, `become`, `abort`, `assert`.
    | { kind: 'keyword'; keyword: string; value?: Expr }
    | { kind: 'send'; message: Expr; receiver?: Expr; sponsor?: Expr }
    | { kind: 'emit'; name: Ident; args: Argument[] }
    | { kind: 'while'; condition: Condition; body: Block }
    | { kind: 'for'; pattern: Pattern; sequence: Expr; body: Block }
    | { kind: 'fn'; decl: FnDecl }
    | { kind: 'expr'; value: Expr }
)

export type FnBody = { block: Block } | { expr: Expr }

export interface TypeParam extends Range {
    name: Ident
    bounds: NamedType[]
}

export interface Param extends Range {
    binding?: 'var' | 'let'
    name: Ident
    type?: TypeExpr
    defaultValue?: Expr
}

// `headEnd` of a declaration is the end of what comes before its body, for
// hovers.
interface Head extends Range {
    headEnd: number
}

export interface FnDecl extends Head {
    kind: 'fn'
    name: Ident
    typeParams: TypeParam[]
    params: Param[]
    returnType?: TypeExpr
    body?: FnBody
}

export interface FieldDecl extends Range {
    kind: 'field'
    mutable: boolean
    name: Ident
    type?: TypeExpr
    value: Expr
}

export interface EventDecl extends Head {
    kind: 'event'
    name: Ident
    params: Param[]
}

export type HandlerHead =
    | { kind: 'selector'; name: Ident; params: Param[]; returnType?: TypeExpr }
    | { kind: 'event'; source: Ident; name: Ident; params: Param[] }
    | { kind: 'pattern'; pattern: Pattern }

export interface Handler extends Head {
    kind: 'handler'
    head: HandlerHead
    guard?: Expr
    body?: Block
}

export type ActorMember = FieldDecl | FnDecl | Handler

export interface EnumCase extends Range {
    name: Ident
    fields?: Param[]
}

export type Decl = FnDecl | (Head & (
    | { kind: 'const'; name: Ident; type?: TypeExpr; value: Expr }
    | { kind: 'alias'; name: Ident; typeParams: TypeParam[]; type: TypeExpr }
    | { kind: 'record'; name: Ident; typeParams: TypeParam[]; fields?: Param[]; conformances: NamedType[]; methods: FnDecl[] }
    | { kind: 'enum'; name: Ident; typeParams: TypeParam[]; conformances: NamedType[]; cases: EnumCase[]; methods: FnDecl[] }
    | { kind: 'protocol'; name: Ident; typeParams: TypeParam[]; conformances: NamedType[]; members: (FnDecl | Handler | EventDecl)[] }
    | { kind: 'projection'; name: Ident; typeParams: TypeParam[]; base: NamedType; members: Ident[] }
    | { kind: 'actor'; name: Ident; typeParams: TypeParam[]; params: Param[]; conformances: NamedType[]; mixins: NamedType[]; members: ActorMember[] }
    | { kind: 'mixin'; name: Ident; typeParams: TypeParam[]; conformances: NamedType[]; members: ActorMember[] }
    | { kind: 'boot'; parameter: Pattern; body: Block }
    | { kind: 'test'; name: Ident; parameter?: Pattern; body: Block }
))

export interface TopItem {
    exported: boolean
    decl: Decl
}

export interface ImportItem extends Range {
    name: Ident
    alias?: Ident
    type?: TypeExpr
}

// A package path, or undefined for the URL of a module in another language.
export type ModuleRef = Ident[] | undefined

export type ImportDecl = Range & (
    | { kind: 'items'; items: ImportItem[]; source: ModuleRef }
    // `import std from …` and `import collections.list`.
    | { kind: 'whole'; local: Ident; source: ModuleRef }
)

export interface Module {
    imports: ImportDecl[]
    items: TopItem[]
}
