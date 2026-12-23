// The client: starts the language server for `.furca` files.
import * as vscode from 'vscode'
import { LanguageClient, TransportKind } from 'vscode-languageclient/node'

let client: LanguageClient | undefined

export async function activate(context: vscode.ExtensionContext): Promise<void> {
    const module = context.asAbsolutePath('dist/server.js')
    const watcher = vscode.workspace.createFileSystemWatcher('**/*.furca')
    client = new LanguageClient('furca', 'Furca', { module, transport: TransportKind.ipc }, {
        documentSelector: [{ language: 'furca' }],
        synchronize: { fileEvents: watcher },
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
