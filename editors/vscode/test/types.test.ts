import assert from 'node:assert/strict'
import { test } from 'node:test'
import { pathToFileURL } from 'node:url'
import { analyze } from '../src/server/resolver.ts'
import { Types } from '../src/server/types.ts'
import { Workspace } from '../src/server/workspace.ts'
import { read, repository, validFiles } from './files.ts'

// The files are valid, so every member that is looked up exists. A type
// that is inferred wrongly rarely has a member of the right name.
test('names and members in the repository resolve', async t => {
    const workspace = new Workspace()
    await workspace.addFolder(pathToFileURL(repository).toString())
    const types = new Types((name, from) => workspace.findModule(name, from))
    const count = { imports: 0, members: 0, openMembers: 0, patterns: 0 }
    for (const file of validFiles) {
        const uri = pathToFileURL(file).toString()
        const analysis = analyze(uri, read(file))
        for (const r of analysis.references) {
            const symbols = types.resolve(analysis, r)
            const line = () => `${file}:${analysis.text.slice(0, r.start).split('\n').length}`
            if (r.kind === 'export' && workspace.findModule(r.module, uri)) {
                assert.ok(symbols.every(s => s.kind !== 'import'), `${line()}: ${r.name}`)
                count.imports++
            } else if (r.kind === 'pattern') {
                assert.ok(symbols.length, line())
                count.patterns++
            } else if (r.kind === 'member') {
                count.members++
                if (!symbols.length) count.openMembers++
            }
        }
    }
    t.diagnostic(JSON.stringify(count))
    assert.ok(count.imports > 1000 && count.patterns > 1000)
    assert.ok(count.openMembers < count.members / 100)
})
