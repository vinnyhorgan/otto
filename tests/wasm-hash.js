// Boots a cart in the WASM console and prints its visible-framebuffer hash,
// in the same format the native harness uses. `./test.sh oracle` runs this
// against every cart the native build already agrees on: the two must match
// bit for bit, or -Oz / -flto / closure changed the emulation.
//
// usage: node tests/wasm-hash.js <rom> <frames>

const { readFileSync } = require('fs');
const { resolve } = require('path');

const romPath = process.argv[2];
const frames = parseInt(process.argv[3] || '600', 10);
if (!romPath) {
  console.error('usage: node tests/wasm-hash.js <rom> <frames>');
  process.exit(2);
}

const factory = require(resolve(__dirname, '..', 'web', 'otto.js'));

(async () => {
  const M = await factory({ print: () => {}, printErr: () => {} });
  const rom = readFileSync(romPath);

  const ptr = M._malloc(rom.length);
  if (!ptr) { console.error('out of memory'); process.exit(1); }
  M.HEAPU8.set(rom, ptr);
  const namePtr = M.stringToNewUTF8('oracle');
  const ok = M._otto_load_rom(ptr, rom.length, 48000, namePtr);
  M._free(namePtr);
  M._free(ptr);
  if (!ok) { console.error('wasm refused ' + romPath); process.exit(1); }

  for (let i = 0; i < frames; i++) {
    M._otto_run_frame(0, 0);
    if (!M._otto_alive()) { console.error('machine died at frame ' + i); process.exit(1); }
  }

  const h = M._otto_visible_hash() >>> 0;
  M._otto_close();
  console.log('fnv1a: ' + h.toString(16).padStart(8, '0'));
})().catch((e) => { console.error(e); process.exit(1); });
