## MODIFIED Requirements

### Requirement: No debug information yet
Objects written by the Swift compiler SHALL contain no DWARF sections; its debug builds SHALL differ from release builds only in their local symbols and the profile in the module note. The Furca compiler writes DWARF into debug objects (`furca-dwarf-emission`), and with `--no-dwarf` writes the same objects as the Swift compiler.

#### Scenario: Debug build
- **WHEN** a module is compiled by the Swift compiler for the debug profile
- **THEN** the object has local symbols for private declarations, the module note says debug, and there is no `.debug_*` section

#### Scenario: Debug build of the Furca compiler without DWARF
- **WHEN** the same module is compiled by the Furca compiler for the debug profile with `--no-dwarf`
- **THEN** the object is byte-identical to the Swift compiler's
