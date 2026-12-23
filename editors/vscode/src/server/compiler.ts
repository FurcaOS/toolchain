// Runs the Furca compiler on a file and reads its diagnostics
// (compile/furca/compile/diag.furca). The compiler has no mode that only
// checks, so it writes its objects into a directory that is removed again.
import { spawn } from 'node:child_process'
import { mkdtemp, realpath, rm } from 'node:fs/promises'
import { homedir, tmpdir } from 'node:os'
import * as path from 'node:path'

export interface CompilerSettings {
    path: string
    arguments: string[]
    target: string
    importPaths: string[]
    emulator: string
    // In seconds.
    timeout: number
}

export interface CompilerDiagnostic {
    severity: 'error' | 'warning' | 'note'
    message: string
    file: string
    // Counted from 1, in code points; missing for a message about the file.
    line?: number
    column?: number
    // The code points that the message is about, at least 1.
    length: number
}

export type CompilerResult =
    | { outcome: 'finished'; diagnostics: CompilerDiagnostic[] }
    | { outcome: 'failed'; reason: string }
    | { outcome: 'cancelled' }

const header = /^(.+?):(?:(\d+):(\d+):)? (error|warning|note): (.*)$/

// Reads `file:line:column: severity: message`, each followed by the source
// line and a line that marks the range with `^~~~`.
export function parseDiagnostics(output: string): CompilerDiagnostic[] {
    const diagnostics: CompilerDiagnostic[] = []
    const lines = output.split('\n')
    for (let i = 0; i < lines.length; i++) {
        const match = header.exec(lines[i])
        if (!match) continue
        const [, file, line, column, severity, message] = match
        const diagnostic: CompilerDiagnostic = {
            file, message, severity: severity as CompilerDiagnostic['severity'], length: 1,
        }
        if (line) {
            diagnostic.line = Number(line)
            diagnostic.column = Number(column)
            diagnostic.length = /\^~*/.exec(lines[i + 2] ?? '')?.[0].length ?? 1
            i += 2
        }
        diagnostics.push(diagnostic)
    }
    return diagnostics
}

// Without the object of an imported module, the names that come from it are
// all undeclared; then only the messages about the modules are of use.
export function withoutConsequences(diagnostics: CompilerDiagnostic[]): CompilerDiagnostic[] {
    const missing = diagnostics.filter(d => /^the module '.*' was not found: /.test(d.message))
    return missing.length ? missing : diagnostics
}

// A setting that names a path: `~`, `${workspaceFolder}` and paths relative
// to the workspace folder.
export function expandPath(value: string, folder: string | undefined): string {
    const expanded = value.replaceAll('${workspaceFolder}', folder ?? '.').replace(/^~(?=\/|$)/, homedir())
    return folder ? path.resolve(folder, expanded) : expanded
}

export async function compile(
    file: string, folder: string | undefined, settings: CompilerSettings, signal: AbortSignal,
): Promise<CompilerResult> {
    const scratch = await realpath(await mkdtemp(path.join(tmpdir(), 'furca-lsp-')))
    try {
        const imports = settings.importPaths.flatMap(p => ['-I', expandPath(p, folder)])
        const args = [
            ...settings.arguments, file, '--target', settings.target, '--profile', 'release', '--output', scratch, ...imports,
        ]
        const env: NodeJS.ProcessEnv = { ...process.env, TMPDIR: scratch }
        if (settings.emulator) env.FURCA_EMU = expandPath(settings.emulator, folder)
        return await run(expandPath(settings.path, folder), args, { cwd: scratch, env }, settings.timeout, signal)
    } finally {
        await rm(scratch, { recursive: true, force: true })
    }
}

function run(
    command: string, args: string[], options: { cwd: string; env: NodeJS.ProcessEnv }, timeout: number, signal: AbortSignal,
): Promise<CompilerResult> {
    return new Promise(resolve => {
        if (signal.aborted) {
            resolve({ outcome: 'cancelled' })
            return
        }
        // A process group of its own, so that stopping the script stops the
        // emulator that it started, too.
        const child = spawn(command, args, { ...options, detached: true, stdio: ['ignore', 'ignore', 'pipe'] })
        let output = ''
        let stopped: CompilerResult | undefined
        const stop = (result: CompilerResult) => {
            stopped ??= result
            try {
                process.kill(-child.pid!, 'SIGKILL')
            } catch {
                // It has ended already.
            }
        }
        const cancel = () => stop({ outcome: 'cancelled' })
        const timer = setTimeout(() => stop({ outcome: 'failed', reason: `it took longer than ${timeout} s` }), timeout * 1000)
        signal.addEventListener('abort', cancel)
        const finish = (result: CompilerResult) => {
            clearTimeout(timer)
            signal.removeEventListener('abort', cancel)
            resolve(stopped ?? result)
        }
        child.stderr.setEncoding('utf8').on('data', text => output += text)
        child.on('error', error => finish({ outcome: 'failed', reason: error.message }))
        // Exit status 0 comes with warnings and 1 with errors; any other one
        // is a wrong command line or an internal error.
        child.on('close', code => finish(code === 0 || code === 1
            ? { outcome: 'finished', diagnostics: parseDiagnostics(output) }
            : { outcome: 'failed', reason: output.trim() || `exit status ${code}` }))
    })
}
