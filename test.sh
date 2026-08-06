#!/bin/bash
# Otto regression suite.
#
# Two tiers:
#
#   carts   Assembles every program in examples/ with otto's own assembler,
#           boots each one headless, and compares the visible-framebuffer
#           hash against tests/carts.txt. Needs no ROMs, so it runs on a
#           fresh clone and in CI. This is the tier that guards the core,
#           the assembler, and the otto library together.
#
#   games   Runs every commercial HuCard named in tests/golden.txt (from
#           roms/, gitignored) and compares the same hash. Deeper coverage,
#           but only on a machine that has the ROMs.
#
# A run that verifies NOTHING is a failure, not a success.
#
# usage: ./test.sh              both tiers (games tier skipped if no ROMs)
#        ./test.sh carts        cart tier only
#        ./test.sh bless        regenerate tests/golden.txt from current output
#        ./test.sh bless-carts  regenerate tests/carts.txt from current output

set -e
cd "$(dirname "$0")"

FRAMES=600
CART_FRAMES=120
ROMDIR="roms"
GOLDEN="tests/golden.txt"
CARTS="tests/carts.txt"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
ROOT="$PWD"

[ -x build/otto-native ] || { echo "build/otto-native missing — run ./build.sh native first" >&2; exit 1; }

hash_of() { # $1 = rom path (relative to repo root)
  # run inside TMP so battery saves land there, not in the repo
  (cd "$TMP" && "$ROOT/build/otto-native" "$ROOT/$1" "$2" 0 . 2>/dev/null </dev/null) \
    | grep -o "fnv1a: [0-9a-f]*" | cut -d' ' -f2
}

# Assemble examples/*.asm into $TMP with the built assembler. Requires
# web/tools/pceas.js (./build.sh tools) and node.
assemble_carts() {
  [ -f web/tools/pceas.js ] || return 1
  command -v node >/dev/null 2>&1 || return 1
  node - "$TMP" <<'EOF' 2>/dev/null
const { createRequire } = require('module');
const { readFileSync, writeFileSync, readdirSync } = require('fs');
const factory = require(process.cwd() + '/web/tools/pceas.js');
const out = process.argv[2];
(async () => {
  for (const f of readdirSync('examples').filter((f) => f.endsWith('.asm'))) {
    const as = await factory({ thisProgram: 'pceas', print: () => {}, printErr: () => {},
      preRun: [(m) => { m.ENV.PCE_INCLUDE = '/lib'; }] });
    as.FS_writeFile('/main.asm', readFileSync('examples/' + f, 'utf8'));
    let rc = 0;
    try { rc = as.callMain(['--newproc', '--strip', '--raw', '--pad', 'main.asm']); }
    catch (e) { rc = e.status ?? -1; }
    if (rc !== 0) { console.error('assembly failed: ' + f); process.exit(1); }
    writeFileSync(out + '/' + f.replace(/\.asm$/, '.pce'), as.FS_readFile('/main.pce'));
  }
})();
EOF
}

case "$1" in
bless)
  mkdir -p tests
  : > "$GOLDEN"
  n=0
  for z in "$ROMDIR"/*.pce; do
    [ -e "$z" ] || continue                     # unmatched glob is not a ROM
    name="$(basename "$z")"
    h="$(hash_of "$z" $FRAMES)"
    [ -n "$h" ] || { echo "refusing to bless $name: emulator produced no hash" >&2; exit 1; }
    printf '%s\t%s\n' "$h" "$name" >> "$GOLDEN"
    echo "blessed $h  $name"
    n=$((n+1))
  done
  [ "$n" -gt 0 ] || { echo "refusing to write an empty $GOLDEN (no ROMs in $ROMDIR/)" >&2; rm -f "$GOLDEN"; exit 1; }
  echo "wrote $GOLDEN ($n entries, $FRAMES frames each)"
  exit 0
  ;;
bless-carts)
  mkdir -p tests
  assemble_carts || { echo "cannot assemble examples (need node + ./build.sh tools)" >&2; exit 1; }
  : > "$CARTS"
  n=0
  for z in "$TMP"/*.pce; do
    [ -e "$z" ] || continue
    name="$(basename "$z")"
    h="$( (cd "$TMP" && "$ROOT/build/otto-native" "$z" $CART_FRAMES 0 . 2>/dev/null </dev/null) \
          | grep -o "fnv1a: [0-9a-f]*" | cut -d' ' -f2 )"
    [ -n "$h" ] || { echo "refusing to bless $name: emulator produced no hash" >&2; exit 1; }
    printf '%s\t%s\n' "$h" "$name" >> "$CARTS"
    echo "blessed $h  $name"
    n=$((n+1))
  done
  [ "$n" -gt 0 ] || { echo "refusing to write an empty $CARTS (no examples assembled)" >&2; rm -f "$CARTS"; exit 1; }
  echo "wrote $CARTS ($n entries, $CART_FRAMES frames each)"
  exit 0
  ;;
esac

pass=0; fail=0; skip=0

# ---- tier 1: otto's own carts (no ROMs needed) ----
if [ -f "$CARTS" ]; then
  if assemble_carts; then
    while IFS=$'\t' read -r want name; do
      [ -n "$name" ] || continue
      if [ ! -f "$TMP/$name" ]; then
        echo "FAIL  $name (example did not assemble)"
        fail=$((fail+1))
        continue
      fi
      got="$( (cd "$TMP" && "$ROOT/build/otto-native" "$TMP/$name" $CART_FRAMES 0 . 2>/dev/null </dev/null) \
              | grep -o "fnv1a: [0-9a-f]*" | cut -d' ' -f2 )"
      if [ "$got" = "$want" ]; then
        echo "PASS  $name"
        pass=$((pass+1))
      else
        echo "FAIL  $name (want $want, got ${got:-<no output>})"
        fail=$((fail+1))
      fi
    done < "$CARTS"
  else
    echo "cart tier unavailable (need node + ./build.sh tools)" >&2
    fail=$((fail+1))
  fi
fi

# ---- tier 2: commercial HuCards (needs roms/) ----
if [ "$1" != "carts" ] && [ -f "$GOLDEN" ]; then
  while IFS=$'\t' read -r want name; do
    [ -n "$name" ] || continue
    z="$ROMDIR/$name"
    if [ ! -f "$z" ]; then
      echo "SKIP  $name (rom not present)"
      skip=$((skip+1))
      continue
    fi
    got="$(hash_of "$z" $FRAMES)"
    if [ "$got" = "$want" ]; then
      echo "PASS  $name"
      pass=$((pass+1))
    else
      echo "FAIL  $name (want $want, got ${got:-<no output>})"
      fail=$((fail+1))
    fi
  done < "$GOLDEN"
fi

echo "----"
echo "$pass passed, $fail failed, $skip skipped"

if [ "$pass" -eq 0 ] && [ "$fail" -eq 0 ]; then
  echo "NOTHING WAS VERIFIED — a suite that tests nothing is a failing suite." >&2
  exit 1
fi
[ $fail -eq 0 ]
