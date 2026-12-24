; Arithmetic for the linker's tests, with an import of its own.

.import
    dev: "./dev.asm"

twice:                  ; ( n -- 2n )
    roll -2             ; k n
    pick 1              ; k n n
    alu add             ; k 2n
    roll 2              ; 2n k
    return

debug_key:              ; ( -- key )
    push dev.debug_key  ; k key
    roll 2              ; key k
return:
    jump

.export
    twice
    debug_key
