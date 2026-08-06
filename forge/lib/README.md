# the otto assembly library

every `.asm` and `.inc` file here is **byte-identical to upstream**
[jbrandwood/huc](https://github.com/jbrandwood/huc) and must stay that way.
this file exists because the includes have dependencies on each other that
nothing else writes down, and the errors you get for missing one do not point
at the cause.

`PCE_INCLUDE` is `/lib` inside the forge, so `include "vdc.asm"` just works.

## what needs what

| file | needs first | notes |
|---|---|---|
| `bare-startup.asm` | — | but *your* program must define `bare_main` and the startup calls `read_joypads`, so pair it with `joypad.asm` |
| `common.asm` | — | bank/MPR helpers. almost everything else wants it |
| `joypad.asm` | — | |
| `math.asm`, `fastmath.asm` | — | |
| `crc16.asm`, `crc32.asm` | — | **not** Boost-licensed — Paul Guertin's, from [6502.org](http://6502.org/source/integers/crc.htm) |
| `font.asm` | — | pulls in what it needs itself |
| `vdc.asm` | — | pulls in `vce.asm` itself |
| `vce.asm` | `common.asm` | does *not* self-include it, unlike `vdc.asm` |
| `unpack-zx0.asm` | `common.asm` | the ZX0 decompressor. pairs with pceas's built-in `.outzx0` |
| `tty.asm` | `common.asm`, `vdc.asm`, **and four constants** | see below |

## tty.asm

`tty.asm` needs `BAT_LINE`, `BAT_SIZE`, `CHR_ZERO` and `CHR_0x20` defined
*before* the include. leave any of them out and the first thing you see is:

```
Error: Divide by zero!
```

on a line with no division in it — the deliberate `.fail "What value does
BAT_LINE have???"` further down never gets the chance to fire. it is not your
arithmetic. it is a missing constant.

`examples/playground.asm` shows a working set.
