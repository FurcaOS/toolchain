// The Furca language server: connects the editor to the features.
import {
    createConnection, type Diagnostic, DiagnosticSeverity, ProposedFeatures, TextDocuments, TextDocumentSyncKind,
} from 'vscode-languageserver/node'
import { TextDocument } from 'vscode-languageserver-textdocument'
import { URI } from 'vscode-uri'
import { compile, type CompilerDiagnostic, type CompilerSettings, withoutConsequences } from './compiler.ts'
import { completion, definition, documentSymbols, hover } from './features.ts'
import type { SyntaxError } from './lexer.ts'
import type { Analysis } from './resolver.ts'
import { Types } from './types.ts'
import { Workspace } from './workspace.ts'

const connection = createConnection(ProposedFeatures.all)
const documents = new TextDocuments(TextDocument)
const workspace = new Workspace()
// The compiler's diagnostics of documents that did not change since.
const compiled = new Map<string, Diagnostic[]>()
// The compiler runs one at a time, as it takes a processor and much memory.
let compilerQueue: Promise<void> = Promise.resolve()
const compilerRuns = new Map<string, AbortController>()
let clientHasConfiguration = false
let clientHasFolders = false
let initialFolders: string[] = []
// Questions wait until the files of the workspace are read.
let setReady: () => void
const ready = new Promise<void>(resolve => { setReady = resolve })

connection.onInitialize(params => {
    clientHasConfiguration = !!params.capabilities.workspace?.configuration
    clientHasFolders = !!params.capabilities.workspace?.workspaceFolders
    initialFolders = (params.workspaceFolders ?? []).map(f => f.uri)
    return {
        capabilities: {
            textDocumentSync: { openClose: true, change: TextDocumentSyncKind.Incremental, save: true },
            documentSymbolProvider: true,
            definitionProvider: true,
            hoverProvider: true,
            completionProvider: { triggerCharacters: ['.'] },
            workspace: { workspaceFolders: { supported: true, changeNotifications: true } },
        },
        serverInfo: { name: 'furca' },
    }
})

connection.onInitialized(async () => {
    if (clientHasFolders) {
        connection.workspace.onDidChangeWorkspaceFolders(async event => {
            event.removed.forEach(f => workspace.removeFolder(f.uri))
            for (const folder of event.added) await workspace.addFolder(folder.uri)
        })
    }
    for (const folder of initialFolders) await workspace.addFolder(folder)
    setReady()
})

connection.onDidChangeWatchedFiles(async ({ changes }) => {
    await ready
    for (const change of changes) await workspace.refresh(change.uri)
})

connection.onShutdown(() => compilerRuns.forEach(run => run.abort()))

// MARK: Diagnostics

function publish(document: TextDocument, analysis: Analysis): void {
    const own = (severity: DiagnosticSeverity) => (e: SyntaxError): Diagnostic => ({
        range: { start: document.positionAt(e.start), end: document.positionAt(e.end) },
        severity, message: e.message, source: 'furca',
    })
    // After a syntax error, a declaration may be missing for that reason.
    const errors = analysis.syntaxErrors.length ? analysis.syntaxErrors : analysis.nameErrors
    const diagnostics = errors.map(own(DiagnosticSeverity.Error))
    const same = (a: Diagnostic) => diagnostics.some(b => a.message === b.message
        && a.range.start.line === b.range.start.line && a.range.start.character === b.range.start.character)
    const more = (compiled.get(document.uri) ?? []).filter(d => !same(d))
    void connection.sendDiagnostics({ uri: document.uri, version: document.version, diagnostics: [...diagnostics, ...more] })
}

documents.onDidChangeContent(({ document }) => {
    compiled.delete(document.uri)
    compilerRuns.get(document.uri)?.abort()
    publish(document, workspace.setOpen(document.uri, document.getText()))
})

documents.onDidClose(({ document }) => {
    compiled.delete(document.uri)
    compilerRuns.get(document.uri)?.abort()
    workspace.close(document.uri)
    void connection.sendDiagnostics({ uri: document.uri, diagnostics: [] })
})

documents.onDidSave(({ document }) => {
    compilerRuns.get(document.uri)?.abort()
    const run = new AbortController()
    compilerRuns.set(document.uri, run)
    compilerQueue = compilerQueue
        .then(() => compileDocument(document, run.signal))
        .catch(error => connection.console.error(`Compiling ${document.uri}: ${error}`))
        .finally(() => {
            if (compilerRuns.get(document.uri) === run) compilerRuns.delete(document.uri)
        })
})

async function compileDocument(document: TextDocument, signal: AbortSignal): Promise<void> {
    if (signal.aborted || !clientHasConfiguration || URI.parse(document.uri).scheme !== 'file') return
    const settings: CompilerSettings | null =
        await connection.workspace.getConfiguration({ scopeUri: document.uri, section: 'furca.compiler' })
    const analysis = workspace.get(document.uri)
    // The server shows syntax errors itself, with the compiler's messages.
    if (!settings?.path || !analysis || analysis.syntaxErrors.length) return
    const file = URI.parse(document.uri).fsPath
    const folder = workspace.folderOf(document.uri)
    const result = await compile(file, folder && URI.parse(folder).fsPath, settings, signal)
    if (result.outcome === 'failed') {
        connection.console.warn(`The compiler could not check ${file}: ${result.reason}`)
    } else if (result.outcome === 'finished' && !signal.aborted) {
        compiled.set(document.uri, convert(document, file, withoutConsequences(result.diagnostics)))
        publish(document, analysis)
    }
}

const severities = {
    error: DiagnosticSeverity.Error, warning: DiagnosticSeverity.Warning, note: DiagnosticSeverity.Information,
}

function convert(document: TextDocument, file: string, diagnostics: CompilerDiagnostic[]): Diagnostic[] {
    const result: Diagnostic[] = []
    for (const d of diagnostics) {
        const here = d.file === file
        const range = here ? rangeOf(document, d) : { start: document.positionAt(0), end: document.positionAt(0) }
        const message = here ? d.message : `${d.file}: ${d.message}`
        const previous = result.at(-1)
        // A note explains the error before it.
        if (d.severity === 'note' && previous) {
            previous.relatedInformation = [
                ...(previous.relatedInformation ?? []), { location: { uri: document.uri, range }, message },
            ]
        } else {
            result.push({ range, message, severity: severities[d.severity], source: 'furca-compile' })
        }
    }
    return result
}

// The compiler counts code points, the editor UTF-16 code units.
function rangeOf(document: TextDocument, d: CompilerDiagnostic) {
    const line = (d.line ?? 1) - 1
    const start = document.offsetAt({ line, character: 0 })
    const text = document.getText().slice(start, document.offsetAt({ line: line + 1, character: 0 })).replace(/[\r\n]+$/, '')
    const characters = [...text]
    const at = (column: number) => ({ line, character: characters.slice(0, column).join('').length })
    const column = (d.column ?? 1) - 1
    return { start: at(column), end: at(column + d.length) }
}

// MARK: Requests

const types = () => new Types((name, from) => workspace.findModule(name, from))

async function analysisAt(uri: string, position: { line: number; character: number }) {
    await ready
    const document = documents.get(uri)
    const analysis = document && workspace.get(uri)
    return analysis && { analysis, offset: document.offsetAt(position) }
}

connection.onDocumentSymbol(({ textDocument }) => {
    const analysis = documents.get(textDocument.uri) && workspace.get(textDocument.uri)
    return analysis ? documentSymbols(analysis) : []
})

connection.onDefinition(async ({ textDocument, position }) => {
    const place = await analysisAt(textDocument.uri, position)
    return place && definition(place.analysis, place.offset, types(), name => workspace.findModule(name, textDocument.uri))
})

connection.onHover(async ({ textDocument, position }) => {
    const place = await analysisAt(textDocument.uri, position)
    return place && hover(place.analysis, place.offset, types(), name => workspace.findModule(name, textDocument.uri))
})

connection.onCompletion(async ({ textDocument, position }) => {
    const place = await analysisAt(textDocument.uri, position)
    return place && completion(place.analysis, place.offset, types(), () => workspace.importedModules(textDocument.uri))
})

documents.listen(connection)
connection.listen()
