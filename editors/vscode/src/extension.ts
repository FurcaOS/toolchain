// The client: starts the language server for `.furca` files.
import * as vscode from 'vscode'
import { LanguageClient, TransportKind } from 'vscode-languageclient/node'
import { withoutCompiler } from './trust.ts'

let client: LanguageClient | undefined

export async function activate(context: vscode.ExtensionContext): Promise<void> {
    const module = context.asAbsolutePath('dist/server.js')
    const watcher = vscode.workspace.createFileSystemWatcher('**/*.furca')
    client = new LanguageClient('furca', 'Furca', { module, transport: TransportKind.ipc }, {
        documentSelector: [{ language: 'furca' }],
        synchronize: { fileEvents: watcher },
        middleware: {
            workspace: {
                // The server asks on every save, so trust takes effect at once.
                configuration: async (params, token, next) => {
                    const settings = await next(params, token)
                    if (vscode.workspace.isTrusted || !Array.isArray(settings)) return settings
                    return withoutCompiler(params.items.map(item => item.section), settings)
                },
            },
        },
    })
    context.subscriptions.push(
        watcher,
        vscode.commands.registerCommand('furca.restartServer', () => client?.restart()),
    )
    await client.start()
}

export async function deactivate(): Promise<void> {
    await client?.stop()
}
