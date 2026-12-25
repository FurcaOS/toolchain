## MODIFIED Requirements

### Requirement: Blob device
The blob device, key 4, SHALL implement uFork's `blob_dev.md`: byte arrays held on the host and handed to programs as proxies, freed when the collector drops the proxy. A source request at or past the end of a blob SHALL be answered with an empty part of length 0, as uFork's JavaScript device does, and not with an error.

#### Scenario: Read back a byte
- **WHEN** a program allocates a blob of 4 bytes, writes 7 at index 2 and reads index 2
- **THEN** it receives +7

#### Scenario: Source at the end
- **WHEN** a program sends a source request with the base 4 to a blob of 4 bytes
- **THEN** the reply has the length 0
