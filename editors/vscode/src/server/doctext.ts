// Finds and reads documentation comments, `///` and `/** … */`, by the
// rules of furca-docc: docc/furca/docc/comments.furca and doc_text.furca.
// docc/tests/text/ holds the examples that both are tested with.
import type { Range } from './lexer.ts'
import type { Analysis } from './resolver.ts'

// Not dividers such as `////` and `/***`, nor the empty comment `/**/`.
export const isDocumentation = (comment: string) => /^(\/\/\/(?!\/)|\/\*\*(?![*/]))/.test(comment)

// The text of the documentation comments of the declaration at `offset`,
// or undefined when it has none.
export function documentationAt(a: Analysis, offset: number, isCase: boolean): string | undefined {
    const tokens = a.tokens.filter(t => t.end > t.start)
    let index = tokens.findIndex(t => t.start === offset)
    if (index < 0) return undefined
    // The comments of `case A, B` are those of both cases.
    if (isCase) while (index > 0 && tokens[index].kind !== 'case') index--
    if (tokens[index - 1]?.kind === 'export') index--
    const gap = { start: tokens[index - 1]?.end ?? 0, end: tokens[index].start }
    const found = a.comments.filter(c => c.start >= gap.start && c.end <= gap.end && leads(a.text, gap.start, c))
        .map(c => a.text.slice(c.start, c.end)).filter(isDocumentation)
    return found.length ? readText(found) : undefined
}

// Whether a comment is the first on its line apart from other comments.
// `start` is the end of the token before it.
const leads = (text: string, start: number, comment: Range) =>
    start === 0 || /[\r\n]/.test(text.slice(start, comment.start))

const lineBreak = /\r\n|\r|\n/
const trimStart = (s: string) => s.replace(/^[ \t]+/, '')
const trimEnd = (s: string) => s.replace(/[ \t]+$/, '')

// The text of the comments of one declaration, joined by line breaks.
export const readText = (comments: string[]) =>
    comments.map(c => c.startsWith('//') ? trimEnd(c.slice(3).replace(/^ /, '')) : blockText(c)).join('\n')

function blockText(comment: string): string {
    const [first, ...others] = comment.slice(3, -2).split(lineBreak)
    const lines = [trimEnd(trimStart(first)), ...stripLines(others)]
    while (lines[0] === '') lines.shift()
    while (lines.at(-1) === '') lines.pop()
    return lines.join('\n')
}

// The lines of a block after its first one: without `*` and one space when
// each of them starts so, else without their common indentation.
function stripLines(lines: string[]): string[] {
    const filled = lines.filter(l => trimStart(l) !== '')
    if (filled.every(l => trimStart(l).startsWith('*'))) {
        return lines.map(l => trimEnd(trimStart(l).replace(/^\* ?/, '')))
    }
    const common = Math.min(...filled.map(l => l.length - trimStart(l).length))
    return lines.map(l => trimEnd(l.slice(common)))
}
