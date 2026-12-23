// Bundles the client and the server into dist/.
import * as esbuild from 'esbuild'

const production = process.argv.includes('--production')
const context = await esbuild.context({
    entryPoints: { extension: 'src/extension.ts', server: 'src/server/server.ts' },
    outdir: 'dist',
    bundle: true,
    format: 'cjs',
    platform: 'node',
    target: 'node20',
    external: ['vscode'],
    minify: production,
    sourcemap: !production,
    logLevel: 'info',
})
if (process.argv.includes('--watch')) {
    await context.watch()
} else {
    await context.rebuild()
    await context.dispose()
}
