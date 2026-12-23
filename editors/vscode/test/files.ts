// The `.furca` files of the repository that the tests read.
import { readdirSync, readFileSync } from 'node:fs'
import * as path from 'node:path'

export const extensionRoot = path.resolve(import.meta.dirname, '..')
export const repository = path.resolve(extensionRoot, '../..')
const errorCases = path.join(repository, 'compile/tests/errors')

function furcaFiles(directory: string): string[] {
    return readdirSync(directory, { withFileTypes: true }).flatMap(entry => {
        const file = path.join(directory, entry.name)
        if (entry.isDirectory()) {
            const skipped = entry.name.startsWith('.') || ['node_modules', 'build'].includes(entry.name)
            return skipped ? [] : furcaFiles(file)
        }
        return entry.name.endsWith('.furca') ? [file] : []
    })
}

const isErrorCase = (file: string) => file.startsWith(errorCases + path.sep)

const all = furcaFiles(repository)
export const validFiles = all.filter(f => !isErrorCase(f))
export const errorFiles = all.filter(isErrorCase)

export const read = (file: string) => readFileSync(file, 'utf8')
export const isUtf8 = (file: string) => !read(file).includes('\ufffd')
export const relative = (file: string) => path.relative(repository, file)
