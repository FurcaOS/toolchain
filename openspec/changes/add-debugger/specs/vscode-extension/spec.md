## ADDED Requirements

### Requirement: Debugging
The extension SHALL offer a debugger of the type `furca` for Furca files. It SHALL allow breakpoints, with conditions and hit counts, and log points in `.furca` files, allow changing values in the variables view and evaluating lines of Furca in the debug console, with the compiler of the extension's settings, and start the program that `furca.debugger.path` names, with `--dap`. A launch configuration SHALL name the ELF file and MAY set the input file, the source folders and the options of the machine. The extension SHALL provide an example configuration.

#### Scenario: Start
- **WHEN** the user starts a configuration of the type `furca` with a debug build
- **THEN** the program runs, and stops at the breakpoints in the editor

#### Scenario: Changing a value
- **WHEN** the user edits a variable in the variables view while the program is stopped
- **THEN** the view shows the new value, and the program goes on with it

#### Scenario: No debugger set
- **WHEN** `furca.debugger.path` is empty or names no program
- **THEN** the extension shows a message that names the setting, and starts nothing

#### Scenario: Untrusted workspace
- **WHEN** the workspace is not trusted
- **THEN** the extension does not start the debugger
