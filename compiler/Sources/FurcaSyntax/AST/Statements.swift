// The nodes of grammar §4.7: blocks and statements.

/// `{ … }`; as an expression, its value is that of its last statement.
public struct Block: Hashable, Sendable {
    public let id: NodeID
    public let range: SourceRange
    public let statements: [Stmt]

    public init(id: NodeID, range: SourceRange, statements: [Stmt]) {
        self.id = id
        self.range = range
        self.statements = statements
    }
}

public struct Stmt: Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        /// `let pattern: T = value`; the value may be an `await`.
        case `let`(Pattern, type: TypeExpr?, value: Expr)
        case `var`(Ident, type: TypeExpr?, value: Expr)
        /// `x = e`, `x += e`, …; `op` is an assignment operator.
        case assign(target: Ident, op: Operator, value: Expr)
        /// An expression or an `await`.
        case expr(Expr)
        case `return`(Expr?)
        case `break`
        case `continue`
        /// `send m to a via s`; `send cell.read()` has no `to`.
        case send(message: Expr, to: Expr?, via: Expr?)
        /// `emit tick(count)`.
        case emit(Ident, args: [Argument])
        case become(Expr)
        case abort(Expr?)
        case assert(Expr)
        case `while`(Condition, Block)
        case `for`(Pattern, in: Expr, Block)
        /// A local function.
        case fn(FnDecl)
    }

    public let id: NodeID
    public let range: SourceRange
    public let kind: Kind

    public init(id: NodeID, range: SourceRange, kind: Kind) {
        self.id = id
        self.range = range
        self.kind = kind
    }
}

/// The condition of `if` and `while`.
public enum Condition: Hashable, Sendable {
    case expr(Expr)
    /// `let pattern = value`.
    case `let`(Pattern, Expr)
}
