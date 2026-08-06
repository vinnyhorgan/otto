# the .otto cart format

revision 1 — 2026-08-06

`.otto` is otto's native cartridge container: what the forge exports and what
the community shares. It wraps the raw cart image with compression, integrity
checking, and metadata, while staying trivially simple to parse. Plain `.pce`
and `.sgx` images load forever; `.otto` is the format with a label on it.

## Layout

All integers are little-endian.

| offset | size | contents                      |
|-------:|-----:|-------------------------------|
| 0      | 4    | magic `"OTTO"`                |
| 4      | 1    | format version (`1`)          |
| 5      | 1    | reserved (`0`)                |
| 6      | …    | chunks, back to back, to EOF  |

Each chunk:

| offset | size | contents                  |
|-------:|-----:|---------------------------|
| 0      | 4    | chunk type (ASCII)        |
| 4      | 4    | payload length `u32`      |
| 8      | len  | payload                   |

Readers **must skip unknown chunk types** — that is the forward-compatibility
rule. New chunk types may be added without a version bump; the version byte
only changes if parsing itself changes.

## Chunk types

### `ROM ` (required)

| offset | size | contents                                   |
|-------:|-----:|--------------------------------------------|
| 0      | 4    | uncompressed ROM size `u32`                |
| 4      | 4    | CRC-32 of the uncompressed ROM (IEEE/zlib) |
| 8      | …    | ROM image, raw deflate (`deflate-raw`)     |

The decompressed payload is **exactly the cart image the console sees**: a raw
HuCard-layout ROM, and for otto carts one carrying the MCGenjin hardware
header at `0x1FD0` (which declares ROM size and on-cart RAM to the machine —
see SPEC.md). Loaders must verify both the size and the CRC.

Deflate was chosen because it is free on every side: zlib is already linked
into the console core, and browsers decode it natively via
`DecompressionStream('deflate-raw')`. No compression library ships anywhere.

### `META` (optional)

UTF-8 JSON object. Recognized keys, all optional, all strings:

- `title` — display name, shown by the console while running
- `author`
- `description`

Unknown keys are preserved-if-rewritten, ignored otherwise. In the forge,
metadata is written as `;otto` comment lines in the source:

```
;otto title: my game
;otto author: me
```

### Planned

- `LABL` — cart label art, for the console's library/gallery UI.

Chunk types are frozen only once they ship in a tagged spec revision; until
then this document is the source of truth.
