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

wasm builds need emscripten; the editor bundle is committed, so node is only
needed to rebuild it. `./test.sh` runs the regression suite: it assembles the
programs in [examples/](examples/) with otto's own assembler and checks their
framebuffer hashes (no ROMs needed — this tier runs in CI), then does the same
for any commercial HuCards you have in `roms/`. the plan lives in
[ROADMAP.md](ROADMAP.md).

## license

otto is licensed under the GNU GPL v2 ([LICENSE](LICENSE)), as is the
mednafen core it builds on ([core/COPYING](core/COPYING)). vendored
components keep their own compatible licenses in their directories: the
otto asm library is Boost 1.0, pceas carries its historical license, salvador
is zlib/CC0, libpng and zlib their own, and CodeMirror is MIT.
