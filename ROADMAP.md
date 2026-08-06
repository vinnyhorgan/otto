# the otto roadmap

otto grows in deliberate phases: **capability first, personality second.**
every phase ships inside the same single file, verified against the golden
suite and the native↔wasm determinism oracle before it lands.

## done

- **the machine** — cycle-accurate always-SuperGrafx console (mednafen pce
  core, vendored untouched), 60fps in the browser, save states, BRAM,
  bit-identical native↔wasm
- **the cart** — one fixed format: a raw ROM image up to 4 MB, no header,
  with saving done by the machine's built-in 2 KB battery RAM (shared by every
  cart, as on the PC Engine); `.otto` container format with compression,
  checksums, metadata (FORMAT.md)
- **the forge** — built-in pceas assembler + the otto asm library (including
  the full ZX0 compression loop), CodeMirror editor with hand-written
  HuC6280 highlighting, one-click `.otto` export
- **the eyes** — full debugger: pause, instruction step, step-over, frame
  step with live input, registers, disassembly, memory spaces, palette and
  VRAM tile visualizers, decoded sprite table, PC breakpoints and
  read/write/VRAM watchpoints
- **examples** — `save.asm` (battery-backed saving), `playground.asm`
  (sprites, input, PSG); both are golden-hashed by the suite on every push

## now

1. **editor intelligence** — opcode/directive/label autocomplete, inline
   error underlines from pceas diagnostics, click-to-jump on error lines
2. **multi-file projects** — includes and binary/PNG assets in the forge,
   the ZX0 asset build step, project storage, zip import/export. the gate
   between playground programs and real games
3. **raise the assembler's 1 MB ceiling** — the machine takes 4 MB carts, the
   forge cannot make them. pceas defaults `rom_limit` to 1 MB and its `--sf2`
   flag lifts it, but `--sf2` also lets `.proc` relocation place code past
   `max_bank`, which fails assembly outright for any program over two banks.
   needs a real fix, not the flag

## next

4. **the sound** — the music pipeline: Furnace tracker → VGM → compact
   ZX0-compressed stream + a vsync-driven player in the otto library
5. **eyes v3** — BAT/tilemap view, VDC register inspector, step-out
6. **library curation** — after enough real programs are written: reshape
   the asm library into otto's own named, documented standard library

## later

7. **the personality** — otto's visual identity: the page, the boot
   experience, cart labels in a gallery, the feel. deliberately last, so it
   wraps a finished machine
8. **the paint & the tracker** — in-browser asset editors, replacing the
   external-tool pipeline for those who want to never leave the page
9. **community** — otto cart developer documentation, example gallery,
   homebrew outreach

## standing notes

- cartridge-only forever; one configuration, one community (SPEC.md)
- no new runtime dependencies anticipated: CodeMirror stays the only JS
  library; the wasm side is frozen at mednafen + pceas + zlib
- parked: otto.cpp code-style pass, Firefox real-hardware performance check,
  SGX-exclusive ROMs for suite coverage
