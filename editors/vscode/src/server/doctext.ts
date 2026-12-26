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

// MARK: Tags

const tagLine = /^[ \t]*@(param|return|see|since|deprecated|author|version)(?:[ \t]+(.*))?$/

// Splits a text at its tags, as docc/furca/docc/tags.furca does: a tag
// starts a line outside fenced code, and its text goes on up to the next
// one. The lines of a tag lose their indentation, and code that of its fence.
function splitTags(text: string): { before: string; tags: { name: string; text: string }[] } {
    const before: string[] = []
    const tags: { name: string; lines: string[] }[] = []
    let fence: { length: number; indent: number } | undefined
    for (const line of text.split('\n')) {
        const tag = fence ? null : tagLine.exec(line)
        if (tag) {
            tags.push({ name: tag[1], lines: [tag[2] ?? ''] })
            continue
        }
        const [, indent, backticks, rest] = /^([ \t]*)(`*)(.*)$/.exec(line)!
        let own = trimStart(line)
        if (!fence) {
            if (backticks.length >= 3) fence = { length: backticks.length, indent: indent.length }
        } else if (backticks.length >= fence.length && rest.trim() === '') {
            fence = undefined
        } else {
            own = line.slice(Math.min(fence.indent, indent.length))
        }
        if (tags.length) tags.at(-1)!.lines.push(own)
        else before.push(line)
    }
    return { before: before.join('\n').trim(), tags: tags.map(t => ({ name: t.name, text: t.lines.join('\n').trim() })) }
}

const listItem = (text: string) => '- ' + text.replace(/\n(?!\n|$)/g, '\n  ')

// Text that starts with a list, a heading or fenced code needs a line of its own.
const startsBlock = (text: string) => /^([-*] |\d+\. |#{1,6} |```)/.test(text)

function titled(title: string, texts: string[]): string {
    if (texts.length === 0) return ''
    if (texts.length > 1) return `**${title}**\n\n${texts.map(listItem).join('\n')}`
    return `**${title}**${startsBlock(texts[0]) ? '\n\n' : ' '}${texts[0]}`.trimEnd()
}

function parameter(text: string): string {
    const [, name, description] = /^(\S+)\s*([^]*)$/.exec(text)!
    return `\`${name}\`` + (description && (startsBlock(description) ? '\n\n' : ': ') + description)
}

// The text of documentation comments as Markdown, with its tags in the
// order of the pages of furca-docc: `@deprecated` first, the others after
// the description. Tags without a text are left out but for `@deprecated`.
export function formatTags(text: string): string {
    const { before, tags } = splitTags(text)
    if (tags.length === 0) return text
    const texts = (name: string) => tags.filter(t => t.name === name && (t.text || name === 'deprecated')).map(t => t.text)
    const parameters = texts('param').map(parameter)
    // A name, as opposed to any other text.
    const references = texts('see').map(t => /^[A-Za-z_][\w.]*$/.test(t) ? `\`${t}\`` : t)
    return [
        titled('Deprecated', texts('deprecated')),
        before,
        parameters.length ? `**Parameters**\n\n${parameters.map(listItem).join('\n')}` : '',
        titled('Returns', texts('return')),
        references.every(r => r.startsWith('`')) && references.length ? `**See also** ${references.join(', ')}` : titled('See also', references),
        titled('Since', texts('since')),
        titled('Version', texts('version')),
        titled('Author', texts('author')),
    ].filter(Boolean).join('\n\n')
}
