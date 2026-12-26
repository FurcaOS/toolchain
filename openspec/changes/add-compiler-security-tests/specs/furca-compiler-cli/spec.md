## ADDED Requirements

### Requirement: Limited diagnostics
The tool SHALL print at most 100 errors for a module, followed by a line with the number of errors that it left out. It SHALL show at most 200 columns of a source line, around the position of the error.

#### Scenario: Many errors
- **WHEN** a module of 20,000 random bytes is compiled
- **THEN** the tool prints 100 errors and the number of the others, and exits with status 1

#### Scenario: Long line
- **WHEN** an error lies in a line of 100,000 characters
- **THEN** the tool shows the part of the line around the error, with the caret below it

#### Scenario: Few errors
- **WHEN** a module has 100 errors or fewer, in lines of at most 200 columns
- **THEN** the output is as before

### Requirement: Untrusted sources
The compiler SHALL end for every source text, with an object or with diagnostics, unless a limit on instructions or memory that the caller sets ends it before. `compile/README.md` SHALL describe how to set these limits and what the compiler may read and write.

#### Scenario: Caller's limit
- **WHEN** a caller sets a limit on instructions that a large module exceeds
- **THEN** the compile ends with a status other than 0 and 1, and the output directory holds no object

### Requirement: Cost of large sources
The instructions and the memory that a compile needs SHALL grow about in proportion to the size of the source. When a source exceeds a limit of the target or of the object format, the tool SHALL report an error and write no object.

#### Scenario: Large module
- **WHEN** a valid module of 1 MB is compiled without any option on limits
- **THEN** the tool writes its object and exits with status 0

#### Scenario: Limit of the format
- **WHEN** a module has more entries than a field of the object format can hold
- **THEN** the tool reports the limit as an error and exits with status 1
