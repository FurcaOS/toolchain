; A module for the tests of compile/furca-assemble.
.import
    std: "../std.asm"
two:
    ref 2
sink_beh:
    ref std.sink_beh
start:
    push two
    debug
    ref std.commit
.export
    two
    sink_beh
    start
