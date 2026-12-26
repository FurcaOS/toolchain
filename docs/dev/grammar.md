# Furca grammar

Status: draft 1.5 (2026-12-26). Draft 1.2 resolves the gaps that the first compiler found (§9); draft 1.3 those that running compiled code found; draft 1.4 adds what an optimizer may change (§7); draft 1.5 lets operators call methods of records and enums (§4.8). Written against the uFork documentation at commit `9401339` (2026-12-09) of <https://github.com/organix/uFork>.

This document defines the concrete syntax of Furca in EBNF: how characters form tokens (§3) and how tokens form a module (§4). It explains semantics only where they motivate the syntax; §7 summarises how each construct maps to the uFork intermediate representation (IR). Type checking, the standard library, the package manifest and the binary format are out of scope, apart from the decisions about them that shape the language (§4.10, §8.8, §9). §9 records the design decisions taken so far.

## Contents

1. [Design basis](#1-design-basis)
2. [Notation](#2-notation)
3. [Lexical grammar](#3-lexical-grammar)
4. [Syntactic grammar](#4-syntactic-grammar)
5. [Disambiguation](#5-disambiguation)
6. [Rules outside the grammar](#6-rules-outside-the-grammar)
7. [Mapping to the uFork IR](#7-mapping-to-the-ufork-ir)
8. [Examples](#8-examples)
9. [Decisions](#9-decisions)

Appendix A. [Complete grammar](#appendix-a-complete-grammar)

## 1. Design basis

Furca compiles to the uFork IR, as uFork's own assembly, Scheme and Humus front ends do, so its syntax follows from what the uFork virtual machine can express. The table lists the uFork facts that shaped the grammar.

| uFork fact | Consequence for Furca's syntax |
|---|---|
| A program is a set of IR modules, each with `import`, `define` and `export` sections ([ir.md]). | One source file is one module. `import`, `export` and module-level `const` map onto the three sections (§4.1). |
| Values are fixnums, the literals `#?` `#nil` `#t` `#f`, pairs, dicts, types, quads and capabilities. There are no strings and no floating-point numbers ([ir.md], [vm.md]). | The numbers of the machine are integer and character literals. A number with a point, such as `12.99`, is a record of the standard library. Strings are lists of code points. The literal keywords `undef`, `nil`, `true`, `false` use the IR names (§3.5). |
| A pair is written `a,b,c`, meaning `a,(b,c)` ([proto.md], [style.md]). | A tuple `(a, b, c)` denotes exactly that pair chain; a list `[a, b]` adds the `#nil` terminator (§4.8). |
| `#f`, `#?`, `#nil` and `0` are falsy ([asm.md]). | Conditions use the same rule (§4.8). |
| Operations are total: wrong operand types yield `#?`, and only an abort stops a computation ([errors.md]). | There are no exceptions. `abort` and `assert` are the failure statements (§4.7). Because a wrong type does not stop a computation, values that arrive in messages are checked against their declared types (§4.10). |
| An actor handles one message at a time, and its `send`, `create` and `become` effects apply when the handler commits ([ufork.md], [proto.md]). | `send` and `become` statements and the `create` operator. A handler body is a transaction (§4.5). |
| `become` is the only form of mutation ([tutorial]). | The assignable `var` fields of an actor are shorthand for `become` (§4.5). |
| A behavior has the signature `state <- msg`; object protocols use messages `selector,customer,request` with fixnum selectors ([proto.md]). | `actor Name(state) { … }` declarations with pattern handlers and selector handlers `on name(args) -> T`, whose selectors are fixnum tags (§4.4, §4.5). |
| Services expect the customer first (`cust,req`), and so do the clock, random and blob devices ([proto.md], [clock_dev.md]). | `await svc(args)` and `await obj.name(args)` pass a generated continuation actor as the customer, and the predefined protocol `Service<A, R>` gives a service a type (§4.7). |
| Requestors take requests `to_cancel,callback,input` and reply `#t,output` or `#f,error` ([requestor.md]). | `await` speaks this protocol when the callee is a requestor, and `await … else err { … }` handles a failure (§4.7). |
| The TCP device listens through a requestor whose input names the listener and whose output is a `stop` capability ([tcp_dev.md]). | Event handlers subscribe to their sources with the same kind of listen request (§4.5). |
| The timer device sends one delayed message per request, and the I/O device one character per read request ([timer_dev.md], [io_dev.md]). | Driver actors of the standard library serve listen requests on top of such devices, so that they can be event sources (§4.5). |
| Custom types have an arity from 0 to 3 and tag quads; `typeq` tests types ([ir.md], [vm.md]). | `record` and `enum` declarations, the `is` operator and type patterns (§4.3, §4.9). |
| The bootstrap actor receives a dictionary of device capabilities ([boot.md]). | `boot(caps) { … }` declares the entry point of a program (§4.6). |
| A testable module exports `test`, a behavior that reports to a judge ([testing.md]). | `test` declarations (§4.6). |
| `actor post` sends a message under an explicit sponsor ([sponsor.md]). | `send … via sponsor` (§4.7). |
| Assembly names are ASCII-only for security reasons, and exotic names are quoted ([asm.md]). | ASCII identifiers, backquoted names for foreign symbols, no bidirectional control characters (§3.1, §3.4). |
| Assembly writes radix and character literals as `16#F0a1` and `'A'` ([asm.md]). | The same literal syntax (§3.5). |
| Humus writes `CREATE`, `SEND … TO` and `BECOME`, and matches captured values with `$x` ([lib.hum]). | The keywords `create`, `send … to` and `become`; pin patterns `$x` (§4.9). |
| Identifiers are snake_case ([style.md]). | Value names are snake_case by convention. Type names use UpperCamelCase because the grammar distinguishes the two (§3.4). |

[ir.md]: https://github.com/organix/uFork/blob/main/docs/ir.md
[vm.md]: https://github.com/organix/uFork/blob/main/docs/vm.md
[asm.md]: https://github.com/organix/uFork/blob/main/docs/asm.md
[proto.md]: https://github.com/organix/uFork/blob/main/docs/proto.md
[style.md]: https://github.com/organix/uFork/blob/main/docs/style.md
[errors.md]: https://github.com/organix/uFork/blob/main/docs/errors.md
[ufork.md]: https://github.com/organix/uFork/blob/main/docs/ufork.md
[clock_dev.md]: https://github.com/organix/uFork/blob/main/docs/clock_dev.md
[boot.md]: https://github.com/organix/uFork/blob/main/docs/boot.md
[testing.md]: https://github.com/organix/uFork/blob/main/docs/testing.md
[sponsor.md]: https://github.com/organix/uFork/blob/main/docs/sponsor.md
[ocaps.md]: https://github.com/organix/uFork/blob/main/docs/ocaps.md
[scheme.md]: https://github.com/organix/uFork/blob/main/docs/scheme.md
[requestor.md]: https://github.com/organix/uFork/blob/main/docs/requestor.md
[timer_dev.md]: https://github.com/organix/uFork/blob/main/docs/timer_dev.md
[tcp_dev.md]: https://github.com/organix/uFork/blob/main/docs/tcp_dev.md
[io_dev.md]: https://github.com/organix/uFork/blob/main/docs/io_dev.md
[lib.hum]: https://github.com/organix/uFork/blob/main/lib/lib.hum
[tutorial]: https://ufork.org/tutorial/race.html

## 2. Notation

The grammar uses the EBNF notation of the [W3C XML specification](https://www.w3.org/TR/xml/#sec-notation). It was chosen over ISO/IEC 14977 because it has character ranges and code-point escapes, which the lexical grammar needs, and because railroad-diagram generators accept it as is.

| Notation | Meaning |
|---|---|
| `Name ::= …` | defines the symbol `Name` |
| `'abc'`, `"abc"` | the literal text `abc` |
| `#xN` | the code point with hexadecimal value `N` |
| `[a-z#x80-#xFF]` | one code point from the listed ranges and values |
| `A B` | `A` followed by `B` |
| `A \| B` | `A` or `B` |
| `A - B` | anything that `A` matches and `B` does not |
| `A?`, `A*`, `A+` | `A` once or not at all, any number of times, at least once |
| `( … )` | grouping |
| `/* … */` | comment |

Productions in §3 describe code points. Productions in §4 describe tokens: a quoted string there stands for the token with that spelling. Whitespace, line breaks and comments may appear between any two tokens and are not mentioned in §4.

## 3. Lexical grammar

### 3.1 Source text

A source file is Unicode text encoded as UTF-8. The lexer splits it into tokens and always takes the longest token possible at the current position.

```ebnf
Input          ::= ( Token | Whitespace | LineBreak | Comment )*
Token          ::= Identifier | Keyword | IntegerLiteral | FixedLiteral
                 | CharLiteral | StringLiteral | SymbolLiteral | Operator | Punctuator
SourceChar     ::= ( [#x9#xA#xD#x20-#x7E] | [#xA0-#xD7FF] | [#xE000-#xFFFD]
                   | [#x10000-#x10FFFF] ) - BidiControl
BidiControl    ::= [#x61C#x200E#x200F#x202A-#x202E#x2066-#x2069]
```

Control characters other than tab and line breaks, and the bidirectional formatting characters, are rejected everywhere, comments and strings included. This rules out "Trojan Source" attacks, in which such characters make code display differently from how it parses. It continues uFork's practice of keeping names ASCII-only for security reasons ([asm.md]).

### 3.2 Whitespace, line breaks and comments

```ebnf
Whitespace     ::= [#x9#x20]+
LineBreak      ::= #xD #xA | #xA | #xD
Comment        ::= LineComment | BlockComment
LineComment    ::= '//' ( SourceChar - [#xA#xD] )*
BlockComment   ::= '/*' ( '/'* BlockComment
                        | ( SourceChar - [*/] )
                        | '*'+ ( SourceChar - [*/] )
                        | '/'+ ( SourceChar - [*/] ) )* '*'* '*/'
```

Block comments nest: inside a block comment, `/*` opens a nested comment and `*/` closes the innermost one, so a region that is commented out may itself contain comments. A block comment that spans a line break counts as a line break for semicolon insertion (§3.3). By uFork convention ([style.md]), files use `\n` line endings, end with a line break and indent with four spaces.

Comments that start with `///` or `/**` are documentation comments by convention. The grammar does not distinguish them, and the compiler skips them as it skips all comments; [`furca-docc`](../../docc/README.md) reads them and defines where they may stand.

### 3.3 Semicolon insertion

The syntactic grammar separates statements with `;`, but programs rarely write it: the lexer inserts `;` tokens at line breaks. The rule is Go's, extended by one token of look-ahead so that a line may also start with an operator.

At each line break, the lexer inserts `;` when both of these hold:

1. The last token before the line break is an *ending token*:
    - an identifier, `_` or a literal;
    - one of the keywords `true`, `false`, `nil`, `undef`, `self`, `return`, `break`, `continue`, `abort`;
    - one of `)`, `]`, `}`, `?`, `>`, `>>`, `>>>`.
2. The first token after the line break is not a *continuing token*. Blank lines and lines holding only comments are skipped when looking for it. The continuing tokens are:
    - the binary operators except `-`: `+ * / % & | ^ << >> >>> && || |> == != < <= > >=`;
    - the assignment operators `= += -= *= /= %= &= |= ^= <<= >>= >>>=`;
    - one of `.`, `,`, `=>`, `->`, `)`, `]`, `}`;
    - one of the keywords `else`, `is`, `as`, `at`, `to`, `via`, `in`, `from`, `with`.

At the end of the input, `;` is inserted when the first condition holds.

This has some consequences for layout:

- An opening brace stays on the line of the construct it belongs to (`if ready {`, `on read() -> Any {`). A `{` at the start of a line begins a new statement.
- `} else {` may be split into `}` and `else {` on two lines.
- A long expression may be broken before or after a binary operator, with two exceptions. A line that starts with `-` is a new statement that begins with unary minus. A line that ends with `>`, `>>` or `>>>` ends the statement, because these tokens also close type argument lists, as in `assert x is List<Fixnum>`; break such a line before the operator. A leading `.` or `|>` allows the usual chaining layout.
- A `)` or `]` on a line of its own needs no trailing comma before it.
- A line that starts with `(` or `[` never continues the previous line: `f` followed by a line `(x)` is two statements, unlike in JavaScript.

### 3.4 Identifiers and keywords

```ebnf
Identifier     ::= LowerId | UpperId | QuotedId
LowerId        ::= ( ( [a-z] | '_' ) IdentChar* ) - ( Keyword | '_' )
UpperId        ::= [A-Z] IdentChar*
IdentChar      ::= [A-Za-z0-9_]
QuotedId       ::= '`' [#x20-#x5F#x61-#x7E]+ '`'
Keyword        ::= 'abort' | 'actor' | 'as' | 'assert' | 'at' | 'await'
                 | 'become' | 'boot' | 'break' | 'case' | 'const' | 'continue'
                 | 'create' | 'else' | 'emit' | 'enum' | 'event' | 'export' | 'false'
                 | 'fn' | 'for' | 'from' | 'if' | 'import' | 'in' | 'is' | 'let'
                 | 'match' | 'mixin' | 'nil' | 'on' | 'protocol' | 'record'
                 | 'return' | 'self' | 'send' | 'test' | 'to' | 'true' | 'type'
                 | 'undef' | 'var' | 'via' | 'while' | 'with'
```

- Names are ASCII-only, as in uFork assembly, which excludes look-alike characters from other scripts.
- The first character decides the class of an identifier, and the grammar depends on it. An `UpperId` names a type, record, enum case, protocol, mixin, actor behavior or constant. A `LowerId` names a variable, parameter, field, function, module, message selector or event. In patterns, a `LowerId` introduces a binding while an `UpperId` refers to something that already exists (§4.9). In handler heads, `on name(…)` is a selector handler, `on source.name(…)` an event handler, and `on Name(…)` matches a record value (§4.5).
- `_` alone is the wildcard. Names that begin with `_` are `LowerId`s; by convention they are bindings that are not used.
- A `QuotedId` can spell any printable ASCII name. It is needed for names from modules in other uFork languages that are not Furca identifiers, such as `take-2nd` from assembly or a name that is a Furca keyword: ``lib.`test` ``. It may be used wherever §4 says `Identifier`: in references, after `.` and in import lists.
- Conventions, not enforced: `LowerId`s are snake_case like all uFork code ([style.md]), `UpperId`s are UpperCamelCase, and constants may use either form (`E_OK` from `std.asm` is an `UpperId`).

### 3.5 Literals

```ebnf
IntegerLiteral ::= DecimalLiteral | RadixLiteral
DecimalLiteral ::= '0' | [1-9] ( '_'? [0-9] )*
RadixLiteral   ::= Radix '#' RadixDigit ( '_'? RadixDigit )*
FixedLiteral   ::= DecimalLiteral '.' [0-9]+
Radix          ::= [2-9] | [12] [0-9] | '3' [0-6]
RadixDigit     ::= [0-9A-Za-z]
CharLiteral    ::= "'" ( ( SourceChar - [#x27#x5C#xA#xD] ) | Escape ) "'"
StringLiteral  ::= '"' ( ( SourceChar - [#x22#x5C#xA#xD] ) | Escape )* '"'
Escape         ::= #x5C ( [btnr0#x22#x27#x5C] | 'u{' HexDigit+ '}' )
HexDigit       ::= [0-9A-Fa-f]
SymbolLiteral  ::= '#' ( ( LowerId | UpperId ) - ( 't' | 'f' ) )
```

- An integer literal denotes a fixnum. Radix literals use the assembly notation `radix#digits` (`16#F0a1`, `2#1010_0101`) for radixes from 2 to 36, and every digit must be smaller than the radix. `_` may separate digits. Decimal literals and radixes have no leading zeros, as in assembly (`007` and `08#7` are rejected); the digits after `#` may have them, so that bit patterns keep their width (`2#0000_1111`). Negative values are written with unary minus (`-17`), which the compiler folds into a constant. A literal must fit the fixnum width of the target (31-bit two's complement on the Rust/WASM virtual machine, 63-bit on the virtual machine of the operating system, less on 16-bit FPGA cores), otherwise compilation fails.
- A number with a point, such as `12.99` or `0.05`, denotes a value of the record `Fixed` of the module `std.fixed`: `Fixed(raw: n)`, where `n` is the number times 10000. It has one to four digits after the point, without `_`. A point that no digit follows does not belong to the number, so `2.5.round()` calls a method of 2.5, while `.5` and `1.` are errors; there are no exponents. A `-` directly before the number belongs to its value. The module needs no import for such a number, and an own declaration with the name `Fixed` does not change its meaning, but the compiler must find `std.fixed` on the import search path (§4.1), and the type is only written after an import. In `std.fixed` itself, such a number is an error. `n` must fit the fixnum width of the target. The compiler converts no fixnum to a `Fixed`: where a `Fixed` is expected, `5` is an error, and `5.0` is written instead.
- A character literal denotes the fixnum of one code point (`'A'` is 65), as in assembly. The escapes are `\b \t \n \r \0 \" \' \\` and `\u{…}` with 1 to 6 hexadecimal digits naming a Unicode scalar value.
- A string literal denotes the list of its code points, ending in `nil`: `"hi"` equals `['h', 'i']`. uFork's Scheme compiler represents strings the same way. A string cannot span lines; `\n` writes a line break.
- A symbol literal `#name` denotes an interned atom that is compared by identity. Symbols serve as message labels, such as `#audit`, and as abort reasons; message selectors are fixnum tags instead (§4.4). `#` followed by a keyword is not a symbol, and neither are `#t` and `#f`, so the uFork assembly spellings `#?`, `#nil`, `#t` and `#f` are rejected instead of silently meaning something else. Furca writes `undef`, `nil`, `true` and `false`.

### 3.6 Operators and punctuators

```ebnf
Operator       ::= '+' | '-' | '*' | '/' | '%' | '&' | '|' | '^' | '~' | '!'
                 | '<<' | '>>' | '>>>' | '&&' | '||' | '|>'
                 | '==' | '!=' | '<' | '<=' | '>' | '>='
                 | '=' | '+=' | '-=' | '*=' | '/=' | '%=' | '&=' | '|=' | '^='
                 | '<<=' | '>>=' | '>>>='
Punctuator     ::= '(' | ')' | '[' | ']' | '{' | '}' | ',' | ';' | ':' | '.'
                 | '...' | '->' | '=>' | '?' | '$' | '_'
```

Inside a type argument or type parameter list, the parser splits a `>>` or `>>>` token into single `>` tokens, so `List<List<Fixnum>>` is valid.

## 4. Syntactic grammar

The start symbol is `Module`. Most `;` tokens in the productions below are supplied by semicolon insertion (§3.3).

### 4.1 Modules, imports and exports

```ebnf
Module         ::= ';'* ( ImportDecl ';'* )* ( TopItem ';'* )*
ImportDecl     ::= 'import' LowerId 'from' ModuleRef
                 | 'import' '{' ImportItem ( ',' ImportItem )* ','? '}' 'from' ModuleRef
                 | 'import' PackagePath
ImportItem     ::= Identifier ( 'as' Identifier )? TypeAnnotation?
ModuleRef      ::= StringLiteral | PackagePath
PackagePath    ::= LowerId ( '.' LowerId )*
TopItem        ::= 'export'? Declaration | BootDecl | TestDecl
Declaration    ::= ConstDecl | TypeDecl | FnDecl | RecordDecl | EnumDecl
                 | ProtocolDecl | MixinDecl | ActorDecl
```

- A source file is one module and compiles to one uFork IR module. Imports come first.
- `import std from "https://ufork.org/lib/std.asm"` binds the imported module to the local name `std`; its exports are then written `std.name`. The string goes to the loader unchanged (a URL or a relative path), so a Furca module can import modules written in uFork assembly, Scheme or Humus.
- `import collections.list` lets the package manager resolve a package path. Its first segment names a package: the current package by its own name, a dependency by the name that the manifest gives it (§8.8), or `std`, the standard library, which comes with the build tool and needs no dependency. The local name is the last segment, here `list`.
- `import { map, fold as reduce } from collections.list` brings single names into the scope of the module.
- A name imported from a module in another uFork language has no type, so it is an `Any` (§4.10). An import item may give it one: `import { debug_key: Fixnum, clock_key: Fixnum } from "https://ufork.org/lib/dev.asm"`. The linker checks the type of a constant, such as a fixnum key of `dev.asm`, against its value. A procedure gets a function type, as in `import { len: fn([Fixnum]) -> Fixnum } from "https://ufork.org/lib/list.asm"`, and is then called like any function: the arguments and the return address lie on the stack as uFork's `call` expects them. As a value, it is a function like any other. The linker checks that the name is code; the types of the parameters and of the result are taken on trust, and so is the code of a behavior. A procedure that returns more than one value cannot be called from Furca. A behavior is the pair of its code and its state, so the tuple `(fwd_beh, target)` is the behavior that `fwd_beh` of `lib.asm` has with the state `target`; `is Behavior<P>` gives it its type, as `behavior` of `std.assembly` does. A type given to a name from a Furca module must match its declaration. Names reached through a module, such as `dev.clock_key` after `import dev from …`, stay `Any`.
- Declarations are private unless marked `export`. `boot` and `test` declarations are exported under the names `boot` and `test`, which the uFork tools look for.

### 4.2 Constants, type aliases and functions

```ebnf
ConstDecl      ::= 'const' ( LowerId | UpperId ) TypeAnnotation? '=' Expression
TypeDecl       ::= 'type' UpperId TypeParams? '=' Type
TypeParams     ::= '<' TypeParam ( ',' TypeParam )* '>'
TypeParam      ::= UpperId ( ':' NamedType ( '&' NamedType )* )?
TypeAnnotation ::= ':' Type
FnDecl         ::= FnSignature FnBody
FnSignature    ::= 'fn' LowerId TypeParams? '(' ParamList? ')' ReturnType?
ParamList      ::= Param ( ',' Param )* ','?
Param          ::= LowerId TypeAnnotation? ( '=' Expression )?
ReturnType     ::= '->' Type
FnBody         ::= Block | '=' Expression
```

- A `const` becomes an IR definition, so its value must be computable at compile time (§6).
- Functions are synchronous: a call runs inside the current transaction. uFork has no call or return instruction: the caller pushes a return address and enters the function, and the function returns with `jump` to that address ([vm.md]). Top-level functions and the methods of records and enums are pure; effects belong to actors (§6).
- `fn square(n) = n * n` is short for a body that returns one expression.
- Parameters may have default values. Arguments may be passed by position or by name: `clamp(v, high: 10)`.
- The parameters of a function carry types. Its return type is inferred from the body when it is not written, but a function that calls itself, directly or through others, declares it (§4.10). Other modules see the inferred type. An exported function whose return type its module cannot name, such as a type of a module that it does not import, declares it too, or other modules cannot use the function.
- Type parameters make a declaration generic. A bound requires the type argument to conform to protocols: `fn max<T: Ord>(a: T, b: T) -> T` accepts only types that conform to `Ord`, and `<T: Ord & Hash>` requires both protocols. In the body, a value of type `T` has the members of its bounds.

### 4.3 Records and enums

```ebnf
RecordDecl     ::= 'record' UpperId TypeParams? FieldList? Conformance? RecordBody?
RecordBody     ::= '{' ( FnDecl | ';' )* '}'
FieldList      ::= '(' ParamList? ')'
Conformance    ::= ':' NamedType ( ',' NamedType )*
EnumDecl       ::= 'enum' UpperId TypeParams? Conformance? '{' ( EnumMember | ';' )* '}'
EnumMember     ::= 'case' EnumCase ( ',' EnumCase )* | FnDecl
EnumCase       ::= UpperId FieldList?
```

- A record is an immutable value with named fields and methods. Inside a method, the fields and `self` refer to the receiver. A record is built with call syntax, `Point(1, 2)` or `Point(x: 1, y: 2)`, and never changes; a modified copy is a new value.
- An enum is a closed set of cases, each with its own fields, that is, an algebraic data type.
- Every record and every enum case becomes a uFork custom type whose arity is its number of fields, and its values are quads tagged with that type. This makes `is` and constructor patterns cheap: they compile to `typeq`.
- The name of a record, of an enum case with fields or of an actor is its constructor, and can be used as a function value: `let f = Shape.Circle`, then `f(2)`. The constructor of a generic type is only called; a lambda takes its place as a value. The name of a record without a field list, or of a case without fields, is its one value.
- Operators call methods of records and enums by their names: `a + b` calls `plus`, `a < b` calls `compare` and `a == b` calls `equals`, if the type has such methods (§4.8).
- There is no class inheritance. Records and enums share code through protocols with default methods, and actors through mixins and delegation to other actors (§4.5).

### 4.4 Protocols

```ebnf
ProtocolDecl   ::= 'protocol' UpperId TypeParams? TagBase? Conformance?
                   '{' ( ProtocolMember | ';' )* '}'
                 | 'protocol' UpperId TypeParams? '=' NamedType Projection
Projection     ::= '{' LowerId ( ',' LowerId )* ','? '}'
TagBase        ::= 'at' '-'? IntegerLiteral
ProtocolMember ::= FnSignature FnBody? | HandlerSignature Block? | EventDecl
HandlerSignature ::= 'on' LowerId '(' ParamList? ')' ReturnType?
EventDecl      ::= 'event' LowerId '(' ParamList? ')'
```

- A protocol lists handler signatures and events for actors, and method signatures for records and enums. A member with a body is a default implementation.
- A declaration states conformance after a colon: `actor StorageCell(var value: Any): Cell`. A protocol extends other protocols the same way, and an actor may also name another actor there (§4.5).
- A protocol is also the type of the capabilities of actors that accept its messages. A type that declares a protocol implements every handler and method of it that has no default implementation, itself or through its mixins; events are not implemented but emitted (§4.7).
- A projection, `protocol CellReader = Cell { read }`, is a protocol made of some members of another protocol, with their signatures and their tags. It owns no tag block. `Cell` is a subtype of `CellReader`, and so is every type that conforms to `Cell` (§4.10). A projection of an actor, `protocol BlinkerControls = RunningBlinker { pause, resume }`, takes its members from the protocols in the type of the actor, the protocol of its own handlers included (§4.10); a name that stands for members with different tags in two of these protocols is rejected. `RunningBlinker` is a subtype of `BlinkerControls`, and so is every actor that conforms to it, such as `PausedBlinker` (§4.5, §8.7). A projection is the type of a facet, a capability that accepts only some of the messages of an object, made with a small forwarding actor ([proto.md]): `ReadFacet: CellReader` answers the tag 0 of `read`, as the facet of [proto.md] does (§8.2).
- Selectors are fixnum tags, as in [proto.md]. Every protocol owns a block of consecutive tags, one for each handler signature and event in declaration order: the tag of a member is the base of the block plus its position, counting from 0. The linker chooses the bases so that the blocks of a program never overlap, so an actor can combine protocols and mixins freely. A protocol that extends another gets a block of its own for its own members.
- `at` fixes the base, so that a protocol can mirror one written in assembly. The storage cell of [proto.md] uses the tags `-1` for CAS, `0` for read and `1` for write, and `protocol Cell at -1` declares `cas`, `read` and `write` in that order to get the same tags (§8.2).
- `P.name`, where `P` is a protocol and `name` one of its handlers or events, is the tag of that member. The pin pattern `$Cell.read` matches it.
- `event tick(count: Fixnum)` declares an interrupt-style event: a message that the actor behind the capability, typically a device driver, sends on its own initiative to every actor that subscribed to it. Its layout is `label,data`: `label` is a fixnum that the subscriber chose when it subscribed, and `data` is built from the arguments like the request of a selector message (§4.5). The tag of the event, such as `Ticker.tick`, names it in the listen request with which an event handler subscribes (§4.5). Every source also has two implicit events: `refused(reason: Any)` tells a subscriber that the source refused its listen request, and `ended(reason: Any)` that the source ended the subscription. A protocol cannot declare events of these names.

### 4.5 Actors, mixins and handlers

```ebnf
ActorDecl      ::= 'actor' UpperId TypeParams? StateParams? Conformance? MixinUse?
                   ActorBody
StateParams    ::= '(' ( StateParam ( ',' StateParam )* ','? )? ')'
StateParam     ::= ( 'var' | 'let' )? Param
MixinDecl      ::= 'mixin' UpperId TypeParams? Conformance? ActorBody
MixinUse       ::= 'with' NamedType ( ',' NamedType )*
ActorBody      ::= '{' ( ActorMember | ';' )* '}'
ActorMember    ::= FieldDecl | FnDecl | Handler
FieldDecl      ::= ( 'var' | 'let' ) LowerId TypeAnnotation? '=' Expression
Handler        ::= HandlerSignature Guard? Block
                 | EventHandler
                 | 'on' Pattern Guard? Block
EventHandler   ::= 'on' LowerId '.' LowerId '(' ParamList? ')' Guard? Block
Guard          ::= 'if' Expression
BehaviorExpr   ::= 'actor' ActorBody
```

- An actor declaration defines a behavior and the shape of the state it works on, `state <- msg` in uFork notation. State parameters and field declarations make up the private state. `var` fields can be assigned in handlers; `let` fields and unmarked parameters cannot.
- `create Counter(0)` creates an actor (`actor create`). `become Counter(5)` gives the current actor a new behavior and state (`actor become`). The operand `Counter(5)` is a behavior value, code plus state that is not yet an actor, like the behavior expression in Humus `CREATE counter WITH counter_beh(0)`. A behavior value has the type `Behavior<P>`, where `P` is the type of the actors that run it: `Counter(5)` is a `Behavior<Counter>`, `create` turns a `Behavior<P>` into a `P`, and `Behavior` alone means `Behavior<Actor>`.
- A `become` keeps the static type of the actor true: the new behavior is a subtype of every protocol in the type of the current one, the protocol of its own selector handlers included (§4.10, §6), so every capability of the actor still answers the messages of its type. The tags of the protocol of an actor's own handlers belong to that actor (§4.4), so a behavior with selector handlers of its own can become a behavior of the same actor, as in `become Counter(5)` inside `Counter`, or of an actor that conforms to it. Behaviors that replace each other, such as the modes of a driver, therefore conform to the protocols that they share or to one another's actor (§8.7). A behavior without protocols, such as one with only pattern handlers, may become any behavior (§8.1).
- An actor may also conform to another actor. `actor PausedBlinker(timer: Ticker, led: Led): RunningBlinker` conforms to every protocol in the type of `RunningBlinker` (§4.10), the protocol of `RunningBlinker`'s own selector handlers included, so `PausedBlinker` answers the tags of those handlers and is a subtype of `RunningBlinker`. It implements the handlers itself or through its mixins and inherits none, because a handler works on the state of its own actor; the two actors share neither code nor state. When `PausedBlinker` has no selector handlers of its own, each of the two can become the other, as the modes of a driver do (§8.7). The price is coupling: a handler added to `RunningBlinker` must also be added to `PausedBlinker`. Conformances between actors form no cycle.
- Each message is handled in one transaction. The effects of a handler, which are its sends, creations, `become` and field assignments, take effect when it completes and are dropped when it aborts.
- The handlers of an actor are tried in order. The first one whose head matches the message and whose guard is truthy runs. If none does, the transaction aborts and the message is discarded, like the dispatch table of the storage cell in [proto.md].
- A selector handler `on name(params)` receives object-protocol messages `selector,customer,request` ([proto.md]). The selector is the fixnum tag of `name` in the protocol that declares it (§4.4). As in Swift, a handler implements every member of the actor's protocols that has its name and signature, its parameter and reply types, so it answers all of their tags; handlers that share a name but differ in signature are overloads, each implementing the members that match it, and a handler cannot name the protocol of a member, as `on Cell.read()` would. The selector handlers of an actor or mixin that none of its protocols declares, by name and signature, form a protocol of their own, named after the actor or mixin. The customer is present only when the handler declares a reply type with `-> T`. The request is `nil` when there are no parameters, the argument itself when there is one, and the tuple of the arguments when there are more. The value of the handler, the value of its block or of a `return`, is sent to the customer.
- A pattern handler `on pattern` matches the whole message, whatever its shape. It handles replies sent to customers, device messages and protocols defined by assembly code: `on (cust, n)` is the assembly behavior `_ <- cust,n`. The message is an `Any` (§4.10), so the pattern narrows the parts that the handler uses as typed values: `on (cust is Actor, n is Fixnum)`.
- An event handler `on timer.tick(count: Fixnum) { … }` handles the event `tick` (§4.4) of the capability `timer`, which is an immutable state parameter or `let` field whose protocol declares the event. The handler runs whenever the source emits the event, like an interrupt service routine.
- Subscriptions follow the behavior. When an actor is created with event handlers, or becomes a behavior that has them, it subscribes to each of their sources with a listen request: a requestor request ([requestor.md]) whose input is `tag,label,self`, like the `listen` request of [tcp_dev.md]. `tag` names the event, and `label` is a private tag of the subscribing behavior, one for each event handler, so that the actor can tell `on a.tick(…)` from `on b.tick(…)` when `a` and `b` have the same protocol. The source sends each event to the actor as `label,data` and replies to the request with `#t,stop`. A `become` to a behavior without the handler sends a message to `stop`, which ends the subscription, also when the reply arrives only after the `become`; an event that is already on its way then reaches the new behavior like any other message.
- A source refuses a listen request by replying `#f,error`, as a source that has ended does (§4.7). The actor then receives the implicit event `refused` of that source, with the error as the reason: `on timer.refused(reason: Any) { … }` handles it, for example by showing the fault in another way (§8.7). Without such a handler, the actor aborts the transaction with the error as the reason, which reports it to the debugger ([vm.md]).
- A source may end the subscriptions to it. A source written in Furca keeps them across a `become` (§6) and ends them all, for good, with `emit ended(reason)` (§4.7); sources in other languages, such as devices that serve listen requests themselves, end them in their own way. The subscriber then receives the implicit event `ended` of that source, which `on timer.ended(reason: Any) { … }` handles. Without such a handler nothing happens: the events just stop.
- A source is an actor that serves listen requests. Devices that do not, such as the timer and the I/O device, which deliver one message per request ([timer_dev.md], [io_dev.md]), become sources through driver actors of the standard library: a ticker, for example, sets the timer again after every tick and sends the event to its subscribers with `emit` (§4.7, §8.7). Devices, for example on the FPGA, may serve listen requests themselves later.
- A mixin is a reusable part of an actor: fields, functions and handlers, but no state parameters. `actor Server(db: Actor): Api with Counting, Logging { … }` adds the members of the mixins to the actor. The handlers of the actor itself are tried first, then those of the mixins in the order of the `with` clause. A name that two mixins define must also be defined by the actor, whose definition replaces both. A mixin may state conformance to protocols; its handlers then take the tags of those protocols.
- `actor { … }` in an expression is an anonymous behavior. The variables it uses from the enclosing scope are copied into its state, the way a closure captures its environment. Continuation actors are the typical use (§8.1).
- Only messages reach an actor. There is no syntax to read or write the fields of another actor ([ocaps.md]).

### 4.6 Entry points

```ebnf
BootDecl       ::= 'boot' '(' Pattern ')' Block
TestDecl       ::= 'test' ( LowerId | StringLiteral ) ( '(' Pattern ')' )? Block
```

- `boot(caps) { … }` is the behavior of the bootstrap actor. Its message is the dictionary of device capabilities ([boot.md]), whose keys are the fixnums that `dev.asm` exports, such as `debug_key` and `clock_key`. The compiler gives the message the type `Dict<Fixnum, Actor>`, so `caps` needs no annotation, and a lookup such as `caps[clock_key]` gives an `Actor?` (§4.10). A module with a `boot` declaration is a program. Devices cannot be reached in any other way, because authority comes only from capabilities.
- `test name { … }` declares a test ([testing.md]). The exported `test` behavior of the module runs all its tests. It sends `true` to the judge when all of them pass, and `false` as soon as an `assert` fails. The optional pattern receives the boot capabilities.

### 4.7 Statements

```ebnf
Block          ::= '{' ';'* ( Statement ( ';'+ Statement )* ';'* )? '}'
Statement      ::= LetStmt | VarStmt | AssignStmt | ExprStmt | ReturnStmt
                 | 'break' | 'continue' | SendStmt | EmitStmt | BecomeStmt | AbortStmt
                 | AssertStmt | WhileStmt | ForStmt | FnDecl
LetStmt        ::= 'let' Pattern TypeAnnotation? '=' Initializer
VarStmt        ::= 'var' LowerId TypeAnnotation? '=' Initializer
Initializer    ::= Expression | Await
Await          ::= 'await' Expression ( 'else' ( LowerId | '_' ) Block )?
AssignStmt     ::= LowerId AssignOp Expression
AssignOp       ::= '=' | '+=' | '-=' | '*=' | '/=' | '%=' | '&=' | '|=' | '^='
                 | '<<=' | '>>=' | '>>>='
ExprStmt       ::= Expression | Await
ReturnStmt     ::= 'return' Expression?
SendStmt       ::= 'send' Expression ( 'to' Expression )? ( 'via' Expression )?
EmitStmt       ::= 'emit' LowerId CallSuffix
BecomeStmt     ::= 'become' Expression
AbortStmt      ::= 'abort' Expression?
AssertStmt     ::= 'assert' Expression
WhileStmt      ::= 'while' Condition Block
ForStmt        ::= 'for' Pattern 'in' Expression Block
Condition      ::= Expression | 'let' Pattern '=' Expression
```

- A block evaluates to the value of its last statement if that is an expression statement, and to `undef` otherwise.
- `send m to a` sends the message `m` to the actor `a` (`actor send`). `via s` sends it under the sponsor `s` instead of the current one (`actor post`). `send a.name(args)` sends a selector message without a customer.
- `emit tick(n)` sends the event `tick`, which one of the protocols of the current actor declares, to every actor that subscribed to it: each gets `label,data` with the label of its subscription (§4.4). The arguments are checked against the parameters of the event, and like a `send`, an `emit` takes effect when the handler commits. For an actor whose protocols declare events, the compiler keeps the subscribers in a hidden field and answers listen requests: it replies `#t,stop` with a new capability `stop` that ends the subscription, or `#f,error` for an event that the actor does not have. A `become` keeps all subscribers, because the new behavior declares every event of the current one (§4.5).
- `emit ended(reason)` ends every subscription to the events of the current actor: each subscriber receives the implicit event `ended` with the reason (§4.5), and the actor forgets the subscriptions when the handler commits. The end is final: the actor refuses every later listen request with the same reason, so that a late subscriber receives `refused` (§4.5), and a later `emit`, of `ended` too, changes nothing. A source that recovers is a new actor; a subscriber turns to it by becoming a behavior whose state names it, as in `become Blinker(ticker, led)`.
- `await` may only begin a `let`, `var` or expression statement in a handler, `boot` or `test`. The compiler generates a continuation actor `k`. The current transaction commits at the `await`, and the rest of the handler runs in `k` when the reply arrives. The Fibonacci example in [asm.md] does the same transformation by hand with its `k` and `k2` behaviors.
- The static type of the callee decides the request. A requestor ([requestor.md]) receives `to_cancel,k,input` and replies `#t,output` or `#f,error`. Any other callee is awaited like a service, and that `await` cannot fail: `await svc(args)` sends `k,args`, or just `k` when there are no arguments, as the clock device expects, and `await obj.name(args)` sends `tag,k,request`.
- The reply has the type that the callee declares: `O` for a `Requestor<I, O>`, `R` for a `Service<A, R>` and `T` for a selector handler with `-> T`. It is checked when it arrives (§4.10). A callee known only as an `Actor` gives a reply of type `Any`, which a pattern narrows: `let n is Fixnum = await fib(20)`.
- `let page = await fetch(url) else err { … }` binds the error of a failed request to `err` and runs the block, which must leave the handler with `return` or `abort`. `else _` ignores the error. Without `else`, a failure propagates: a handler that serves a requestor request fails it with the same error, and any other handler aborts with the error as the reason.
- An actor serves requestor requests by conforming to the predefined protocol `Requestor<I, O>` and implementing `on request(input: I) -> O`. The value of the handler is sent to the callback as `#t,output`. A failure, from `abort e` or from an `await` without `else`, replies `#f,e` instead of aborting the transaction. Like an abort, it discards the effects of the handler since its last `await`: the compiler holds the sends of a requestor handler back until the handler completes, so a failure commits only the reply.
- Cancellation needs no syntax. When a requestor handler reaches its first `await`, it sends its caller a cancel actor through `to_cancel`. A message to the cancel actor drops the rest of the handler, which then sends no reply, and passes the reason on to the requestor that the handler is waiting for. Callers cancel through the requestor combinators of the standard library, such as a timeout or a race.
- An actor serves service requests `k,args` by conforming to the predefined protocol `Service<A, R>` and implementing `on call(args: A) -> R`; the value of the handler is sent to `k`. `Service<Undef, R>` is a service without arguments, which receives just `k`, as the clock device does. An actor conforms to at most one of `Requestor`, `Service` and protocols that declare events, because requestor, service and listen requests cannot be told apart.
- `return` ends a function or a handler. In a handler it commits the transaction.
- `abort e` ends the transaction and discards its effects (`end abort`), except in a requestor handler, where it fails the request. `e` is the reason reported to the debugger; it defaults to `undef`.
- `assert e` aborts the transaction when `e` is falsy.
- A `let` whose pattern does not match aborts the transaction.
- A loop runs inside one transaction. Every instruction uses cycles of the sponsor of the current event, so a runaway loop stops when that quota runs out ([sponsor.md]).

### 4.8 Expressions

```ebnf
Expression     ::= OrExpr | LambdaExpr
OrExpr         ::= AndExpr ( '||' AndExpr )*
AndExpr        ::= CompareExpr ( '&&' CompareExpr )*
CompareExpr    ::= PipeExpr ( CompareOp PipeExpr | 'is' Type )?
CompareOp      ::= '==' | '!=' | '<' | '<=' | '>' | '>='
PipeExpr       ::= BitOrExpr ( '|>' BitOrExpr )*
BitOrExpr      ::= BitXorExpr ( '|' BitXorExpr )*
BitXorExpr     ::= BitAndExpr ( '^' BitAndExpr )*
BitAndExpr     ::= ShiftExpr ( '&' ShiftExpr )*
ShiftExpr      ::= AddExpr ( ( '<<' | '>>' | '>>>' ) AddExpr )*
AddExpr        ::= MulExpr ( ( '+' | '-' ) MulExpr )*
MulExpr        ::= UnaryExpr ( ( '*' | '/' | '%' ) UnaryExpr )*
UnaryExpr      ::= ( '-' | '!' | '~' | 'create' ) UnaryExpr
                 | PostfixExpr
PostfixExpr    ::= PrimaryExpr ( CallSuffix | MemberSuffix | IndexSuffix )*
CallSuffix     ::= '(' ( Argument ( ',' Argument )* ','? )? ')'
Argument       ::= ( LowerId ':' )? Expression
MemberSuffix   ::= '.' Identifier
IndexSuffix    ::= '[' Expression ']'
PrimaryExpr    ::= LiteralExpr | Identifier | 'self' | ParenExpr | CollectionExpr
                 | Block | IfExpr | MatchExpr | BehaviorExpr
LiteralExpr    ::= IntegerLiteral | FixedLiteral | CharLiteral | StringLiteral | SymbolLiteral
                 | 'true' | 'false' | 'nil' | 'undef'
ParenExpr      ::= '(' Expression ( ( ',' Expression )+ ','? )? ')'
CollectionExpr ::= '[' ( ':' | CollectionBody )? ']'
CollectionBody ::= Expression ':' Expression ( ',' Expression ':' Expression )* ','?
                 | Expression ( ',' Expression )* ( ',' '...' Expression )? ','?
IfExpr         ::= 'if' Condition Block ( 'else' ( IfExpr | Block ) )?
MatchExpr      ::= 'match' Expression '{' ( MatchArm ( ArmSep+ MatchArm )* ArmSep* )? '}'
MatchArm       ::= Pattern Guard? '=>' Expression
ArmSep         ::= ',' | ';'
LambdaExpr     ::= 'fn' '(' ParamList? ')' ReturnType? ( '=>' Expression | Block )
```

Operator precedence, from the tightest binding to the loosest:

| Level | Operators | Associativity | uFork |
|---|---|---|---|
| 1 | call `f(…)`, member `.m`, index `[k]` | left | return address and `jump`, field access, `dict get`/`nth` |
| 2 | prefix `-`, `!`, `~`, `create` | right | `alu sub`, `if`, `alu not`, `actor create` |
| 3 | `*` `/` `%` | left | `alu mul`, `alu div` |
| 4 | `+` `-` | left | `alu add`, `alu sub` |
| 5 | `<<` `>>` `>>>` | left | `alu lsl`, `alu asr`, `alu lsr` |
| 6 | `&` | left | `alu and` |
| 7 | `^` | left | `alu xor` |
| 8 | `\|` | left | `alu or` |
| 9 | `\|>` | left | as a call |
| 10 | `==` `!=` `<` `<=` `>` `>=` `is` | none | `cmp`, `typeq` |
| 11 | `&&` | left | `if` |
| 12 | `\|\|` | left | `if` |
| 13 | lambda `fn (…) => e` | right | closure (§7) |

Bitwise operators bind tighter than comparisons, as in Rust and Go, so `flags & mask == 0` means `(flags & mask) == 0`.

- `false`, `undef`, `nil` and `0` are falsy and every other value is truthy, which is the rule of uFork's `if` instruction. `!`, `&&`, `||`, `if`, `while` and guards use it. `&&` and `||` evaluate their right operand only when needed and return the operand that decided the result.
- `==` and `!=` compare raw values (`cmp eq`): numbers and symbols by value, and pairs, dicts, records and actors by identity. Structural comparison is a library function. Records and enums with a method `equals` are the exception, as described below.
- Arithmetic is fixnum arithmetic, unless the left operand is a record or enum value. It wraps around on overflow and yields `undef` for operands that are not fixnums ([errors.md]). `/` and `%` are Euclidean division and remainder (`-17 / 5 == -4`, `-17 % 5 == 3`), because that is what `alu div` computes ([vm.md]).
- When the static type of the left operand is a record or an enum, these operators are calls of its methods:

  | Operator | Call | Type |
  |---|---|---|
  | `a + b` | `a.plus(b)` | what the method returns |
  | `a - b` | `a.minus(b)` | what the method returns |
  | `a * b` | `a.times(b)` | what the method returns |
  | `a / b` | `a.over(b)` | what the method returns |
  | `a % b` | `a.remainder(b)` | what the method returns |
  | `-a` | `a.negated()` | what the method returns |
  | `a < b`, `a <= b`, `a > b`, `a >= b` | `a.compare(b)`, a `Fixnum` that is compared with 0 | `Bool` |
  | `a == b`, `a != b` | `a.equals(b)`, a `Bool` that `!=` negates | `Bool` |

  The rules for method calls apply (§4.10), those for overloaded methods included, so `price * 3` can work when `times` takes a `Fixnum`, while `3 * price` is an error: `3` is a `Fixnum`, and the left operand decides. An operator whose method is missing is an error. An optional left operand is an error too, except for `==` and `!=`. `x += y` means `x = x + y` for these types as well. The other operators call no methods.
- `==` and `!=` call `equals` when both operands have the same record or enum type, with or without `?`, and that type has a method `equals`. `undef` equals only `undef`, and `equals` is not called for it. The compiler goes by the static types: values of type `Any`, of a protocol or of a type parameter are compared by identity, and so are the keys of a dict. A type with `equals`, but none that takes the other operand and returns a `Bool`, cannot be compared with `==`. Inside `equals`, `self == other` calls `equals` again and does not end; it compares the fields instead. `equals` and `compare` should agree, but the compiler does not check that.
- `>>` shifts arithmetically and `>>>` logically, as in Java and JavaScript. The uFork instruction table writes them the other way round; Furca follows the more common convention.
- `x |> f(a)` means `f(x, a)`, and `x |> f` means `f(x)`. The right operand of `|>` is a function, a member that names one, or a call; any other `BitOrExpr` there is an error.
- `x is T` tests the type of `x` (`typeq`); for a list, tuple or dict type it also tests the elements (§4.10).
- `x[k]` looks up `k` in a dict (`dict get`) and gives `undef` when there is no such entry. On a list, it gets element `k`, counting from 0, and aborts the transaction when the list is shorter, as Swift traps on an index out of range.
- `match x { p => e, … }` gives the value of the first arm whose pattern matches `x` and whose guard is truthy. The arms cover every value of the type of `x` (§4.10).
- `(a, b, c)` is the pair chain `a,(b,c)`, and `(a)` is just `a`. There is no empty and no one-element tuple.
- `[a, b]` is `a,b,nil`, `[a, ...rest]` is `a,rest`, and `[]` is `nil`. As in patterns, `...` follows at least one element: `[...rest]` is an error, because it is `rest` itself. `[k: v]` is a dict and `[:]` is the empty dict.
- `target.name(args)` calls a method when `target` is a record or enum value. When `target` is an actor, it is a selector message, which may only follow `send` or `await`. When `target` is a protocol, `target.name` is the tag of one of its members (§4.4).

### 4.9 Patterns

```ebnf
Pattern        ::= AsPattern ( '|' AsPattern )*
AsPattern      ::= TypedPattern ( 'as' LowerId )?
TypedPattern   ::= PrimaryPattern ( 'is' Type )?
PrimaryPattern ::= '_'
                 | LowerId
                 | LiteralPattern
                 | '$' ( Identifier ( '.' Identifier )* | '(' Expression ')' )
                 | ConstructorRef ( '(' ( PatternArg ( ',' PatternArg )* ','? )? ')' )?
                 | '(' Pattern ( ( ',' Pattern )+ ','? )? ')'
                 | '[' ( Pattern ( ',' Pattern )* ( ',' '...' Pattern )? ','? )? ']'
LiteralPattern ::= '-'? ( IntegerLiteral | FixedLiteral ) | CharLiteral | StringLiteral | SymbolLiteral
                 | 'true' | 'false' | 'nil' | 'undef'
ConstructorRef ::= ( LowerId '.' )* UpperId ( '.' UpperId )*
PatternArg     ::= ( LowerId ':' )? Pattern
```

| Pattern | Matches |
|---|---|
| `_` | any value |
| `n` | any value, and binds it to `n` |
| `42`, `-1`, `'a'`, `#ok`, `nil` | an equal value; a string pattern compares the code points |
| `12.99`, `-0.5` | the `Fixed` of `std.fixed` with that value (§3.5) |
| `$x`, `$cfg.limit`, `$Cell.read`, `$(n + 1)` | the value of an existing name or expression (Humus `$x`) |
| `Empty`, `std.E_OK` | that constant or enum case |
| `Circle(r)`, `Rect(width: w)` | a record or enum case, by position or by field name |
| `(a, b, c)` | the pair chain `a,(b,c)`; the last pattern matches the tail |
| `[a, b]` | a list of exactly two elements |
| `[a, ...rest]` | a list of at least one element |
| `n is Fixnum` | a value of that type, bound to `n` |
| `(cust, _) as msg` | the inner pattern, and binds the whole value to `msg` |
| `0 \| 1` | either alternative; all alternatives bind the same names |

### 4.10 Types

```ebnf
Type           ::= FunctionType | OptionalType
FunctionType   ::= 'fn' '(' ( Type ( ',' Type )* )? ')' '->' Type
OptionalType   ::= PrimaryType '?'?
PrimaryType    ::= NamedType
                 | '(' Type ( ',' Type )* ')'
                 | '[' Type ( ':' Type )? ']'
NamedType      ::= ( LowerId '.' )* UpperId TypeArgs?
TypeArgs       ::= '<' Type ( ',' Type )* '>'
```

- The compiler checks types statically, as Swift does. The parameters of functions, handlers and actors and the fields of records and enum cases carry types. The compiler infers the types of fields declared with `var` or `let`, of local variables, of lambda parameters and of return values; a recursive function and a protocol member without a body declare their return type (§6).
- Inference is local and bidirectional. Each function, handler and behavior is checked on its own: the types of its signature flow into its body, and an expected type flows into lambdas, empty collections and `undef`, as in `let xs: [Fixnum] = []`. Calls do not write type arguments. The compiler checks the arguments of a call from left to right and infers the type arguments from them, so that a lambda takes its parameter types from the arguments before it: in `items |> map(fn (s) => s.area())`, `s` gets the element type of `items` (§8.4). A lambda whose parameter types follow from no expected type declares them.
- Predefined names: `Any`, `Bool`, `Fixnum`, `Char` (a `Fixnum`), `String` (a `List<Fixnum>`), `Symbol`, `Pair<H, T>`, `List<T>`, `Dict<K, V>`, `Actor`, `Behavior<P>` (§4.5), `Requestor<I, O>` and `Service<A, R>` (§4.7), `Sponsor`, `Type` and `Undef`.
- `T?` is `T` or `undef`, `(A, B)` is a tuple, `[T]` a list, `[K: V]` a dict and `fn(A) -> B` a function. A protocol used as a type means a capability for an actor that conforms to it. `Actor` is a capability for any actor: it accepts any message, and a reply awaited from it is an `Any`. A dict lookup gives `V?`, because the entry may be missing; a list index gives `T` and aborts past the end (§4.8).
- `Any` is the type of a value that the compiler knows nothing about: the message of a pattern handler, a name imported from another language without a type (§4.1), and the reply of a callee known only as an `Actor`. Every value can be used as an `Any`, but using an `Any` where another type is expected is a compile error. A pattern with `is` narrows it, as in `on (cust is Actor, n is Fixnum)`. `==`, `!=` and `is` accept values of every type.
- Subtyping is nominal. A record, enum or actor is a subtype of the protocols that it or one of its mixins declares after the colon, an actor also of the protocols of its mixins' own handlers and of every protocol in the type of an actor that it declares there (§4.5), and a protocol is a subtype of the protocols that it extends and of its projections, as an actor type is of its projections (§4.4). A conformance has to be declared because the tag of a selector comes from the protocol that declares it (§4.4): an actor with a handler `on read()` of its own answers the tag of its own protocol, not `Cell.read`. A message `x.read()` through a type in which several protocols declare `read` with the same signature may use any of their tags, because every actor of that type answers all of them; the compiler takes the tag of the first of these protocols in the order in which the type declares them. Members of the same name with different signatures are told apart by the arguments and the expected reply type, and a message that fits more than one of them is rejected as ambiguous, as in Swift (§4.5). The type of `create Counter(0)` is `Counter`: the protocols of which the actor is a subtype, the protocol of its own handlers included (§4.5). A `become` keeps that type true: the new behavior is a subtype of each of these protocols (§4.5). An actor type is a subtype of another actor type when it is a subtype of every protocol in the other, as `PausedBlinker` is of `RunningBlinker` (§4.5). Every capability type is a subtype of `Actor`, every type a subtype of `Any`, `T` and `Undef` are subtypes of `T?`, and a type parameter is a subtype of its bounds. A value can be used wherever one of its supertypes is expected; the other way needs an `is` pattern.
- Variance follows Swift. Furca's data is immutable, so lists, tuples, `Pair<H, T>`, `T?`, `Behavior<P>` and the values of a dict are covariant: a `[Shape]` is a `[HasArea]` when `Shape` conforms to `HasArea` (§8.4). The keys of a dict are invariant. Function types, `Requestor<I, O>` and `Service<A, R>` are contravariant in their inputs and covariant in their results. All other generic types, including those that a program declares, are invariant; inferring their variance later would only accept more programs. A case without fields of a generic enum holds no value of the type parameters, so it is a value of every instance: `Map.Empty` of `enum Map<V>` fits any `Map<T>`, as `[]` fits any list.
- A `match` covers every value of the type of its operand, or the compiler rejects it: every case of an enum, `true` and `false` for a `Bool`, `undef` and the values of `T` for a `T?`, and `[]` and `[x, ...rest]` for a list. Other types, `Any` among them, need an arm that matches everything, such as `_` or a name. An arm with a guard does not count. The type of a `match`, and of an `if` with `else`, is the closest common supertype of its branches; an `if` without `else` gives a `T?`. Tests narrow a `T?` to a `T`: in the block of `if x != undef { … }`, in the arms after one that matches `undef`, but not after the `match`, and through patterns such as `if let y is T = x { … }`. An assignment to the name gives it the type of the new value; after an `if`, a `match` or a loop, what a test told holds only when none of the branches that go on has assigned the name something else. Narrowing applies to local names and parameters. Handlers are not checked for coverage, because messages come from outside: a message that no handler matches is discarded (§4.5).
- Values that come from outside the compiled code are checked at run time against their types: the parameters of selector and event handlers when a message arrives, and the reply at an `await`. An `is` test checks the same way. The check is deep: lists, tuples and dicts are checked element by element, so its cost grows with the size of the value. A mismatch aborts the transaction, like a pattern that does not match. uFork itself does not stop at a wrong type but computes `#?` ([errors.md]), so an unchecked value would fail far from its cause. A check can only make sure that a capability is an actor and that a function is a function; that they behave as their types say remains a claim. The state of an actor is not checked: whoever creates an actor chooses its state, so a wrong state harms only the creator's own actor.

## 5. Disambiguation

1. The lexer takes the longest token. Inside type arguments and type parameters, the parser splits `>>` and `>>>` (§3.6).
2. Semicolons are inserted by the rule of §3.3.
3. No expression continues with `{`, so in `if x {`, `while x {`, `for p in xs {`, `match x {` and in handler guards the expression ends before the brace. There are no literals in braces: dicts are written `[k: v]` and records `Point(…)`.
4. In a handler head, `name(` starts a selector handler and `source.name(` an event handler, where `name` and `source` are `LowerId`s. Anything else is a pattern, such as `Name(…)` or `module.Name(…)`.
5. `(e)` is grouping and `(e, …)` a tuple. `[e: …]` is a dict and `[e, …]` a list. In both cases the token after the first element decides.
6. In patterns, a `LowerId` binds and an `UpperId` refers (§3.4). `$x` matches the value of an existing name.
7. `create` applies to the whole postfix expression after it: `create Fib()(10)` means `create (Fib()(10))`. Write `(create Fib())(10)` to call the new actor.
8. A lambda extends as far to the right as possible, like a closure in Rust, so `fn (x) => x + 1` returns `x + 1`. A lambda is never the operand of an operator or the target of a call, member access or index; write `(fn (x) => x)(1)`.
9. Comparisons do not chain, so `a < b < c` is an error. Assignment is a statement, so `a = b = c` is an error.
10. `else` followed by `{` or `if` belongs to the nearest `if`; blocks always have braces, so there is no dangling `else`. `else` followed by a name or `_` is the failure branch of an `await` (§4.7), so in `await if c { a } else { b }` the `else` belongs to the `if`.

## 6. Rules outside the grammar

The compiler enforces these rules after parsing.

1. Types, records, enum cases, protocols, mixins and actor behaviors are named with `UpperId`s. Variables, parameters, fields, functions, modules, selectors and events are named with `LowerId`s. Constants may use either. Where §4 writes `UpperId` or `LowerId` for the name of a declaration, a parser may read any identifier and leave the case to this rule, so that a wrongly cased name is reported as such and parsing goes on.
2. The value of a `const` is a compile-time constant: literals, collections and records of constants, and references to constants, functions, constructors and behaviors. The behavior value of an actor with fields is not a constant, because the initial values of the fields are computed when it is created.
3. Effects are allowed only in handler bodies (anonymous behaviors included), in functions declared inside an actor, and in `boot` and `test`. The effects are `send`, `emit`, `become`, `create`, `await`, assignments to fields, and the use of `self` as a capability. Top-level functions and the methods of records and enums are pure. This keeps a functional core apart from the actors, as uFork's Scheme dialect does ([scheme.md]).
4. After an `await`, the handler continues in a continuation actor. There, fields are read-only copies taken at the `await`, `become` and field assignments, also those in a function of the actor that is called, are errors, and `self` still denotes the original actor.
5. `return e` with a value is allowed in functions and in handlers that declare a reply type. Other handlers use `return` without a value.
6. `send x` without `to` requires `x` to be a selector message `target.name(args)`. `await x` requires `x` to be a call `callee(args)` of a requestor or service, or a selector message `target.name(args)` whose handler declares a reply type. The operand of `create` and `become` must be a behavior value.
7. Only local `var`s and the `var` fields of the current actor can be assigned, and the target of an assignment is a name: `a.b = 1` is an error. `var` and `let` mark only the state parameters of actors (§4.5), not the parameters of functions, records, lambdas or handlers. A closure copies the variables it captures when it is created, so it cannot assign the fields of the actor, nor call a function of the actor that does; such a function is only called, not used as a value. A function declared in an actor that assigns fields changes them for its caller. Guards and the initial values of fields do not assign fields, and an initial value uses only the state parameters and the fields before it.
8. The alternatives of an or-pattern bind the same names. A pattern that does not match in `let`, `for`, `boot` or `test` aborts the transaction.
9. A name is declared once per scope, except that functions of one name in one scope form an overload set (rule 27). Several handlers may use the same selector; they are tried in order (§4.5).
10. Literals must fit the target, numbers with a point times 10000 (§3.5).
11. The `else` block of an `await` does not complete normally: it ends with `return` or `abort`.
12. The source of an event handler is an immutable state parameter or `let` field, and its protocol declares the event, unless the event is one of the implicit events `refused` and `ended` (§4.4). No protocol declares an event of either name.
13. The tag blocks of a program's protocols do not overlap. The linker places the blocks of protocols without `at` and rejects a program whose fixed blocks overlap.
14. A name that two mixins of an actor define is also defined by the actor itself.
15. The parameters of functions, selector and event handlers, events and actors, and the fields of records and enum cases, carry a type; lambda parameters may leave it out when an expected type gives it (§4.10). A function that calls itself, directly or through others, and a protocol member without a body declare their return type.
16. A value of type `Any` is used only where `Any` is expected. Elsewhere it is first narrowed with an `is` pattern (§4.10).
17. The bounds of a type parameter are protocols.
18. An actor conforms to at most one of `Requestor<I, O>`, `Service<A, R>` and protocols that declare events (§4.7).
19. The type in an import item matches the declaration of the name when the module is written in Furca. For a constant of a module in another language, the linker checks it against the value (§4.1).
20. The arms of a `match` cover every value of the type of its operand (§4.10).
21. A type conforms to a protocol only through a declaration: a conformance that it or one of its mixins declares, the own handlers of one of its mixins, or an actor that it declares after the colon (§4.5, §4.10).
22. A type that declares a protocol implements every handler and method of it that has no default implementation, itself or through its mixins (§4.4).
23. The members that a projection lists are members of the protocol that it projects or, when it projects an actor, of the protocols in the type of the actor; a listed name that stands for members with different tags is an error (§4.4).
24. `emit e(args)` appears in an actor that conforms to exactly one protocol that declares the event `e`, or, for the implicit event `ended`, to a protocol that declares events; its arguments match the parameters of the event (§4.7).
25. In `become b`, `b` has a type `Behavior<P>` whose `P` is a subtype of every protocol in the type of the current behavior, the protocol of its own selector handlers included (§4.5, §4.10).
26. Only an actor names an actor after the colon. It then implements every handler in the type of that actor that has no default implementation, itself or through its mixins; the handlers of an actor's own protocol have none. Conformances between actors form no cycle (§4.5).
27. As in Swift, a handler or method implements every member of the protocols of its type that has its name and signature, and handlers or methods that share a name but differ in signature implement the members whose signatures they match. When two protocols give default implementations of members with the same name and signature, the type implements the member itself, as it defines a name that two of its mixins define (rule 14). A message or call whose name fits members with different signatures is an error unless its arguments or its expected type pick one (§4.5, §4.10).

## 7. Mapping to the uFork IR

The compiler lowers each construct as follows. Entries marked "proposed" are details that the decisions of §9 leave open.

uFork's `ir.md` does not give the stack effect of every instruction. The compiler assumes these, which uFork's `vm.md` describes and object format §10.2 shows for `actor send`: `quad n` takes Z, Y, X and T with T on top, and `quad -n` is its inverse; `actor send` takes the message and then the target on top; `actor post` takes the message, the target and the sponsor; `actor create` and `actor become` take the state and then the code on top; `dict set` takes the dict, the key and the value; `part n` leaves the tail and then the heads with the first on top; `msg n` and `state n` index the message and the state as `nth` indexes a list. `alu div` takes the dividend and then the divisor and leaves the remainder and then the quotient on top, so `/` keeps the quotient and `%` the remainder of one `alu div`. The test of a list type, as in `x is [Fixnum]`, looks at the first pair only.

| Furca | uFork |
|---|---|
| source file | one IR module: `{"kind": "module", "import": …, "define": …, "export": …}` |
| `import std from "src"` | `"import": {"std": "src"}`; `std.commit` becomes `{"kind": "ref", "module": "std", "name": "commit"}` |
| `export` | the name is added to `"export"` |
| `const` | an entry of `"define"` |
| `undef`, `nil`, `true`, `false` | `#?`, `#nil`, `#t`, `#f` |
| integer and character literals | fixnums |
| number with a point | a constant quad of the type `Fixed` of `std.fixed`, which the module then imports |
| string literal | pair-list of code points ending in `#nil` |
| symbol `#name` | a quad `[symbol_t, name]` whose name is a pair-list of code points, as in uFork Scheme; the linker makes one quad per name for the whole program, so that `==` compares symbols from different modules |
| selector of a handler or event | a fixnum tag: the base of the protocol's tag block plus the member's position; the linker chooses the bases unless `at` fixes one. A handler that implements members of several protocols matches each of their tags |
| projection | no tags of its own: its members keep the tags of the protocol that it projects |
| `(a, b, c)`, `[a, b]`, `[k: v]` | the pairs `a,b,c`, the list `a,b,#nil`, a chain of `#dict_t` quads |
| `x[k]` | `dict get` on a dict. On a list, the tail after `k` elements, taken with `nth -k` for a constant `k` and by a walk otherwise: its head is the element, and when it is not a pair, `end abort`. `nth k` alone cannot tell the end of the list from an element that is `undef` |
| record, enum case | a custom type `{"kind": "type", "arity": n}` and quads of that type; beyond three fields, the third field holds a pair-list of the rest, from which `nth` reads a field |
| `fn`, lambda | code plus captured variables. A call pushes the return address and enters the code, with `jump` when the function is a value; the function returns with `jump` to that address |
| operators | `alu`, `cmp`, `typeq` and `if` (table in §4.8); for records and enums with the method of an operator, the call of that method |
| `actor` declaration | a behavior, which is an instruction graph that dispatches on the message; the state holds the fields as a pair-list |
| `mixin` | no code of its own: its fields, functions and handlers are compiled into every actor that uses it |
| event handler | a listen request `#?,callback,tag,label,self` to each source when the actor is created or becomes a behavior with the handler, where `label` is a private tag of the behavior that its dispatch matches like a selector; the actor keeps the callback actor in a hidden field. The callback actor keeps the `stop` of a `#t,stop` reply, and a `become` that drops the handler asks it to send to `stop`, at once or when the reply arrives. It passes a `#f,error` reply on to the actor as the event `refused`, and a later `#f,reason` from the source as the event `ended`, each under a private tag of its own |
| `create B(args)` | `actor create` |
| `become B(args)`, assignments to `var` fields | `actor become`, once per transaction |
| `send m to a`, `send m to a via s` | `actor send`, `actor post` |
| `emit e(args)` | `actor send` of `label,data` to each subscription to `e`, from a hidden field that holds `tag,label,target,callback` for every subscription. A listen request adds a subscription and gets `#t,stop`, where `stop` is a new actor that removes it again, or `#f,error` for a tag that is not one of the actor's events. A `become` copies the field into the state of the new behavior, which declares every event of the current one |
| `emit ended(r)` | `actor send` of `#f,r` to the callback of every subscription, which the subscriber receives as the event `ended`; the hidden field then holds the reason in place of the subscriptions, and every later listen request gets `#f,r` |
| `self` in an actor | `actor self` |
| end of a handler, `return` | `end commit` |
| `abort e`, failed `assert` | `end abort` |
| `await` | `actor create` of a continuation actor whose behavior is the rest of the handler; a requestor receives `to_cancel,k,input`, and a requestor handler sends its own caller a cancel actor at its first `await` |
| `Requestor<I, O>`, `Service<A, R>` | handlers for the untagged requests `to_cancel,callback,input` and `k,args` |
| `send` in a requestor handler | the target and the message are kept in a list and sent when the handler completes, so that a failure can drop them |
| typed parameters, `await` replies, `is` | checks with `typeq` and `eq` that walk lists, tuples and dicts; a mismatch ends in `end abort` |
| type in an import item | checked by the linker for a constant, not checked for code |
| `boot`, `test` | the exports `boot` and `test` |

**Optimization.** The table describes the code without optimization, which a compiler writes by default. With `--optimize` (`-O`), the compiler in Furca (`compile/`) rewrites the instruction graph after lowering. It removes jumps and branches whose target is known, computes operators on constants, shortens stack operations that cancel out, merges equal instructions with equal successors, and leaves out what nothing reaches. An optimizer must keep:

- the messages that an actor sends and their order, the actors it creates, and the way each transaction ends, `end commit` or `end abort` with the same reason;
- failures: an operation that can fail on its operands is not computed at compile time, so a division by zero still aborts when it runs. A result is computed only when it is exact and fits the fixnums of the target (§3.5);
- the exports, the interface and the symbols of the module, and the layout of messages, states and data, so that optimized and unoptimized modules link together;
- in a debug build, the source range of every instruction that remains. Only instructions with equal ranges merge there.

The number of instructions that run is not kept, nor what depends on it, such as the time that a program reads from the clock, or the point at which a sponsor's quota runs out.

## 8. Examples

### 8.1 A service with continuation actors

```furca
// Fibonacci service, ported from the example in uFork's asm.md.
// Request: cust,n. Reply to cust: the n-th Fibonacci number.
// The message of a pattern handler is an `Any`; `is` narrows its parts.
export actor Fib {
    on (cust is Actor, n is Fixnum) {
        if n < 2 {
            send n to cust
            return
        }
        let k = create FibJoin(cust)
        send (k, n - 1) to create Fib()
        send (k, n - 2) to create Fib()
    }
}

// Continuation: keeps the first partial result...
actor FibJoin(cust: Actor) {
    on m is Fixnum {
        become FibSum(cust, m)
    }
}

// ...and replies with the sum when the second one arrives.
actor FibSum(cust: Actor, m: Fixnum) {
    on n is Fixnum {
        send m + n to cust
    }
}
```

### 8.2 An object with a protocol, and a facet

```furca
// The storage cell of uFork's proto.md as an object with a protocol. The
// tag block starts at -1, so the selectors are the tags of proto.md:
// cas -1, read 0, write 1.
protocol Cell at -1 {
    on cas(old: Any, new: Any) -> Any
    on read() -> Any
    on write(value: Any) -> Cell
}

export actor StorageCell(var value: Any): Cell {
    on read() -> Any {
        value
    }

    // Replies with the cell itself once the new value is stored.
    on write(new_value: Any) -> Cell {
        value = new_value
        self
    }

    // Compare-and-swap; replies with the previous value.
    on cas(old: Any, new: Any) -> Any {
        let previous = value
        if old == value {
            value = new
        }
        previous
    }
}

// The read authority of a cell. A projection keeps the tag of `read`.
protocol CellReader = Cell { read }

// A facet that forwards read requests only, so a client can get read
// authority without write authority. It answers tag 0, like a cell.
export actor ReadFacet(cell: Cell): CellReader {
    on read() -> Any {
        await cell.read()
    }
}

// The same facet for raw messages: it passes a read request on as it
// is, customer and all, without an `await`. The pattern relies on the
// layout tag,customer,nil of a selector message (§4.5); $Cell.read
// matches the tag of read. Its type is its own protocol, which has no
// selectors, so typed clients use `ReadFacet`.
export actor RawReadFacet(cell: Cell) {
    on ($Cell.read, _) as request {
        send request to cell
    }
}
```

### 8.3 A program

```furca
import { debug_key: Fixnum, clock_key: Fixnum } from "https://ufork.org/lib/dev.asm"
import { Fib } from examples.fib

// The clock device takes just a customer and replies with a fixnum.
type Clock = Service<Undef, Fixnum>

// `caps` is the dictionary of device capabilities, a `Dict<Fixnum, Actor>`.
// A lookup gives an `Actor?`, and `is` aborts the boot if a device is
// missing. That the clock follows `Clock` is a claim the check cannot verify.
boot(caps) {
    let debug is Actor = caps[debug_key]
    let clock is Clock = caps[clock_key]
    let fib = create Fib()

    let started = await clock()
    let result is Fixnum = await fib(20)
    let finished = await clock()

    send (result, finished - started) to debug
}
```

### 8.4 Functional code

```furca
// The protocol of values that have an area.
protocol HasArea {
    fn area() -> Fixnum
}

record Point(x: Fixnum, y: Fixnum) {
    fn plus(other: Point) -> Point = Point(x + other.x, y + other.y)
}

enum Shape: HasArea {
    case Circle(center: Point, radius: Fixnum)
    case Rect(corner: Point, width: Fixnum, height: Fixnum)
    case Empty

    // Fixnums are integers, so pi is rounded to 3.
    fn area() -> Fixnum {
        match self {
            Circle(_, r) => 3 * r * r,
            Rect(_, w, h) => w * h,
            Empty => 0,
        }
    }
}

// Recursive functions declare their return type.
fn map<A, B>(xs: List<A>, f: fn(A) -> B) -> List<B> = match xs {
    [] => [],
    [x, ...rest] => [f(x), ...map(rest, f)],
}

fn sum(xs: List<Fixnum>) -> Fixnum = match xs {
    [] => 0,
    [x, ...rest] => x + sum(rest),
}

// Generic over every type with an area. The lambda's parameter gets its
// type, `T`, from `items`, because arguments are checked left to right.
export fn total_area<T: HasArea>(items: List<T>) -> Fixnum =
    items
        |> map(fn (s) => s.area())
        |> sum()
```

The method `plus` of `Point` also makes `+` work for points (§4.8): `Point(1, 2) + Point(3, 4)` is `Point(1, 2).plus(Point(3, 4))`, the point `(4, 6)`. As `Point` has no method `equals`, `==` tells whether two points are the same value in memory, not whether their coordinates are the same.

### 8.5 Actor state, behavior values and sponsors

```furca
// A counter that refuses to go past its limit.
export actor Counter(var count: Fixnum = 0, limit: Fixnum = 100) {
    on increment(by: Fixnum) if count + by <= limit {
        count += by
    }

    on increment(by: Fixnum) {
        abort #limit_exceeded
    }

    on get() -> Fixnum {
        count
    }
}

// Forwards the first message to `rcvr` and ignores all later ones,
// like `once_beh` in uFork's tutorial.
export fn once(rcvr: Actor) -> Behavior = actor {
    on msg {
        send msg to rcvr
        become actor {
            on _ {}
        }
    }
}

// A job starts when it receives the selector message start.
protocol Job {
    on start()
}

// Starts a job under its own sponsor, which limits the memory, events
// and cycles the job can use.
export actor Supervisor(budget: Sponsor) {
    on run(job: Job) {
        send job.start() via budget
    }
}
```

### 8.6 Tests

```furca
import { debug_key: Fixnum } from "https://ufork.org/lib/dev.asm"
import { Fib } from examples.fib

test "fib(10) is 55" {
    let fib = create Fib()
    let n = await fib(10)
    assert n == 55
}

test debug_device_present(caps) {
    assert caps[debug_key] is Actor
}
```

### 8.7 Events, mixins, modes and requestors

```furca
// A protocol with an interrupt-style event, implemented by a device driver.
protocol Ticker {
    on set_period(ticks: Fixnum)
    on close()
    event tick(count: Fixnum)
}

protocol Led {
    on set(lit: Bool)
}

// A driver that makes the timer device an event source. The device
// answers each request `delay,target,message` once (timer_dev.md), so
// the driver asks again after every tick, with one request pending.
export actor TimerTicker(timer: Actor): Ticker {
    var period = 0
    var count = 0
    var armed = false

    on set_period(ticks: Fixnum) {
        period = ticks
        if !armed && ticks > 0 {
            armed = true
            send (ticks, self, #wake) to timer
        }
    }

    // `emit` sends the event to every subscriber.
    on #wake {
        count += 1
        emit tick(count)
        armed = period > 0
        if armed {
            send (period, self, #wake) to timer
        }
    }

    // Ends every subscription for good: each subscriber receives `ended`,
    // and later listen requests are refused with the same reason.
    on close() {
        period = 0
        emit ended(#closed)
    }
}

// Counts the events that an actor has handled.
mixin Counting {
    var handled = 0

    on handled_count() -> Fixnum {
        handled
    }
}

// Toggles an LED on every tick. Creating a Blinker subscribes it to `timer`.
export actor Blinker(timer: Ticker, led: Led) with Counting {
    var lit = false

    on timer.tick(count: Fixnum) {
        lit = !lit
        handled += 1
        send led.set(lit)
    }

    // Without ticks, the LED stays lit, which shows the fault: the
    // ticker refused the subscription or ended it.
    on timer.refused(reason: Any) {
        send led.set(true)
    }

    on timer.ended(reason: Any) {
        send led.set(true)
    }
}

// Two modes of a blinker that can be paused. PausedBlinker conforms to
// the actor RunningBlinker, so it answers the tags of RunningBlinker's
// handlers and each can become the other (§4.5). Becoming PausedBlinker
// ends the subscription to `timer.tick`; becoming RunningBlinker renews it.
export actor RunningBlinker(timer: Ticker, led: Led) {
    var lit = false

    on timer.tick(count: Fixnum) {
        lit = !lit
        send led.set(lit)
    }

    on pause() {
        become PausedBlinker(timer, led)
    }

    on resume() {}
}

export actor PausedBlinker(timer: Ticker, led: Led): RunningBlinker {
    on pause() {}

    on resume() {
        become RunningBlinker(timer, led)
    }
}

// A facet that can pause and resume a blinker in either mode, and
// nothing else. Its type is a projection of the actor RunningBlinker.
protocol BlinkerControls = RunningBlinker { pause, resume }

export actor ControlFacet(blinker: RunningBlinker): BlinkerControls {
    on pause() {
        send blinker.pause()
    }

    on resume() {
        send blinker.resume()
    }
}

record Row(name: String, price: Fixnum)

// A requestor: replies #t,price, or #t,0 when the lookup in `table` fails.
export actor PriceLookup(table: Requestor<Symbol, Row>): Requestor<Symbol, Fixnum> {
    on request(item: Symbol) -> Fixnum {
        let row = await table(item) else err {
            return 0
        }
        row.price
    }
}
```

### 8.8 A package manifest

A package's manifest `package.furca` is a Furca module whose function `package` the build tool runs in a uFork virtual machine (§9). The first block shows the types of the build library `std.build`. A dependency has a name, a URL and a version. The name is the first segment of the package paths that import from the dependency (§4.1); it is a `LowerId` and differs from the package's own name, from the names of the other dependencies and from `std`. As in Go modules, the build tool fetches the URL, pins the code by its hash in a lock file, and chooses versions by minimal version selection, which takes for each dependency the highest version that some package requires and never a newer release. The second block is the manifest of a package with one program.

```furca
// The types of a manifest, from the build library `std.build`. Text is a
// `String`, a list of code points. Features are symbols, which `==`
// compares across modules (§7).
export record Package(
    name: String,
    version: String,
    dependencies: [Dependency] = [],
    products: [Product] = [],
    features: [Feature] = [],
    devices: [Fixnum] = [],
    metadata: Metadata = Metadata(),
)

// The name that package paths use (§4.1), and a URL and a version tag,
// as in Go modules.
export record Dependency(name: String, url: String, version: String)

// A library offers modules to other packages; a program is a module
// with a `boot` declaration.
export enum Product {
    case Library(name: String, modules: [String])
    case Program(name: String, module: String)
}

// An optional part of the package that the user switches on, with the
// dependencies it adds. `BuildEnv.features` lists the chosen ones.
export record Feature(name: Symbol, dependencies: [Dependency] = [])

export record Metadata(
    description: String = "",
    authors: [String] = [],
    license: String = "",
    repository: String = "",
)

export record BuildEnv(target: Target, profile: Profile, features: [Symbol], host: Host)

// The virtual machine that the image is for, and its memory in quads.
export record Target(vm: Vm, memory: Fixnum)

// `Os` is the virtual machine of an operating system that loads programs
// and libraries as shared objects (object format, addendum A).
export enum Vm {
    case Js, Rust, Fpga, Os
}

// Debug builds keep the information that the debugger shows.
export enum Profile {
    case Debug, Release
}

// Facts about the machine that builds. A manifest that reads them can
// give different packages on different machines.
export record Host(os: String, variables: [(String, String)], date: String)
```

```furca
// package.furca
import { BuildEnv, Dependency, Feature, Metadata, Package, Product, Profile } from std.build
import { clock_key: Fixnum, debug_key: Fixnum, timer_key: Fixnum } from "https://ufork.org/lib/dev.asm"

const drivers = Dependency("drivers", "https://example.org/furca/drivers", "v0.4.1")
const tracer = Dependency("trace", "https://example.org/furca/trace", "v1.0.0")

export fn package(env: BuildEnv) -> Package {
    // A release build does without the debug device.
    let devices = match env.profile {
        Profile.Debug => [clock_key, timer_key, debug_key],
        Profile.Release => [clock_key, timer_key],
    }
    Package(
        name: "blinker",
        version: "v1.2.0",
        dependencies: [drivers],
        products: [Product.Program("blinker", "blinker.main")],
        features: [Feature(#trace, [tracer])],
        devices: devices,
        metadata: Metadata(description: "Blinks an LED on every tick", license: "MIT"),
    )
}
```

## 9. Decisions

The open questions of drafts 0.1 and 0.2 were decided on 2026-12-15, those of drafts 0.3 to 0.6 on 2026-12-17, those of drafts 0.7 to 0.10 on 2026-12-18, the gaps that the first compiler found on 2026-12-20 (draft 1.2), those that running compiled code found on 2026-12-22 (draft 1.3), and operators on records and enums on 2026-12-26 (draft 1.5); the sections above follow the decisions. Details that the decisions leave open are proposals and are marked "proposed" where they appear.

| Question | Decision | Where |
|---|---|---|
| Typing discipline | Static checking, as in Swift | §4.10 |
| Right operand of `\|>` (draft 1.2) | A function, a member that names one, or a call | §4.8 |
| `[...xs]` (draft 1.2) | An error in expressions as in patterns | §4.8 |
| Assignment targets and `var` parameters (draft 1.2) | A name only; `var` and `let` mark only actor state parameters | §6 rule 7 |
| Overloads and rule 9 (draft 1.2) | Functions of one name in one scope form an overload set | §6 rules 9, 27 |
| Stack effects assumed of uFork (draft 1.2) | As §7 lists them; `alu div` leaves two results (draft 1.3) | §7 |
| Cases without fields of generic enums (draft 1.3) | Values of every instance of the enum | §4.10 |
| Operators on records and enums (draft 1.5) | Calls of methods that are found by name, such as `plus` for `+`; the static type of the left operand decides. No declaration of operators, and none in generic code | §4.3, §4.8 |
| Order (draft 1.5) | One method `compare` for `<`, `<=`, `>` and `>=`, whose result is negative, zero or positive, as in the standard library | §4.8 |
| Equality of records and enums (draft 1.5) | `==` calls `equals` when the type has such a method, and compares identities otherwise | §4.8 |
| Type annotations | Parameters and the fields of records and enum cases carry types; other fields, local variables, lambda parameters and return values are inferred | §4.2, §4.10, §6 |
| Type inference | Local and bidirectional: signatures flow into bodies and expected types into lambdas; type arguments are inferred from the arguments, from left to right | §4.10 |
| Subtyping | Nominal: only a declared conformance makes a subtype, and the type of an actor includes the protocols of its mixins' own handlers; every capability type is an `Actor`, and every type an `Any` | §4.10, §6 |
| Conformance and facets | A type implements every handler and method of the protocols that it declares. A projection such as `protocol CellReader = Cell { read }` keeps the tags of the members that it picks and gives facets their type | §4.4, §6 |
| Types across `become` | The new behavior is a subtype of every protocol in the type of the current one, so the static types of capabilities stay true, and a behavior with selector handlers of its own can become only itself or an actor that conforms to it; behavior values have the type `Behavior<P>`, and `Behavior` alone means `Behavior<Actor>` | §4.5, §4.10, §6 |
| Conformance to an actor | `actor PausedBlinker: RunningBlinker` conforms to every protocol in the type of `RunningBlinker`, its own handlers included, so that the modes of a driver can become each other; the price is that the own handlers of `RunningBlinker` become an interface. Conformances between actors form no cycle | §4.5, §4.10, §6 |
| Projections of actors | A projection of an actor takes members from any protocol in its type, its own handlers included, so that such an actor gets facets; a name that stands for members with different tags is rejected | §4.4, §4.10, §6 |
| Members with the same name | As in Swift: a handler or method implements every member of its type's protocols that has its name and signature, so it answers all of their tags; members with different signatures are overloads, told apart by the arguments and the expected type; no handler names a protocol | §4.5, §4.10, §6 |
| Variance | As in Swift: lists, tuples, optionals and dict values are covariant, functions, requestors and services contravariant in their inputs, and declared generic types invariant | §4.10 |
| `match` and optionals | A `match` covers every value of the type of its operand; `is`, `!= undef` and `if let` narrow a `T?` to a `T` | §4.8, §4.10, §6 |
| Generic constraints | Inline bounds, as in `<T: Ord & Hash>` | §4.2 |
| `Any` | Using an `Any` where another type is expected is a compile error; `is` patterns narrow it | §4.10 |
| Run-time type checks | Deep checks of handler parameters and `await` replies against their types | §4.10 |
| Indexing | As in Swift: a dict lookup gives `V?`, and a list index past the end aborts | §4.8, §4.10 |
| Imports from other languages | Import items may carry types, as in `import { clock_key: Fixnum } from "…"`; the linker checks constants | §4.1 |
| Selector representation | Fixnum tags, as in [proto.md]. Every protocol owns a block of tags that the linker places; `at` fixes the block of a protocol that mirrors assembly code | §4.4, §4.5 |
| Symbols | One quad `[symbol_t, name]` per name for the whole program, made by the linker | §7 |
| Records with more than three fields | The third field of the quad holds a pair-list of the fields from the third on | §7 |
| `await` | uFork's requestor protocol, chosen by the static type of the callee. `else` handles a failure; without it, the failure propagates | §4.7 |
| Serving requestors | Conformance to `Requestor<I, O>` with a handler `on request(input: I) -> O` | §4.7 |
| Requestor failures | A failure discards the effects of the handler since its last `await` and commits only the reply `#f,error` | §4.7 |
| Cancellation | Automatic, without syntax: a requestor waiting at an `await` hands out a cancel actor and passes cancellations on; callers use library combinators | §4.7 |
| Typed services | The predefined protocol `Service<A, R>` with a handler `on call(args: A) -> R` | §4.7, §4.10 |
| Events | Interrupt-style events: protocols declare `event`s, and event handlers `on source.event(…)` receive them | §4.4, §4.5 |
| Event subscription | A listen request, like the `listen` request of the TCP device, answered with a `stop` capability; subscriptions follow the behavior through `create` and `become` | §4.5 |
| Event labels | The listen input `tag,label,self` carries a label that the subscriber chooses, and events arrive as `label,data` | §4.4, §4.5 |
| Refused subscriptions | Every source has the implicit event `refused(reason: Any)`; without a handler, the refusal is reported to the debugger | §4.4, §4.5 |
| Event sources | Immutable state parameters or `let` fields | §4.5, §6 |
| Event drivers | Driver actors of the standard library serve listen requests for devices that do not, such as a ticker on top of the timer | §4.5 |
| Serving events | `emit tick(n)` sends an event to the subscribers, which the compiler keeps; the compiler also answers the listen requests | §4.7 |
| Ending subscriptions | A subscriber whose source ends the subscription receives the implicit event `ended(reason: Any)`. A source written in Furca ends all its subscriptions with `emit ended(reason)`; a `become` keeps them, because the new behavior declares every event of the current one | §4.4, §4.5, §4.7, §6 |
| After `emit ended` | The end is final: the source refuses later listen requests with the same reason, and a source that recovers is a new actor | §4.5, §4.7 |
| Listen requests | Untagged requestor requests, as in the TCP device, so an actor is at most one of a requestor, a service and an event source | §4.7, §6 |
| Inheritance | No class inheritance; mixins declared with `mixin` and used with `with`, besides protocols with default methods | §4.3, §4.5 |
| Mixin order | The handlers of the actor first, then those of its mixins in the order of the `with` clause | §4.5 |
| Package manifest | Executable Furca, like Swift's `Package.swift`: `package.furca` exports a pure function `fn package(env: BuildEnv) -> Package`, which the build tool runs in a uFork virtual machine | §8.8 |
| Manifest types | `Package`: name, version, dependencies, products, features, required devices and metadata. `BuildEnv`: target VM, profile, chosen features and facts about the host | §8.8 |
| Dependencies | A name, a URL and a version; as in Go modules, pinned by hash in a lock file, with versions chosen by minimal version selection | §8.8 |
| Package paths | The first segment names the package itself, a dependency by the name in its `Dependency`, or `std` | §4.1, §8.8 |
| Standard library | `std` comes with the build tool and needs no dependency | §4.1 |
| Type argument brackets | `List<T>` stays, with the `>>` splitting rule and `>` as an ending token | §3.3, §3.6 |
| Leading zeros | Not in decimal literals and radixes; allowed in the digits after `#`, as the EBNF has always permitted, so that `2#0000_1111` keeps its width | §3.5 |
| Fractional numbers | Fixed-point numbers with four decimal places, the record `Fixed` of the standard library; only literals with a point have this type, and fixnums are not converted | §3.5, §4.9, §7 |

## Appendix A. Complete grammar

This appendix collects all productions of §3 and §4 in one place, in the order in which they appear there, so that the grammar can be read in one piece or processed by tools such as railroad-diagram generators. A comment before each group names the subsection that explains it.

The grammar is complete only together with two sets of rules that EBNF does not express: semicolon insertion (§3.3) and disambiguation (§5). The productions must stay identical to those in §3 and §4, so a change has to be made in both places.

### A.1 Lexical grammar

The start symbol is `Input`. The productions describe code points.

```ebnf
/* 3.1 Source text */
Input          ::= ( Token | Whitespace | LineBreak | Comment )*
Token          ::= Identifier | Keyword | IntegerLiteral | FixedLiteral
                 | CharLiteral | StringLiteral | SymbolLiteral | Operator | Punctuator
SourceChar     ::= ( [#x9#xA#xD#x20-#x7E] | [#xA0-#xD7FF] | [#xE000-#xFFFD]
                   | [#x10000-#x10FFFF] ) - BidiControl
BidiControl    ::= [#x61C#x200E#x200F#x202A-#x202E#x2066-#x2069]

/* 3.2 Whitespace, line breaks and comments */
Whitespace     ::= [#x9#x20]+
LineBreak      ::= #xD #xA | #xA | #xD
Comment        ::= LineComment | BlockComment
LineComment    ::= '//' ( SourceChar - [#xA#xD] )*
BlockComment   ::= '/*' ( '/'* BlockComment
                        | ( SourceChar - [*/] )
                        | '*'+ ( SourceChar - [*/] )
                        | '/'+ ( SourceChar - [*/] ) )* '*'* '*/'

/* 3.4 Identifiers and keywords */
Identifier     ::= LowerId | UpperId | QuotedId
LowerId        ::= ( ( [a-z] | '_' ) IdentChar* ) - ( Keyword | '_' )
UpperId        ::= [A-Z] IdentChar*
IdentChar      ::= [A-Za-z0-9_]
QuotedId       ::= '`' [#x20-#x5F#x61-#x7E]+ '`'
Keyword        ::= 'abort' | 'actor' | 'as' | 'assert' | 'at' | 'await'
                 | 'become' | 'boot' | 'break' | 'case' | 'const' | 'continue'
                 | 'create' | 'else' | 'emit' | 'enum' | 'event' | 'export' | 'false'
                 | 'fn' | 'for' | 'from' | 'if' | 'import' | 'in' | 'is' | 'let'
                 | 'match' | 'mixin' | 'nil' | 'on' | 'protocol' | 'record'
                 | 'return' | 'self' | 'send' | 'test' | 'to' | 'true' | 'type'
                 | 'undef' | 'var' | 'via' | 'while' | 'with'

/* 3.5 Literals */
IntegerLiteral ::= DecimalLiteral | RadixLiteral
DecimalLiteral ::= '0' | [1-9] ( '_'? [0-9] )*
RadixLiteral   ::= Radix '#' RadixDigit ( '_'? RadixDigit )*
FixedLiteral   ::= DecimalLiteral '.' [0-9]+
Radix          ::= [2-9] | [12] [0-9] | '3' [0-6]
RadixDigit     ::= [0-9A-Za-z]
CharLiteral    ::= "'" ( ( SourceChar - [#x27#x5C#xA#xD] ) | Escape ) "'"
StringLiteral  ::= '"' ( ( SourceChar - [#x22#x5C#xA#xD] ) | Escape )* '"'
Escape         ::= #x5C ( [btnr0#x22#x27#x5C] | 'u{' HexDigit+ '}' )
HexDigit       ::= [0-9A-Fa-f]
SymbolLiteral  ::= '#' ( ( LowerId | UpperId ) - ( 't' | 'f' ) )

/* 3.6 Operators and punctuators */
Operator       ::= '+' | '-' | '*' | '/' | '%' | '&' | '|' | '^' | '~' | '!'
                 | '<<' | '>>' | '>>>' | '&&' | '||' | '|>'
                 | '==' | '!=' | '<' | '<=' | '>' | '>='
                 | '=' | '+=' | '-=' | '*=' | '/=' | '%=' | '&=' | '|=' | '^='
                 | '<<=' | '>>=' | '>>>='
Punctuator     ::= '(' | ')' | '[' | ']' | '{' | '}' | ',' | ';' | ':' | '.'
                 | '...' | '->' | '=>' | '?' | '$' | '_'
```

### A.2 Syntactic grammar

The start symbol is `Module`. The productions describe tokens: a quoted string stands for the token with that spelling, and the lexical symbols `LowerId`, `UpperId`, `Identifier`, `IntegerLiteral`, `FixedLiteral`, `CharLiteral`, `StringLiteral` and `SymbolLiteral` stand for tokens of that kind.

```ebnf
/* 4.1 Modules, imports and exports */
Module         ::= ';'* ( ImportDecl ';'* )* ( TopItem ';'* )*
ImportDecl     ::= 'import' LowerId 'from' ModuleRef
                 | 'import' '{' ImportItem ( ',' ImportItem )* ','? '}' 'from' ModuleRef
                 | 'import' PackagePath
ImportItem     ::= Identifier ( 'as' Identifier )? TypeAnnotation?
ModuleRef      ::= StringLiteral | PackagePath
PackagePath    ::= LowerId ( '.' LowerId )*
TopItem        ::= 'export'? Declaration | BootDecl | TestDecl
Declaration    ::= ConstDecl | TypeDecl | FnDecl | RecordDecl | EnumDecl
                 | ProtocolDecl | MixinDecl | ActorDecl

/* 4.2 Constants, type aliases and functions */
ConstDecl      ::= 'const' ( LowerId | UpperId ) TypeAnnotation? '=' Expression
TypeDecl       ::= 'type' UpperId TypeParams? '=' Type
TypeParams     ::= '<' TypeParam ( ',' TypeParam )* '>'
TypeParam      ::= UpperId ( ':' NamedType ( '&' NamedType )* )?
TypeAnnotation ::= ':' Type
FnDecl         ::= FnSignature FnBody
FnSignature    ::= 'fn' LowerId TypeParams? '(' ParamList? ')' ReturnType?
ParamList      ::= Param ( ',' Param )* ','?
Param          ::= LowerId TypeAnnotation? ( '=' Expression )?
ReturnType     ::= '->' Type
FnBody         ::= Block | '=' Expression

/* 4.3 Records and enums */
RecordDecl     ::= 'record' UpperId TypeParams? FieldList? Conformance? RecordBody?
RecordBody     ::= '{' ( FnDecl | ';' )* '}'
FieldList      ::= '(' ParamList? ')'
Conformance    ::= ':' NamedType ( ',' NamedType )*
EnumDecl       ::= 'enum' UpperId TypeParams? Conformance? '{' ( EnumMember | ';' )* '}'
EnumMember     ::= 'case' EnumCase ( ',' EnumCase )* | FnDecl
EnumCase       ::= UpperId FieldList?

/* 4.4 Protocols */
ProtocolDecl   ::= 'protocol' UpperId TypeParams? TagBase? Conformance?
                   '{' ( ProtocolMember | ';' )* '}'
                 | 'protocol' UpperId TypeParams? '=' NamedType Projection
Projection     ::= '{' LowerId ( ',' LowerId )* ','? '}'
TagBase        ::= 'at' '-'? IntegerLiteral
ProtocolMember ::= FnSignature FnBody? | HandlerSignature Block? | EventDecl
HandlerSignature ::= 'on' LowerId '(' ParamList? ')' ReturnType?
EventDecl      ::= 'event' LowerId '(' ParamList? ')'

/* 4.5 Actors, mixins and handlers */
ActorDecl      ::= 'actor' UpperId TypeParams? StateParams? Conformance? MixinUse?
                   ActorBody
StateParams    ::= '(' ( StateParam ( ',' StateParam )* ','? )? ')'
StateParam     ::= ( 'var' | 'let' )? Param
MixinDecl      ::= 'mixin' UpperId TypeParams? Conformance? ActorBody
MixinUse       ::= 'with' NamedType ( ',' NamedType )*
ActorBody      ::= '{' ( ActorMember | ';' )* '}'
ActorMember    ::= FieldDecl | FnDecl | Handler
FieldDecl      ::= ( 'var' | 'let' ) LowerId TypeAnnotation? '=' Expression
Handler        ::= HandlerSignature Guard? Block
                 | EventHandler
                 | 'on' Pattern Guard? Block
EventHandler   ::= 'on' LowerId '.' LowerId '(' ParamList? ')' Guard? Block
Guard          ::= 'if' Expression
BehaviorExpr   ::= 'actor' ActorBody

/* 4.6 Entry points */
BootDecl       ::= 'boot' '(' Pattern ')' Block
TestDecl       ::= 'test' ( LowerId | StringLiteral ) ( '(' Pattern ')' )? Block

/* 4.7 Statements */
Block          ::= '{' ';'* ( Statement ( ';'+ Statement )* ';'* )? '}'
Statement      ::= LetStmt | VarStmt | AssignStmt | ExprStmt | ReturnStmt
                 | 'break' | 'continue' | SendStmt | EmitStmt | BecomeStmt | AbortStmt
                 | AssertStmt | WhileStmt | ForStmt | FnDecl
LetStmt        ::= 'let' Pattern TypeAnnotation? '=' Initializer
VarStmt        ::= 'var' LowerId TypeAnnotation? '=' Initializer
Initializer    ::= Expression | Await
Await          ::= 'await' Expression ( 'else' ( LowerId | '_' ) Block )?
AssignStmt     ::= LowerId AssignOp Expression
AssignOp       ::= '=' | '+=' | '-=' | '*=' | '/=' | '%=' | '&=' | '|=' | '^='
                 | '<<=' | '>>=' | '>>>='
ExprStmt       ::= Expression | Await
ReturnStmt     ::= 'return' Expression?
SendStmt       ::= 'send' Expression ( 'to' Expression )? ( 'via' Expression )?
EmitStmt       ::= 'emit' LowerId CallSuffix
BecomeStmt     ::= 'become' Expression
AbortStmt      ::= 'abort' Expression?
AssertStmt     ::= 'assert' Expression
WhileStmt      ::= 'while' Condition Block
ForStmt        ::= 'for' Pattern 'in' Expression Block
Condition      ::= Expression | 'let' Pattern '=' Expression

/* 4.8 Expressions */
Expression     ::= OrExpr | LambdaExpr
OrExpr         ::= AndExpr ( '||' AndExpr )*
AndExpr        ::= CompareExpr ( '&&' CompareExpr )*
CompareExpr    ::= PipeExpr ( CompareOp PipeExpr | 'is' Type )?
CompareOp      ::= '==' | '!=' | '<' | '<=' | '>' | '>='
PipeExpr       ::= BitOrExpr ( '|>' BitOrExpr )*
BitOrExpr      ::= BitXorExpr ( '|' BitXorExpr )*
BitXorExpr     ::= BitAndExpr ( '^' BitAndExpr )*
BitAndExpr     ::= ShiftExpr ( '&' ShiftExpr )*
ShiftExpr      ::= AddExpr ( ( '<<' | '>>' | '>>>' ) AddExpr )*
AddExpr        ::= MulExpr ( ( '+' | '-' ) MulExpr )*
MulExpr        ::= UnaryExpr ( ( '*' | '/' | '%' ) UnaryExpr )*
UnaryExpr      ::= ( '-' | '!' | '~' | 'create' ) UnaryExpr
                 | PostfixExpr
PostfixExpr    ::= PrimaryExpr ( CallSuffix | MemberSuffix | IndexSuffix )*
CallSuffix     ::= '(' ( Argument ( ',' Argument )* ','? )? ')'
Argument       ::= ( LowerId ':' )? Expression
MemberSuffix   ::= '.' Identifier
IndexSuffix    ::= '[' Expression ']'
PrimaryExpr    ::= LiteralExpr | Identifier | 'self' | ParenExpr | CollectionExpr
                 | Block | IfExpr | MatchExpr | BehaviorExpr
LiteralExpr    ::= IntegerLiteral | FixedLiteral | CharLiteral | StringLiteral | SymbolLiteral
                 | 'true' | 'false' | 'nil' | 'undef'
ParenExpr      ::= '(' Expression ( ( ',' Expression )+ ','? )? ')'
CollectionExpr ::= '[' ( ':' | CollectionBody )? ']'
CollectionBody ::= Expression ':' Expression ( ',' Expression ':' Expression )* ','?
                 | Expression ( ',' Expression )* ( ',' '...' Expression )? ','?
IfExpr         ::= 'if' Condition Block ( 'else' ( IfExpr | Block ) )?
MatchExpr      ::= 'match' Expression '{' ( MatchArm ( ArmSep+ MatchArm )* ArmSep* )? '}'
MatchArm       ::= Pattern Guard? '=>' Expression
ArmSep         ::= ',' | ';'
LambdaExpr     ::= 'fn' '(' ParamList? ')' ReturnType? ( '=>' Expression | Block )

/* 4.9 Patterns */
Pattern        ::= AsPattern ( '|' AsPattern )*
AsPattern      ::= TypedPattern ( 'as' LowerId )?
TypedPattern   ::= PrimaryPattern ( 'is' Type )?
PrimaryPattern ::= '_'
                 | LowerId
                 | LiteralPattern
                 | '$' ( Identifier ( '.' Identifier )* | '(' Expression ')' )
                 | ConstructorRef ( '(' ( PatternArg ( ',' PatternArg )* ','? )? ')' )?
                 | '(' Pattern ( ( ',' Pattern )+ ','? )? ')'
                 | '[' ( Pattern ( ',' Pattern )* ( ',' '...' Pattern )? ','? )? ']'
LiteralPattern ::= '-'? ( IntegerLiteral | FixedLiteral ) | CharLiteral | StringLiteral | SymbolLiteral
                 | 'true' | 'false' | 'nil' | 'undef'
ConstructorRef ::= ( LowerId '.' )* UpperId ( '.' UpperId )*
PatternArg     ::= ( LowerId ':' )? Pattern

/* 4.10 Types */
Type           ::= FunctionType | OptionalType
FunctionType   ::= 'fn' '(' ( Type ( ',' Type )* )? ')' '->' Type
OptionalType   ::= PrimaryType '?'?
PrimaryType    ::= NamedType
                 | '(' Type ( ',' Type )* ')'
                 | '[' Type ( ':' Type )? ']'
NamedType      ::= ( LowerId '.' )* UpperId TypeArgs?
TypeArgs       ::= '<' Type ( ',' Type )* '>'
```
