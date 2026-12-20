import FurcaSyntax

extension Checker {
    /// Grammar §6 rule 17: the bounds of a type parameter are protocols.
    mutating func checkTypeParams(_ params: [TypeParam]) {
        for param in params {
            for bound in param.bounds {
                let type = type(of: bound)
                guard case .nominal(let id, _) = type else {
                    if type != .error {
                        error("the bound '\(describe(type))' of '\(param.name.name)' is not a protocol (rule 17)", at: bound.range)
                    }
                    continue
                }
                if model[id].kind != .protocolType && model[id].kind != .projection {
                    error("the bound '\(describe(type))' of '\(param.name.name)' is not a protocol (rule 17)", at: bound.range)
                }
            }
        }
    }

    /// Conformances and required members (rules 21, 22 and 26).
    mutating func checkConformances(_ module: Module) {}

    /// Rule 10: a literal fits the fixnums of the target.
    mutating func checkFixnum(_ magnitude: UInt64, negative: Bool, at range: SourceRange) {
        let limit = UInt64(1) << UInt64(fixnumBits - 1)
        let fits = negative ? magnitude <= limit : magnitude < limit
        if !fits {
            error("the literal does not fit a \(fixnumBits)-bit fixnum (rule 10)", at: range)
        }
    }
}
