# the otto machine specification

**revision 1 — forged 2026-08-05**

otto is an idealized 8-bit fantasy console: the ultimate configuration of the
PC Engine family, assembled into the one machine NEC never shipped. every
component below is real, shipped hardware from the family (1987–1994) — otto's
job is to be all of it, at once, in one machine, forever.

there is exactly **one otto configuration**. no models, no add-ons, no
variants. software uses the subset it needs.

## cpu

- **HuC6280** — 65C02-derived 8-bit CPU with block-transfer instructions,
  integrated MMU, timer, and interrupt controller
- 7.16 MHz (high-speed mode) / 1.79 MHz (low-speed mode), switchable at runtime
- 21-bit physical address space via 8 × 8 KB banking registers (MPR0–7)
- master clock: 21.477270 MHz (everything below derives from it)

## memory

- **32 KB work RAM** (linear, banks $F8–$FB)
- **2 KB battery-backed save RAM** (BRAM, bank $F7, `HUBM` format) — built
  into the machine, always present, shared by every cartridge. saves live in
  the console the way they did on the PC Engine: one file cabinet, every game
  writing into it. map bank $F7 and it is just memory; the first 8 bytes are
  the system signature, your data goes after them

## video

- **two HuC6270A VDCs**, 64 KB VRAM each (**128 KB total**)
- **HuC6202 VPC** priority controller compositing both VDCs with window and
  priority control
- **HuC6260 VCE** color encoder: 512-color master palette (9-bit RGB),
  32 subpalettes × 16 colors (16 background + 16 sprite)
- per VDC: 1 background tilemap layer + 64 sprites (up to 32×64 px each);
  machine total: 2 background layers + 128 sprites
- horizontal resolutions 256 / 341 / 512 (dot clock switchable **mid-frame**),
  ~240 visible scanlines, ~59.83 Hz (263-line frame)

## audio

- **PSG (HuC6280A revision)**: 6 wavetable channels — 32-sample × 5-bit
  programmable waveforms, per-channel frequency + volume, stereo panning
- channels 5–6 switchable to noise; channels 1–2 support frequency-modulation
  (LFO) pairing; direct-DA sample output per channel

## input

- **5 controller ports** (multitap built in)
- standard controller: the 6-button pad — d-pad + **I II III IV V VI** +
  Select + Run, with a 2/6-button compatibility switch for legacy software
- mouse supported

## cartridge — the otto cart

an otto cart is a **raw HuCard ROM image, 8 KB to 4 MB**. that is the whole
format. no header, no magic number, no declared hardware, no options — the
cartridge is ROM and nothing else, and every otto cart is the same kind of
thing as every other.

- **up to 1 MB** maps straight into the address space, no banking
- **above 1 MB** the cartridge uses the standard SF2 bank register at $1FF0,
  the same mapper Street Fighter II′ shipped on — 512 KB banks paged into the
  upper window, up to the 4 MB ceiling
- **carts do not save.** saving is the machine's job (see *memory*), so a save
  belongs to the player, not to the cartridge

the 4 MB ceiling is a deliberate constraint, not a hardware limit: it is
bigger than chrono trigger and small enough that the whole cartridge is a
thing you can hold in your head.

legacy cartridges are first-class citizens: every commercial HuCard, the
SF2′ 2.5 MB mapper, Populous-style cart RAM, and SuperGrafx cards all load
and run.

## compatibility statement

otto runs the entire PC Engine / TurboGrafx-16 HuCard library and the
complete SuperGrafx library. the emulation core is unmodified mednafen
(accuracy-focused `pce` module); the machine is always in SuperGrafx
configuration — base-PCE software runs on it exactly as it did on real
SuperGrafx hardware.

## what otto is not

deliberately absent, forever or for now:

- **no CD-ROM** (forever) — one media format, one way of doing things.
  otto carts carry what discs used to.
- **no region locks, no revisions, no peripherals-you-had-to-buy** — the
  machine is complete as specified.
- **memory base 128** (deferred) — may return in a future revision if
  on-cart nonvolatile RAM proves insufficient.

## philosophy

constraints are the canvas. 4 MB is bigger than chrono trigger and smaller
than infinity; 6 buttons are enough for a fighting game and two are enough
for a masterpiece; the PSG is the voice of the machine. otto idealizes the
PC Engine family by *completing* it, not by inflating it.
