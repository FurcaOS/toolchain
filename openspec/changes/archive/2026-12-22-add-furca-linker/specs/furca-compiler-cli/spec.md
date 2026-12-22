## ADDED Requirements

### Requirement: Link command
The `furca` tool SHALL provide `furca link`, the stage-0 linker. It SHALL read a link request in the format of the Furca linker from the file given as its argument, or from standard input for `-`, and write the image that the request names. It SHALL exit with status 0 on success, 1 for a link error, and 2 for a request it cannot handle.

#### Scenario: Link an image
- **WHEN** the user runs `furca link request.txt` with a request for a static `os` image
- **THEN** the tool writes the image and exits with status 0

#### Scenario: Undefined symbol
- **WHEN** a symbol is undefined
- **THEN** the tool reports it, writes nothing, and exits with status 1
