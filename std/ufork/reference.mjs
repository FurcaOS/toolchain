// Writes the quads of uFork's library as uFork's own assembler makes them,
// as text like that of `compile/furca-assemble --emit-quads`. The tests
// compare the two; they use the stored texts in `reference/` and need no
// JavaScript.
//
//     node std/ufork/reference.mjs UFORK [OUTPUT]
//
// UFORK is a checkout of uFork at the commit in `COMMIT`, OUTPUT the
// directory for the texts, by default `reference/` beside this script.
import fs from "node:fs";
import path from "node:path";
import url from "node:url";

const here = path.dirname(url.fileURLToPath(import.meta.url));
const [ufork, output = path.join(here, "reference")] = process.argv.slice(2);
if (ufork === undefined) {
    console.error("usage: node reference.mjs UFORK [OUTPUT]");
    process.exit(2);
}
const {default: assemble} = await import(url.pathToFileURL(path.resolve(ufork, "lib/assemble.js")));

const literals = {undef: "#?", nil: "#nil", true: "#t", false: "#f"};

function value(v) {
    if (typeof v === "number") {
        return String(v);
    }
    const list = (name, ...parts) => "(" + [name, ...parts.filter((x) => x !== undefined).map(value)].join(" ") + ")";
    switch (v.kind) {
    case "literal": return literals[v.value];
    case "type": return v.arity === undefined ? "#" + v.name + "_t" : "(type_t " + v.arity + ")";
    case "ref": return v.module === undefined ? v.name : v.module + "." + v.name;
    case "pair": return list("pair_t", v.head, v.tail);
    case "dict": return list("dict_t", v.key, v.value, v.next);
    case "quad": return list("quad", v.t, v.x, v.y, v.z);
    case "instr": return "code";
    default: throw new Error("unknown value " + JSON.stringify(v));
    }
}

function code(v, indent, out) {
    if (v?.kind !== "instr") {
        out.push(indent + value(v));
        return;
    }
    const deeper = indent + "    ";
    if (v.op === "if") {
        out.push(indent + "if t");
        code(v.t, deeper, out);
        out.push(indent + "f");
        code(v.f, deeper, out);
        return;
    }
    if (v.op === "push" && v.imm.kind === "instr") {
        out.push(indent + "push");
        code(v.imm, deeper, out);
        out.push(indent + "at");
    } else if (v.imm === undefined) {
        out.push(indent + v.op);
    } else {
        out.push(indent + v.op + " " + (typeof v.imm === "string" ? v.imm : value(v.imm)));
    }
    if (v.k !== undefined) {
        code(v.k, indent, out);
    }
}

const files = fs.readdirSync(path.join(ufork, "lib"), {recursive: true}).filter((f) => f.endsWith(".asm")).sort();
for (const file of files) {
    const base = "https://ufork.org/lib/" + file;
    const result = assemble(fs.readFileSync(path.join(ufork, "lib", file), "utf8"), base);
    if (result.errors.length > 0) {
        throw new Error(file + ": " + result.errors[0].message);
    }
    const ast = result.ast;
    const out = Object.entries(ast.import).map(([name, src]) => "import " + name + " " + new URL(src, base).href);
    Object.entries(ast.define).forEach(function ([name, v]) {
        out.push(name + ":");
        code(v, "    ", out);
    });
    out.push(...ast.export.map((name) => "export " + name));
    const target = path.join(output, file.replace(/\.asm$/, ".quads"));
    fs.mkdirSync(path.dirname(target), {recursive: true});
    fs.writeFileSync(target, out.join("\n") + "\n");
}
console.log(files.length + " modules");
