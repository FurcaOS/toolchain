## ADDED Requirements

### Requirement: File-system device
`furca-emu` SHALL offer uFork's file-system device (`fs_dev.md`, key 103) as a dynamic device behind the host device slot (key 11). Its interface SHALL be a requestor:
- metadata requests `fs_meta,path`, which give a dictionary with `fs_size`, or `#?` for a missing file;
- file requests `fs_file,path,create`, which give a file actor;
- on a file actor: read requests with a size, which give a blob or `#nil` at the end; write requests with a blob; truncate requests `#nil`; seek requests `origin,offset`.

Paths SHALL be blobs of UTF-8. The device SHALL resolve a path against the first `--fs` directory and SHALL refuse every path that leaves all `--fs` directories, `..` and symbolic links included. A file actor SHALL fail a request that arrives while one is in progress. It SHALL release its host file when it is collected.

#### Scenario: Read a file
- **WHEN** a program granted the device opens `in/a.o` with `create` `#f` and reads 4096 bytes
- **THEN** it gets a blob with the first 4096 bytes of `in/a.o` below the `--fs` directory

#### Scenario: Escape refused
- **WHEN** a program asks for `../secret`
- **THEN** the request fails with an error, and no file outside the `--fs` directories is opened

#### Scenario: Write and size
- **WHEN** a program creates `out.elf`, writes a blob of 100 bytes and asks for its metadata
- **THEN** `fs_size` is 100

## MODIFIED Requirements

### Requirement: Device grants
The boot message of a program SHALL be a dictionary from device key to capability that holds exactly the devices that its `NT_FURCA_DEVICES` note lists, and loading SHALL fail if one of them is not installed. A dynamic device served through the host device slot, such as the file-system device with key 103, SHALL count as installed when the host slot serves it, and its entry SHALL be a proxy of the host device. With `--grant-all`, the dictionary SHALL hold every installed device instead.

#### Scenario: Only listed devices
- **WHEN** a program lists the keys 0 and 1 and the devices 0 to 5 are installed
- **THEN** its boot message has entries for the keys 0 and 1 only

#### Scenario: Device not installed
- **WHEN** a program lists the key 11, the host device, which is not installed
- **THEN** loading fails with a `LoadError` naming the key

#### Scenario: Dynamic device granted
- **WHEN** a program lists the key 103 and `furca-emu` runs with `--fs build`
- **THEN** its boot message has an entry for the key 103 whose capability is a proxy of the host device, and requests to it reach the file-system device
