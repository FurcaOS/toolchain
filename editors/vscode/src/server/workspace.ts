// The Furca files of the workspace, and the modules that they are.
import { readdir, readFile } from 'node:fs/promises'
import * as path from 'node:path'
import { URI } from 'vscode-uri'
import { type Analysis, analyze, moduleName } from './resolver.ts'

const skippedDirectories = new Set(['node_modules', 'build', 'dist'])
const isSkipped = (name: string) => name.startsWith('.') || skippedDirectories.has(name)

const parts = (uri: string) => URI.parse(uri).path.split('/')

export class Workspace {
    private readonly folders = new Set<string>()
    // The files on disk, and over them the open documents.
    private readonly files = new Map<string, Analysis>()
    private readonly open = new Map<string, Analysis>()

    // Reads the files of a folder, except in hidden and build directories.
    async addFolder(uri: string): Promise<void> {
        if (URI.parse(uri).scheme !== 'file') return
        this.folders.add(uri)
        const scan = async (directory: string): Promise<void> => {
            const entries = await readdir(directory, { withFileTypes: true }).catch(() => [])
            for (const entry of entries) {
                const file = path.join(directory, entry.name)
                if (entry.isDirectory() && !isSkipped(entry.name)) await scan(file)
                else if (entry.isFile() && entry.name.endsWith('.furca')) await this.read(URI.file(file).toString())
            }
        }
        await scan(URI.parse(uri).fsPath)
    }

    removeFolder(uri: string): void {
        this.folders.delete(uri)
        for (const file of this.files.keys()) {
            if (!this.folderOf(file)) this.files.delete(file)
        }
    }

    // The innermost folder that holds the file.
    folderOf(uri: string): string | undefined {
        return [...this.folders].filter(f => uri.startsWith(f.endsWith('/') ? f : f + '/'))
            .sort((a, b) => b.length - a.length)[0]
    }

    // Reads a file that was made or changed on disk, or forgets a deleted one.
    async refresh(uri: string): Promise<void> {
        const normalized = URI.parse(uri).toString()
        const folder = this.folderOf(normalized)
        if (!folder || parts(normalized).slice(parts(folder).length, -1).some(isSkipped)) return
        await this.read(normalized)
    }

    private async read(uri: string): Promise<void> {
        try {
            this.files.set(uri, analyze(uri, await readFile(URI.parse(uri).fsPath, 'utf8')))
        } catch {
            this.files.delete(uri)
        }
    }

    // `uri` as the client writes it is the key of an open document.
    setOpen(uri: string, text: string): Analysis {
        const analysis = analyze(uri, text)
        this.open.set(URI.parse(uri).toString(), analysis)
        return analysis
    }

    close(uri: string): void {
        this.open.delete(URI.parse(uri).toString())
    }

    get(uri: string): Analysis | undefined {
        const normalized = URI.parse(uri).toString()
        return this.open.get(normalized) ?? this.files.get(normalized)
    }

    private *uris(): Iterable<string> {
        yield* this.open.keys()
        for (const uri of this.files.keys()) if (!this.open.has(uri)) yield uri
    }

    // The module `name`, `a.b.c` for a file `…/a/b/c.furca`. The compiler
    // finds modules through its `-I` directories, which the editor does not
    // know; of several files that fit, this takes the one closest to `from`.
    findModule(name: string, from: string): Analysis | undefined {
        const suffix = `/${name.replaceAll('.', '/')}.furca`
        const fromParts = parts(from)
        const shared = (uri: string) => {
            const other = parts(uri)
            const end = other.findIndex((part, i) => part !== fromParts[i])
            return end < 0 ? other.length : end
        }
        const found = [...this.uris()].filter(uri => URI.parse(uri).path.endsWith(suffix))
            .sort((a, b) => shared(b) - shared(a) || a.length - b.length || (a < b ? -1 : 1))
        return found.length ? this.get(found[0]) : undefined
    }

    // The names by which modules of the workspace are imported somewhere.
    importedModules(from: string): string[] {
        const names = new Set<string>()
        for (const uri of this.uris()) {
            for (const { source } of this.get(uri)!.imports) if (source) names.add(moduleName(source))
        }
        return [...names].filter(name => this.findModule(name, from))
    }
}
