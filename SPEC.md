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
  into the machine, present for every otto cart, shared by all of them. saves
  live in the console the way they did on the PC Engine: one file cabinet,
  every game writing into it. map bank $F7 and it is just memory. the first
  16 bytes belong to the system — `HUBM` plus the cabinet's own header — so
  start your data at $10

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

- **one controller port.** otto is a single-player machine today. the core
  has the PC Engine's multitap and mouse behind it, but otto wires neither,
  and a spec should describe the machine that exists
- standard controller: the 6-button pad — d-pad + **I II III IV V VI** +
  Select + Run, with a 2/6-button compatibility switch for legacy software

## cartridge — the otto cart

an otto cart is a **raw HuCard ROM image, 8 KB to 4 MB**. that is the whole
format. you write no header and declare no hardware — the cartridge is ROM
and nothing else, and every otto cart is the same kind of thing as every
other.

- **up to 1 MB** maps straight into the address space, no banking. 384 KB and
  512 KB images use the mirrored bank layouts those HuCards shipped with
- **2 MB and above** uses the standard SF2 bank register at $1FF0, the same
  mapper Street Fighter II′ shipped on — 512 KB banks paged into the upper
  window, up to the 4 MB ceiling
- **between 1 MB and 2 MB nothing loads.** the bank register only comes online
  at 2 MB, so a cart in that gap could never reach its own upper half. otto
  refuses it rather than run half a cartridge. the same goes for the sliver
  between 2.5 MB and 3 MB, which the loader would quietly truncate
- **carts do not save.** saving is the machine's job (see *memory*), so a save
  belongs to the player, not to the cartridge

two pieces of legacy HuCard behaviour survive in the loader, and you should
know about them even though no otto cart should ever meet them: an image whose
size has bit 9 set is treated as having a 512-byte copier header and is loaded
from offset 512, and the bytes `MCGENJIN` at $1FD0 or `POPULOUS` at $1F26 make
the machine configure itself for those cartridges' hardware.

the 4 MB ceiling is a deliberate constraint, not a hardware limit: it is
bigger than chrono trigger and small enough that the whole cartridge is a
thing you can hold in your head.

one honest caveat: **the built-in assembler tops out at 1 MB today.** the
machine accepts a 4 MB cart and runs it, but the forge cannot yet produce
one — pceas needs its ROM limit raised, and the obvious way to do that
(`--sf2`) breaks any program that uses `.proc` past two banks, so it needs
doing properly rather than quickly. see ROADMAP.md.

legacy cartridges are first-class citizens: commercial HuCards, the SF2′
2.5 MB mapper, Populous-style cart RAM, and SuperGrafx cards all load and
run. carts with their own RAM keep it in their own save slot; the machine's
2 KB cabinet is only ever the machine's.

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
