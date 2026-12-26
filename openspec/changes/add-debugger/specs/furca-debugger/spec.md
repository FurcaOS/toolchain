## ADDED Requirements

### Requirement: Command line
`furca-debug [OPTIONS] FILE...` SHALL load the files as `furca-emu run` does, stop before the first statement, and read commands from standard input or, with `--commands FILE`, from a file. It SHALL accept the options of `furca-emu` that decide how a program runs. Wrong options SHALL end with exit status 64, a file that cannot be loaded with 1. After `quit` or the last command, the exit status SHALL be 0.

A file without debug information SHALL load with a warning. Stops at aborts and at functions with symbols SHALL still work there.

#### Scenario: Script of commands
- **WHEN** a file with the commands `break hello.furca:5`, `continue`, `print name` and `quit` is given with `--commands`
- **THEN** the debugger runs them in this order, prints the stop and the value, and ends with status 0

#### Scenario: Release build
- **WHEN** the file is a release build
- **THEN** the debugger says that it has no debug information and to build with the profile `debug`

### Requirement: Unchanged behavior of programs
A program SHALL print the same and use the same number of instructions under the debugger as in `furca-emu` with the same options, as long as `--deterministic` is given. Showing values SHALL NOT change the program or its quotas.

#### Scenario: Run without stops
- **WHEN** an example runs to its end under the debugger and in `furca-emu`, both with `--deterministic`
- **THEN** output and number of instructions are equal

### Requirement: Breakpoints
The debugger SHALL stop before the first instruction of a statement on a line that has a breakpoint, and at the first statement of a function, method or handler that is named. A line without a statement SHALL move the breakpoint to the next line with one in the same body. A breakpoint SHALL accept a hit count and a condition. Breakpoints SHALL be possible while the program runs.

A breakpoint in a file whose text differs from the one that was compiled SHALL NOT be verified, and the message SHALL say that the file has changed.

#### Scenario: Comment line
- **WHEN** a breakpoint is set on a comment above a statement
- **THEN** it moves to the statement, and the answer names the new line

#### Scenario: Handler by name
- **WHEN** a breakpoint is set on `Counter.increment`
- **THEN** the program stops at the first statement of this handler, for every actor of that kind

#### Scenario: Changed file
- **WHEN** the source was edited after the build
- **THEN** the breakpoint is reported as not verified, with the reason

### Requirement: Conditions
A breakpoint with a condition SHALL stop only when the condition is truthy as Furca defines it. The hit count SHALL count only hits whose condition is truthy. A condition with a syntax error SHALL be reported when the breakpoint is set. A condition that cannot be evaluated SHALL stop the program and show the reason.

#### Scenario: Condition
- **WHEN** a breakpoint in a loop over 1 to 10 has the condition `n % 4 == 0`
- **THEN** the program stops for 4 and 8 only

#### Scenario: Condition and hit count
- **WHEN** the same breakpoint also has the hit count 2
- **THEN** the program stops for 8 only

#### Scenario: Unknown name
- **WHEN** the condition names a variable that does not exist at this line
- **THEN** the program stops there, and the message names the variable

### Requirement: Log points
A log point SHALL print its text and let the program go on. Expressions in braces SHALL be replaced by their values. An expression that cannot be evaluated SHALL be replaced by its error. Conditions and hit counts SHALL apply as for breakpoints. The text SHALL be apart from the output of the program.

#### Scenario: Text with a value
- **WHEN** a line with the log point `count is {count}` runs with `count` 1 and 2
- **THEN** the debugger prints `count is 1` and `count is 2`, and the program does not stop

### Requirement: Stopping at aborts
Unless switched off, the debugger SHALL stop when a transaction aborts, before its effects are discarded. It SHALL show the reason and, for a generated abort, what failed and its position. Variables, message and actor SHALL be readable at this stop.

#### Scenario: Failed assertion
- **WHEN** `assert count <= limit` fails
- **THEN** the debugger stops, shows `#assert`, `count <= limit` and the line, and `print count` gives the value

#### Scenario: Own reason
- **WHEN** a handler runs `abort #refused`
- **THEN** the debugger stops at this statement and shows `#refused`

### Requirement: Stepping
The debugger SHALL step over, into and out of calls, from statement to statement within one event, while other events go on. A step over an `await` that succeeds SHALL stop at the first statement that follows it. A step at the end of an event SHALL let the program go on. A breakpoint or an abort in any event SHALL end a step.

#### Scenario: Two events at once
- **WHEN** two actors handle events at the same time and the user steps over in one of them
- **THEN** the next stop is in the same event

#### Scenario: Await
- **WHEN** the user steps over `let answer = await ask(1)`
- **THEN** the debugger stops at the next statement of the same handler, and `answer` has its value

#### Scenario: Recursion
- **WHEN** the user steps over a line that calls the current function again
- **THEN** the debugger stops in the same call, not in the inner one

### Requirement: Backtraces and variables
For a stopped event, the debugger SHALL show the frames from the current function to the handler, with names and positions, and for each frame the variables that exist at its position. A continuation SHALL show the handler to which it belongs. Hidden variables SHALL be shown only on request.

#### Scenario: Calls in a handler
- **WHEN** the program stops in a function that a method called, which a handler called
- **THEN** the backtrace has three frames, each with its line and its variables

#### Scenario: Variable that does not exist yet
- **WHEN** the program stops before the statement that declares `total`
- **THEN** `total` is not among the variables

### Requirement: Values
The debugger SHALL show values in the notation of Furca: records and enum cases with their names and fields, texts, lists, tuples, dicts, atoms and actors by their kind, and messages by the name of their selector. Values with parts SHALL be unfoldable. A value that does not fit its declared type SHALL be shown raw. Long and cyclic values SHALL be cut.

Expressions SHALL consist of names with fields, positions and indexes, literals, lists, tuples, constructors, arithmetic and comparisons of numbers, comparisons of contents, and logical operators. Function calls and other operators on records SHALL be refused with a message. Evaluating SHALL run no code of the program.

#### Scenario: Record in a list
- **WHEN** the user prints `items[0].price`
- **THEN** the debugger shows the value of this field

#### Scenario: Function call
- **WHEN** the user prints `length(items)`
- **THEN** the debugger refuses it and points to the evaluation of a line

#### Scenario: Message
- **WHEN** the program stops in `on increment(by: Fixnum)` with the message for 2
- **THEN** the message is shown as `increment(by: 2)`

#### Scenario: Cyclic value
- **WHEN** a value contains itself
- **THEN** the debugger shows a cut value and stays responsive

### Requirement: Changing values
While the program is stopped, the debugger SHALL give local variables, arguments, parts of the message and fields of the actor a new value, also a single field or element of them. The program SHALL go on with the new value. Other variables, events and actors that hold the old value SHALL keep it.

The debugger SHALL refuse, with the reason, a value of another type, a capability that is not taken from a variable, a constant, and any change at an abort. A refused change SHALL leave the program as it was. Changing a value SHALL cost the program no quota.

#### Scenario: Local variable
- **WHEN** the user sets `count` to 5 before the statement `total = total + count`
- **THEN** the program adds 5

#### Scenario: Shared record
- **WHEN** `a` and `b` hold the same record and the user sets `a.x` to 5
- **THEN** `a.x` is 5, and `b.x` has its old value

#### Scenario: Field of an actor
- **WHEN** the user sets the field `limit` in a handler
- **THEN** this handler and the later events of the actor use the new value

#### Scenario: Wrong type
- **WHEN** the user sets a variable of the type `Fixnum` to `"five"`
- **THEN** the debugger refuses it and names both types

#### Scenario: Forged capability
- **WHEN** the user sets a variable that holds an actor to a number
- **THEN** the debugger refuses it

### Requirement: Evaluating a line of Furca
With a Furca compiler at hand, the debugger SHALL run an expression or statement of Furca that the user enters, as if it stood at the place of the stopped frame. The line SHALL have access to the variables of the frame and to all declarations and imports of the module, private ones included, and SHALL work with the functions and types of the running program. The debugger SHALL show its value. Assignments to variables and fields SHALL hold after the line.

Messages and actors that the line sends or creates SHALL belong to the transaction of the stopped event. Other events SHALL stand still meanwhile. The line SHALL cost the program no quota, and SHALL end after a limit of instructions or when the user pauses.

When the line has errors, the debugger SHALL show the messages of the compiler with positions in the line. When it aborts or reaches the limit, the debugger SHALL show the reason and restore the event as it was before.

`await`, `become`, `return` and calls of functions that assign fields of the actor SHALL be refused with the reason. Only what the user enters for evaluation SHALL run; hovers, watches, conditions and log points SHALL NOT run code of the program.

#### Scenario: Call of a private function
- **WHEN** the user enters `area(shape) * 2`, and `area` is a private function of the module
- **THEN** the debugger shows the value that the program would calculate

#### Scenario: Assignment
- **WHEN** the user enters `total = sum(items)`
- **THEN** the program goes on with the new value of `total`

#### Scenario: Message
- **WHEN** the user enters `send 7 to debug` and lets the handler finish
- **THEN** the message arrives after the handler has committed

#### Scenario: Type error
- **WHEN** the user enters `count + "a"`
- **THEN** the debugger shows the message of the compiler and marks the place in this line

#### Scenario: Line that aborts
- **WHEN** the user enters a call that fails an assertion after it has sent a message
- **THEN** the debugger shows the reason, the message is not sent, and the program goes on as without the line

#### Scenario: Endless loop
- **WHEN** the user enters `while true { }`
- **THEN** the debugger ends it, says why, and the program can go on

#### Scenario: No compiler
- **WHEN** no compiler is set and the user enters a function call
- **THEN** the debugger refuses it and names the setting

### Requirement: Actors and waiting events
On request, the debugger SHALL list the actors with their kind and fields, and the events that wait. This SHALL also work while no event is in progress.

#### Scenario: Idle machine
- **WHEN** the program waits for a timer and the user pauses it
- **THEN** the debugger stops at once and can list the actors

### Requirement: Debug Adapter Protocol
With `--dap`, the debugger SHALL speak the Debug Adapter Protocol on standard input and output; with `--port N` in addition, on that port of the local host only, for one session. Its capabilities SHALL name what it supports, and it SHALL refuse other requests with a message. The program's output SHALL be sent as events and never mix with the protocol. Damaged messages SHALL NOT crash the debugger.

#### Scenario: Session
- **WHEN** a client sends `initialize`, `launch`, a breakpoint and `configurationDone`
- **THEN** it receives `initialized`, then `stopped` with the reason `breakpoint`, and can ask for threads, frames, scopes and variables

#### Scenario: Pause
- **WHEN** a client sends `pause` during a long computation
- **THEN** it receives `stopped` with the reason `pause` within half a second

#### Scenario: End of the program
- **WHEN** the machine becomes idle and no device has work left
- **THEN** the client receives `exited` and `terminated`

#### Scenario: Client disappears
- **WHEN** the client closes the connection
- **THEN** the debugger ends, and the program with it

#### Scenario: Source that is not there
- **WHEN** the source file of a frame does not exist on this computer
- **THEN** the client can request its text, which comes from the image

### Requirement: Speed
Without stops, a program under the debugger SHALL take at most three times as long as in `furca-emu` with the interpreter. `furca-emu` SHALL NOT become slower.

#### Scenario: Measured
- **WHEN** the Fibonacci benchmark runs in both
- **THEN** the ratio is at most 3
