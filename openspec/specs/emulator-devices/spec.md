# emulator-devices Specification

## Purpose

The device model of the emulator and its core devices (debug, clock, timer, I/O, blob, random), device grants and deterministic mode, as emulator design §9 describes.

## Requirements

### Requirement: Device model
A device SHALL be an actor in reserved RAM whose code is the fixnum of its key, as in uFork's `core.rs`; an event to it SHALL call the device's handler on the host instead of running code. A handler SHALL answer by sending messages through its context, or record host work, which the run loop collects and turns into events. Devices SHALL be installed by key before a program is loaded.

#### Scenario: Message to a device
- **WHEN** a program sends a message to the debug device's capability
- **THEN** the debug device's handler runs with that message, and no instruction is executed for the event

### Requirement: Device grants
The boot message of a program SHALL be a dictionary from device key to capability that holds exactly the devices that its `NT_FURCA_DEVICES` note lists, and loading SHALL fail if one of them is not installed. With `--grant-all`, the dictionary SHALL hold every installed device instead.

#### Scenario: Only listed devices
- **WHEN** a program lists the keys 0 and 1 and the devices 0 to 5 are installed
- **THEN** its boot message has entries for the keys 0 and 1 only

#### Scenario: Device not installed
- **WHEN** a program lists the key 11, the host device, which is not installed
- **THEN** loading fails with a `LoadError` naming the key

### Requirement: Debug device
The debug device, key 0, SHALL print each message it receives on standard error as one line, decoded: fixnums with their sign, such as `+42` and `-3`, atoms by name, such as `#hello`, the constants by their names `#?`, `#nil`, `#t`, `#f`, pairs as lists, and other quads, actors and capabilities by their address.

#### Scenario: Atom
- **WHEN** a program sends `#hello` to the debug device
- **THEN** standard error shows the line `#hello`

#### Scenario: List of fixnums
- **WHEN** a program sends the list of +1, +2 and +3
- **THEN** standard error shows the line `(+1 +2 +3)`

### Requirement: Clock device
The clock device, key 1, SHALL answer with the microseconds since the start of the run as a fixnum, monotonic, as uFork's `clock_dev.md` specifies.

#### Scenario: Monotonic time
- **WHEN** a program reads the clock twice
- **THEN** the second value is not smaller than the first

### Requirement: Timer device
The timer device, key 2, SHALL implement the delayed-message request and the requestor interface with cancellation of uFork's `timer_dev.md`, and the run loop SHALL wait for the next deadline instead of returning while a timer is pending.

#### Scenario: Delayed message
- **WHEN** a program asks for a message in 50 milliseconds
- **THEN** the message arrives no earlier than 50 milliseconds after the request, and the run loop does not return before it

#### Scenario: Cancelled timer
- **WHEN** a program cancels a timer request before its deadline
- **THEN** the message never arrives, and the run loop returns once nothing else is pending

### Requirement: I/O device
The I/O device, key 3, SHALL implement the requestor for reading and writing code points on standard input and output of uFork's `io_dev.md`, and SHALL read standard input without blocking the run loop.

#### Scenario: Echo
- **WHEN** a program that echoes its input runs with `abc` on standard input
- **THEN** standard output shows `abc`

### Requirement: Blob device
The blob device, key 4, SHALL implement uFork's `blob_dev.md`: byte arrays held on the host and handed to programs as proxies, freed when the collector drops the proxy.

#### Scenario: Read back a byte
- **WHEN** a program allocates a blob of 4 bytes, writes 7 at index 2 and reads index 2
- **THEN** it receives +7

### Requirement: Random device
The random device, key 5, SHALL implement uFork's `random_dev.md` with the host's secure random source.

#### Scenario: Value in range
- **WHEN** a program asks for a random fixnum between +1 and +6
- **THEN** it receives a fixnum from +1 to +6

### Requirement: Deterministic mode
In deterministic mode, the clock SHALL be virtual, advancing by 1 microsecond per executed instruction and jumping to the next timer deadline when the machine is idle, the random device SHALL use a generator seeded with the configured seed, and the I/O device SHALL read standard input completely before the run starts, so that two runs with the same files, input and seed produce the same output and exit status.

#### Scenario: Reproducible timer run
- **WHEN** a program that waits on a timer and prints the clock runs twice in deterministic mode with the seed 7
- **THEN** both runs print the same output

#### Scenario: Seeded random
- **WHEN** a program prints ten random fixnums in two deterministic runs with the seed 7, and in one with the seed 8
- **THEN** the first two runs print the same numbers and the third prints different ones
