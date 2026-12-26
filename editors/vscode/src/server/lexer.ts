// The lexical grammar (docs/dev/grammar.md §3) as the compiler's lexer reads
// it (compile/furca/compile/lex.furca, lex_lit.furca, semicolons.furca), with
// the same messages. Offsets are UTF-16 code units, as in the editor.

export interface Range {
    start: number
    end: number
}

export interface SyntaxError extends Range {
    message: string
}

// The kind of a keyword, operator or punctuator is its spelling.
export type TokenKind =
    | 'lower' | 'upper' | 'quoted' | 'integer' | 'fixed' | 'character' | 'string literal' | 'symbol' | 'eof' | 'invalid'
    | (string & {})

export interface Token extends Range {
    kind: TokenKind
    // The name of an identifier or symbol, without backticks and `#`.
    text: string
    // Whether a line break comes before the token.
    newline: boolean
}

export interface Lexed {
    // With the inserted semicolons; the last token is `eof`.
    tokens: Token[]
    comments: Range[]
    errors: SyntaxError[]
}

export const keywords = [
    'abort', 'actor', 'as', 'assert', 'at', 'await', 'become', 'boot', 'break', 'case', 'const', 'continue',
    'create', 'else', 'emit', 'enum', 'event', 'export', 'false', 'fn', 'for', 'from', 'if', 'import', 'in', 'is',
    'let', 'match', 'mixin', 'nil', 'on', 'protocol', 'record', 'return', 'self', 'send', 'test', 'to', 'true',
    'type', 'undef', 'var', 'via', 'while', 'with',
]
const keywordSet = new Set(keywords)

export const assignmentOperators = ['=', '+=', '-=', '*=', '/=', '%=', '&=', '|=', '^=', '<<=', '>>=', '>>>=']
export const operators = [
    '+', '-', '*', '/', '%', '&', '|', '^', '~', '!', '<<', '>>', '>>>', '&&', '||', '|>', '==', '!=', '<', '<=',
    '>', '>=', ...assignmentOperators,
]
const operatorSet = new Set(operators)
const punctuators = ['(', ')', '[', ']', '{', '}', ',', ';', ':', '.', '...', '->', '=>', '?', '$']
// Longest first, so that the first match is the longest token.
const symbols = [...operators, ...punctuators].sort((a, b) => b.length - a.length)

export const isKeyword = (kind: TokenKind) => keywordSet.has(kind)
export const isOperator = (kind: TokenKind) => operatorSet.has(kind)
export const isInsertedSemicolon = (t: Token) => t.kind === ';' && t.start === t.end

const literalKeywords = ['true', 'false', 'nil', 'undef']
const endingKinds = new Set<TokenKind>([
    'lower', 'upper', 'quoted', 'integer', 'fixed', 'character', 'string literal', 'symbol', ...literalKeywords, 'self',
    'return', 'break', 'continue', 'abort', '_', ')', ']', '}', '?', '>', '>>', '>>>',
])
const continuingKinds = new Set<TokenKind>([
    ...operators.filter(op => !['-', '~', '!'].includes(op)), '.', ',', '=>', '->', ')', ']', '}', 'else', 'is',
    'as', 'at', 'to', 'via', 'in', 'from', 'with',
])

// How many digits stand after the point of a number at most.
const fixedPlaces = 4

const identifierRun = /[A-Za-z0-9_]*/y
const quotedRun = /[ -_a-~]*/y
const hexRun = /[0-9A-Fa-f]*/y

const simpleEscapes: Record<string, string> = {
    b: '\b', t: '\t', n: '\n', r: '\r', 0: '\0', '"': '"', "'": "'", '\\': '\\',
}

export function codePointNotation(c: number): string {
    return 'U+' + c.toString(16).toUpperCase().padStart(4, '0')
}

// Why a code point may not stand in a source file (grammar §3.1).
function forbidden(c: number): string | undefined {
    if (c === 9 || c === 10 || c === 13 || (c >= 0x20 && c <= 0x7e)) return undefined
    if (c <= 0x1f || (c >= 0x7f && c <= 0x9f)) return 'control character'
    if (c === 0x061c || c === 0x200e || c === 0x200f || (c >= 0x202a && c <= 0x202e) || (c >= 0x2066 && c <= 0x2069)) {
        return 'bidirectional formatting character'
    }
    return c === 0xfffe || c === 0xffff ? 'noncharacter' : undefined
}

export function lex(text: string): Lexed {
    const lexer = new Lexer(text)
    lexer.run()
    return { tokens: insertSemicolons(lexer.tokens), comments: lexer.comments, errors: lexer.errors }
}

// A `;` at a line break after an ending token, unless the next token
// continues the line, and at the end of the input (grammar §3.3).
function insertSemicolons(tokens: Token[]): Token[] {
    const result: Token[] = []
    let last: Token | undefined
    for (const token of tokens) {
        if (last && endingKinds.has(last.kind)
            && (token.kind === 'eof' || (token.newline && !continuingKinds.has(token.kind)))) {
            result.push({ kind: ';', start: last.end, end: last.end, text: '', newline: false })
        }
        result.push(token)
        last = token
    }
    return result
}

class Lexer {
    readonly tokens: Token[] = []
    readonly comments: Range[] = []
    readonly errors: SyntaxError[] = []
    private readonly text: string
    private pos = 0

    constructor(text: string) {
        this.text = text
    }

    run(): void {
        this.reportForbiddenCharacters()
        for (;;) {
            const newline = this.skipTrivia()
            const start = this.pos
            if (start >= this.text.length) {
                this.tokens.push({ kind: 'eof', start, end: start, text: '', newline })
                return
            }
            const { kind, text } = this.next()
            this.tokens.push({ kind, start, end: this.pos, text, newline })
        }
    }

    private error(message: string, start: number, end: number): { kind: TokenKind; text: string } {
        this.errors.push({ message, start, end })
        return { kind: 'invalid', text: '' }
    }

    private reportForbiddenCharacters(): void {
        for (let i = 0; i < this.text.length; i++) {
            const what = forbidden(this.text.charCodeAt(i))
            if (what) {
                const notation = codePointNotation(this.text.charCodeAt(i))
                this.error(`${what} ${notation} is not allowed in Furca source`, i, i + 1)
            }
        }
    }

    private take(run: RegExp): string {
        run.lastIndex = this.pos
        const taken = run.exec(this.text)![0]
        this.pos += taken.length
        return taken
    }

    // The code point at the position, as a string; empty at the end.
    private character(): string {
        return this.pos < this.text.length ? String.fromCodePoint(this.text.codePointAt(this.pos)!) : ''
    }

    // Skips whitespace and comments; tells whether a line break was among them.
    private skipTrivia(): boolean {
        let newline = false
        for (;;) {
            const c = this.text[this.pos]
            if (c === ' ' || c === '\t') {
                this.pos++
            } else if (c === '\n' || c === '\r') {
                this.pos++
                newline = true
            } else if (this.text.startsWith('//', this.pos)) {
                const start = this.pos
                while (this.pos < this.text.length && !'\r\n'.includes(this.text[this.pos])) this.pos++
                this.comments.push({ start, end: this.pos })
            } else if (this.text.startsWith('/*', this.pos)) {
                const start = this.pos
                this.skipBlockComment()
                this.comments.push({ start, end: this.pos })
                if (/[\r\n]/.test(this.text.slice(start, this.pos))) newline = true
            } else {
                return newline
            }
        }
    }

    // Block comments nest (grammar §3.2).
    private skipBlockComment(): void {
        const start = this.pos
        let depth = 0
        while (this.pos < this.text.length) {
            if (this.text.startsWith('/*', this.pos)) {
                depth++
                this.pos += 2
            } else if (this.text.startsWith('*/', this.pos)) {
                depth--
                this.pos += 2
                if (depth === 0) return
            } else {
                this.pos++
            }
        }
        this.error('unterminated block comment', start, start + 2)
    }

    private next(): { kind: TokenKind; text: string } {
        const c = this.text[this.pos]
        if (/[a-z_]/.test(c)) {
            const text = this.take(identifierRun)
            return text === '_' || keywordSet.has(text) ? { kind: text, text: '' } : { kind: 'lower', text }
        }
        if (/[A-Z]/.test(c)) return { kind: 'upper', text: this.take(identifierRun) }
        if (c === '`') return this.quotedIdentifier()
        if (/[0-9]/.test(c)) return this.number()
        if (c === "'") return this.characterLiteral()
        if (c === '"') return { kind: this.quoted('"', 'string literal') ? 'string literal' : 'invalid', text: '' }
        if (c === '#') return this.symbol()
        const symbol = symbols.find(s => this.text.startsWith(s, this.pos))
        if (symbol) {
            this.pos += symbol.length
            return { kind: symbol, text: '' }
        }
        return this.unexpectedCharacter()
    }

    private quotedIdentifier() {
        const start = this.pos++
        const text = this.take(quotedRun)
        if (this.text[this.pos] !== '`') {
            return this.error("unterminated quoted identifier; a quoted identifier holds printable ASCII and ends with '`'",
                start, this.pos)
        }
        this.pos++
        return text === '' ? this.error('empty quoted identifier', start, this.pos) : { kind: 'quoted', text }
    }

    private unexpectedCharacter() {
        const start = this.pos
        const character = this.character()
        this.pos += character.length
        const c = character.codePointAt(0)!
        if (forbidden(c)) return { kind: 'invalid', text: '' }  // reported already
        const shown = c >= 0x21 && c <= 0x7e ? `'${character}'` : codePointNotation(c)
        const hint = /\p{Alphabetic}/u.test(character) ? '; names are ASCII-only' : ''
        return this.error(`unexpected character ${shown}${hint}`, start, this.pos)
    }

    // The whole run of letters, digits and `_` is one token, so `12ab` is one
    // bad literal. A point belongs to the number when a digit follows it.
    private number() {
        const start = this.pos
        const run = this.take(identifierRun)
        if (this.text[this.pos] === '#' && /^[0-9]+$/.test(run)) return this.radixInteger(run, start)
        if (/^\.[0-9]/.test(this.text.slice(this.pos, this.pos + 2))) return this.fixed(run, start)
        if (run[0] === '0' && run.length > 1) {
            return this.error('leading zeros are not allowed in an integer literal', start, this.pos)
        }
        return this.integerValue(run, start, 10)
    }

    // A number with a point, a value of the record `Fixed` of `std.fixed`.
    // `whole` is what stands before the point.
    private fixed(whole: string, start: number) {
        const first = ++this.pos
        const places = this.take(identifierRun)
        if (whole[0] === '0' && whole.length > 1) {
            return this.error('leading zeros are not allowed in a number', start, this.pos)
        }
        const before = this.integerValue(whole, start, 10)
        if (before.kind === 'invalid') return before
        const wrong = places.search(/[^0-9]/)
        if (wrong >= 0) {
            const message = `'${places[wrong]}' is not valid after the point of a number, where only decimal digits stand`
            return this.error(message, first + wrong, first + wrong + 1)
        }
        if (places.length > fixedPlaces) {
            return this.error('a number has at most four places after the point', start, this.pos)
        }
        if (BigInt(whole.replaceAll('_', '') + places.padEnd(fixedPlaces, '0')) >= 1n << 64n) {
            return this.error('the number is too large', start, this.pos)
        }
        return { kind: 'fixed', text: '' }
    }

    private radixInteger(prefix: string, start: number) {
        const prefixEnd = this.pos++
        const digits = this.take(identifierRun)
        const radix = Number(prefix)
        if (prefix[0] === '0' || prefix.length > 2 || radix < 2 || radix > 36) {
            return this.error(`radix ${prefix} is not valid; a radix is from 2 to 36 without leading zeros`, start, prefixEnd)
        }
        if (digits === '') return this.error(`expected digits after '${prefix}#'`, start, this.pos)
        return this.integerValue(digits, prefixEnd + 1, radix)
    }

    private integerValue(digits: string, start: number, radix: number) {
        let value = 0n
        for (let i = 0; i < digits.length; i++) {
            if (digits[i] === '_') {
                if (i === 0 || digits[i - 1] === '_' || i === digits.length - 1) {
                    return this.error("'_' must stand between two digits", start + i, start + i + 1)
                }
                continue
            }
            const digit = parseInt(digits[i], 36)
            if (digit >= radix) {
                const what = radix === 10 ? 'a decimal literal' : `radix ${radix}`
                return this.error(`the digit '${digits[i]}' is not valid in ${what}`, start + i, start + i + 1)
            }
            value = value * BigInt(radix) + BigInt(digit)
        }
        if (value >= 1n << 64n) return this.error('integer literal is too large', start, start + digits.length)
        return { kind: 'integer', text: '' }
    }

    private characterLiteral() {
        const start = this.pos
        const content = this.quoted("'", 'character literal')
        if (!content) return { kind: 'invalid', text: '' }
        if (content.count === 0) return this.error('empty character literal', start, this.pos)
        if (content.count > 1) {
            return this.error('a character literal holds one code point; use a string literal for more', start, this.pos)
        }
        return { kind: 'character', text: '' }
    }

    // The number of code points between two quotes, or undefined after an
    // error. Scanning goes on after a bad escape, so that it gives one error.
    private quoted(quote: string, what: string): { count: number } | undefined {
        const start = this.pos++
        let count = 0
        let valid = true
        for (;;) {
            const c = this.character()
            if (c === '' || c === '\n' || c === '\r') {
                this.error(`unterminated ${what}; it must end on the same line, and \\n writes a line break`, start, start + 1)
                return undefined
            }
            if (c === '\\') {
                valid = this.escape() && valid
            } else {
                this.pos += c.length
                if (c === quote) return valid ? { count } : undefined
            }
            count++
        }
    }

    private escape(): boolean {
        const start = this.pos++
        const c = this.character()
        if (c === '' || c === '\n' || c === '\r') return false  // the caller reports the literal
        this.pos += c.length
        if (c in simpleEscapes) return true
        if (c === 'u') return this.unicodeEscape(start)
        const shown = c >= '!' && c <= '~' ? `\\${c}` : `\\ followed by ${codePointNotation(c.codePointAt(0)!)}`
        this.error(`unknown escape sequence '${shown}'; the escapes are \\b \\t \\n \\r \\0 \\" \\' \\\\ and \\u{…}`,
            start, this.pos)
        return false
    }

    private unicodeEscape(start: number): boolean {
        const fail = (message: string) => {
            this.error(message, start, this.pos)
            return false
        }
        if (this.text[this.pos] !== '{') return fail("expected '{' after \\u")
        this.pos++
        const digits = this.take(hexRun)
        if (this.text[this.pos] !== '}') return fail("expected hexadecimal digits and '}' in \\u{…}")
        this.pos++
        if (digits.length < 1 || digits.length > 6) return fail('\\u{…} takes 1 to 6 hexadecimal digits')
        const value = parseInt(digits, 16)
        if ((value >= 0xd800 && value <= 0xdfff) || value > 0x10ffff) {
            return fail(`U+${digits.toUpperCase()} is not a Unicode scalar value`)
        }
        return true
    }

    // `#name`. The assembly spellings `#t`, `#f`, `#nil` and `#?` get a hint
    // to Furca's spelling.
    private symbol() {
        const start = this.pos++
        if (this.text[this.pos] === '?') {
            this.pos++
            return this.error("'#?' is not Furca; write 'undef'", start, this.pos)
        }
        const name = this.take(identifierRun)
        if (name === '' || /^[0-9]/.test(name)) return this.error("expected a name after '#'", start, this.pos)
        const literal = name === 't' ? 'true' : name === 'f' ? 'false' : name
        if (literalKeywords.includes(literal)) {
            return this.error(`'#${name}' is not a symbol; write '${literal}'`, start, this.pos)
        }
        if (name === '_' || keywordSet.has(name)) {
            const what = name === '_' ? 'the wildcard' : 'a keyword'
            return this.error(`'#${name}' is not a symbol: '${name}' is ${what}`, start, this.pos)
        }
        return { kind: 'symbol', text: name }
    }
}
