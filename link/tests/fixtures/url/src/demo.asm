; A procedure, and a demo that needs a module without an object.

.import
    secret: "./secret.asm"

triple:                 ; ( n -- 3n )
    roll -2             ; k n
    push 3              ; k n 3
    alu mul             ; k 3n
    roll 2              ; 3n k
    return

boot:                   ; _ <- {caps}
    push secret.secret  ; secret
    msg 0               ; secret {caps}
    push 0              ; secret {caps} 0
    dict get            ; secret debug_dev
    actor send          ; --
    end commit

return:
    jump

.export
    triple
    boot
