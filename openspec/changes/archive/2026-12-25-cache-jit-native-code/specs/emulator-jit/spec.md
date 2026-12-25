## ADDED Requirements

### Requirement: Cache of native code
When the host gives the machine a cache directory, the machine SHALL look there once, before it compiles its first unit, for native code that an earlier run made, and use it from then on without counting executions first. Without a cache directory, the emulator SHALL neither read nor write files for native code. A run that uses a cache SHALL give the same results as a run with the interpreter alone, as the requirement "Equivalence with the interpreter" says. A problem with the cache SHALL never make a run fail.

#### Scenario: Second run
- **WHEN** a program with a hot loop runs twice with the same empty cache directory
- **THEN** both runs print the same and execute the same numbers of steps and instructions, and the second one compiles fewer units

#### Scenario: Generated programs
- **WHEN** a generated program runs with a cold cache, with a warm cache, and with the interpreter
- **THEN** output, audits, signals, steps, instructions and everything that the reserved RAM reaches are the same, up to addresses

#### Scenario: No cache directory
- **WHEN** a program runs with the JIT compiler and without a cache directory
- **THEN** no file is created or read for native code

### Requirement: Validity of cached code
Cached native code SHALL be used only if it was made by the same build of the emulator, with the same settings for native code, and for exactly the same content of ROM and ranges of loaded files. The content SHALL be compared itself, not only a hash of it. A cache file that is incomplete or damaged SHALL be ignored as a whole. When ROM changes, code from the cache SHALL be dropped like all native code.

#### Scenario: Changed program
- **WHEN** a program is built again with one constant changed and runs with the cache directory of the old one
- **THEN** no unit is loaded, and the output is that of the new program

#### Scenario: Another build of the emulator
- **WHEN** a cache file names another build id
- **THEN** no unit is loaded, and the program runs as without a cache

#### Scenario: Two programs whose files have the same name
- **WHEN** the file with the name for this ROM holds the native code for another ROM
- **THEN** no unit is loaded

#### Scenario: Damaged file
- **WHEN** a cache file is cut off at any length, or any one of its bytes is changed
- **THEN** no unit is loaded, and the program runs as without a cache

#### Scenario: Library loaded later
- **WHEN** a program that started with a warm cache loads a library while it runs
- **THEN** all native code is dropped, the run goes on correctly, and it does not write the cache

### Requirement: Trust in cached code
Native code from a file SHALL be executed only if the cache directory and the file belong to the effective user, neither the group nor others may write to them, no access control list of macOS allows anybody anything on them, and the file is a regular file with one link that was not reached through a symbolic link in the cache directory. The cache SHALL NOT be used when the cache directory lies inside a directory that the program may use through the file-system device, or such a directory inside the cache directory. The file-system device SHALL refuse in every run, also without a cache, to open or create a file whose name is one of a cache file or of its temporary file, whatever the case of its letters. In all these cases the program SHALL run without the cache. Cache files SHALL be created so that only the user can read and write them.

#### Scenario: Directory that others can write
- **WHEN** the cache directory has mode 0777
- **THEN** no file in it is read or written, and the program runs

#### Scenario: File that the group can write
- **WHEN** a valid cache file has mode 0660
- **THEN** no unit is loaded from it

#### Scenario: Symbolic link
- **WHEN** the name of the cache file is a symbolic link to a valid file
- **THEN** no unit is loaded from it

#### Scenario: Within reach of the program
- **WHEN** the cache directory is `/w/cache`, or a symbolic link to it, and the program gets `--fs /w`
- **THEN** no file in the cache directory is read or written as a cache, and the program runs

#### Scenario: Within reach in an earlier run
- **WHEN** a program runs with `--fs /w` and without a cache, and asks for the file `cache/furca-0123456789abcdef.jit`
- **THEN** the file-system device refuses, and no file is created

#### Scenario: Access control list
- **WHEN** the mode of the cache directory is 0700, but an access control list of macOS lets everyone add files
- **THEN** no file in it is read or written, and the program runs

### Requirement: Writing the cache
At the end of a run, the machine SHALL write its native code to the cache if there was none for this ROM, or if the run added at least a configured part to it. A reader SHALL see either the old file or the complete new one, also when several runs write at the same time or one is killed. The machine SHALL NOT write after native code was dropped during the run, or when the code takes more than three quarters of the limit for native code. After writing, it SHALL delete the least recently used cache files beyond 16, and no other files.

#### Scenario: Cache grows over runs
- **WHEN** a program runs with one input and then with another that uses other code
- **THEN** the file holds the units for both, and a third run with either input compiles almost nothing

#### Scenario: Nothing new
- **WHEN** a program runs a third time with the same input
- **THEN** the cache file is not written again

#### Scenario: Runs at the same time
- **WHEN** eight runs of a program start together with an empty cache directory
- **THEN** all give the right output, and one complete cache file and no temporary file is left

#### Scenario: Full disk
- **WHEN** the cache file cannot be written
- **THEN** the exit status and the output of the run are those of a run without a cache, and no partial file is left under the name of a cache file

#### Scenario: Foreign files
- **WHEN** the cache directory holds 20 cache files and a file `notes.txt`, and a run writes a cache file
- **THEN** 16 cache files are left, among them the new one, and `notes.txt` is unchanged

### Requirement: Cost of the cache
On the toolchain benchmark, a warm cache SHALL reduce the CPU time of compiling a small module by at least 20 %. A run that finds no cache file and writes one SHALL take at most 5 % or 20 ms longer than a run without a cache directory, whichever is more.

#### Scenario: Small module
- **WHEN** `emu/tools/bench.sh` compiles `text.furca` and `token.furca` with a warm cache on Apple silicon
- **THEN** each takes at least 20 % less CPU time than without a cache directory

#### Scenario: Cold cache
- **WHEN** the same modules are compiled with an empty cache directory
- **THEN** each takes at most 5 % or 20 ms longer than without a cache directory, whichever is more
