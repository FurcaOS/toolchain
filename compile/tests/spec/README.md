# Fixtures

The Furca examples of the specifications, copied byte for byte. The paths
follow the module paths (`examples.fib` is `examples/fib.furca`), so that
tests of the import search can use them as they are.

| File | Module | Source |
|---|---|---|
| `examples/fib.furca` | `examples.fib` | grammar §8.1 |
| `examples/storage_cell.furca` | `examples.storage_cell` | grammar §8.2 |
| `examples/program.furca` | `examples.program` | grammar §8.3 |
| `examples/shapes.furca` | `examples.shapes` | grammar §8.4 |
| `examples/counter.furca` | `examples.counter` | grammar §8.5 |
| `examples/tests.furca` | `examples.tests` | grammar §8.6 |
| `examples/blinker.furca` | `examples.blinker` | grammar §8.7 |
| `std/build.furca` | `std.build` | grammar §8.8, first block |
| `package.furca` | `package` | grammar §8.8, second block |
| `examples/hello.furca` | `examples.hello` | object format §10.1 |

Do not edit a fixture alone: change the specification and copy the example
again. Golden tests (object format §10.2 to §10.4) depend on the exact text
of `examples/hello.furca`, including its code-point positions.
