// The settings that the server asks for, without a compiler while the
// workspace is not trusted. VS Code itself ignores only the compiler settings
// of such a workspace; a relative path in the user's own settings would still
// name a program in it.
export function withoutCompiler(sections: (string | undefined)[], settings: unknown[]): unknown[] {
    return settings.map((value, i) => sections[i] === 'furca.compiler' ? null : value)
}
