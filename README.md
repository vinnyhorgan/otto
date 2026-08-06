# otto

an idealized 8-bit fantasy console for the browser, born from the ultimate
pc engine.

**live at [vinnyhorgan.github.io/otto](https://vinnyhorgan.github.io/otto/)** —
one html file. the console, the assembler, the editor, the debugger. no
install, no server, no build step between you and the machine.

otto is the PC Engine configuration NEC never shipped: an always-SuperGrafx
machine with the 6-button pad and built-in save memory. one configuration, no
variants, cartridge-only, forever. a cart is a raw ROM image up to 4 MB with
no header — saves belong to the console, not the cartridge. the full machine
is written down in [SPEC.md](SPEC.md).

## what's in the file

- **the machine** — cycle-accurate emulation built on mednafen's pce core,
  running at 60fps with save states and battery saves. drop a `.otto`,
  `.pce` or `.sgx` cart on it.
- **the forge** — a real assembler (pceas) and the otto assembly library,
  in the page. write HuC6280 assembly, press ctrl+enter, your cart boots.
  export it as a [`.otto` cart](FORMAT.md) and hand it to someone.
- **the eyes** — a debugger: freeze the machine, step it one instruction at
  a time, watch registers, memory, VRAM tiles and sprites, set breakpoints
  and watchpoints on the exact write that ruined your evening.

otto is assembly-first. the craft is the point.

## building

vendored code is never modified — `core/` is mednafen 1.32.1 and `forge/` is
pceas and the asm library, both byte-identical to upstream. everything
hand-written is `otto.cpp`, `web/index.html`, and `editor/src/main.js` —
about 2,500 lines in total.

```
./build.sh native    # headless test harness
./build.sh web       # dev build of the console
./build.sh tools     # dev build of the assembler
./build.sh dist      # THE build: one self-contained dist/index.html
```

wasm builds need emscripten. `./build.sh dist` produces one file you can open
straight from disk; the dev page (`web/index.html`) needs an http server, e.g.
`python3 -m http.server -d web`.

`./test.sh` runs the regression suite. it assembles the programs in
[examples/](examples/) with otto's own assembler and checks their framebuffer
hashes — that tier needs no ROMs and runs in CI, but it does need node and
`./build.sh tools` first, since it drives the wasm assembler. then it does the
same for any commercial HuCards you have in `roms/`. `./test.sh carts` runs
only the first tier. the plan lives in [ROADMAP.md](ROADMAP.md).

## license

otto is copyright 2026 Vinny Horgan and licensed under the GNU GPL v2
([LICENSE](LICENSE)), as is the mednafen core it builds on
([core/COPYING](core/COPYING)). it comes with absolutely no warranty.

vendored components keep their own compatible licenses in their directories:

- **mednafen** — GPL v2 or later, vendored byte-for-byte unmodified
- **pceas** (from HuC/MagicKit) — historical freeware terms, which upstream
  itself describes as hard to state exactly; see
  [forge/pceas/LICENSE.huc](forge/pceas/LICENSE.huc)
- **the otto asm library** — Boost 1.0 (John Brandwood), except `crc16.asm`
  and `crc32.asm`, which are Paul Guertin's from 6502.org and carry no
  explicit grant
- **salvador / ZX0** — zlib/CC0, bundling **divsufsort** (MIT, Yuta Mori)
- **CodeMirror** — MIT; the notice ships inside the built bundle
- **zlib**, **libpng**, **trio** — their own permissive licenses
- **emscripten** — MIT / NCSA, supplies the wasm runtime in the built page

the deployed page carries these notices and a written offer for the
corresponding source, as GPL v2 section 3(b) requires.
