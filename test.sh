#!/bin/bash
# Otto regression suite.
#
# Three tiers:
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
#   oracle  Runs the same carts through the WASM console (web/otto.js) and
#           requires a bit-identical hash to the native build. This is the
#           only tier that tests the thing we actually ship: -Oz -flto and
#           closure all get to change the answer, and this notices.
#
# A run that verifies NOTHING is a failure, not a success.
#
# usage: ./test.sh              carts + games (games skipped if no ROMs)
#        ./test.sh carts        cart tier only
#        ./test.sh oracle       native-vs-wasm tier only
#        ./test.sh all          every tier
#        ./test.sh bless        regenerate tests/golden.txt from current output
#        ./test.sh bless-carts  regenerate tests/carts.txt from current output

set -e
set -o pipefail
cd "$(dirname "$0")"

case "${1:-}" in
  ''|carts|games|oracle|all|bless|bless-carts) ;;
  *) echo "unknown tier \"$1\" — try: carts, games, oracle, all, bless, bless-carts" >&2; exit 2 ;;
esac

FRAMES=600
CART_FRAMES=120
ROMDIR="roms"
GOLDEN="tests/golden.txt"
CARTS="tests/carts.txt"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
ROOT="$PWD"

[ -x build/otto-native ] || { echo "build/otto-native missing — run ./build.sh native first" >&2; exit 1; }

# All hash extractors end in `|| true`: with pipefail set, a run that prints
# no hash must return an EMPTY STRING for the caller to report as a failure,
# not abort the whole suite through set -e.
hash_of() { # $1 = rom path (relative to repo root), $2 = frames
  # run inside TMP so battery saves land there, not in the repo
  { (cd "$TMP" && "$ROOT/build/otto-native" "$ROOT/$1" "$2" 0 . 2>/dev/null </dev/null) \
    | grep -o "fnv1a: [0-9a-f]*" | cut -d' ' -f2 ; } || true
}

hash_abs() { # $1 = absolute rom path, $2 = frames
  { (cd "$TMP" && "$ROOT/build/otto-native" "$1" "$2" 0 . 2>/dev/null </dev/null) \
    | grep -o "fnv1a: [0-9a-f]*" | cut -d' ' -f2 ; } || true
}

hash_wasm() { # $1 = absolute rom path, $2 = frames
  { (cd "$TMP" && node "$ROOT/tests/wasm-hash.js" "$1" "$2" 2>/dev/null </dev/null) \
    | grep -o "fnv1a: [0-9a-f]*" | cut -d' ' -f2 ; } || true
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
    try { as.FS.mkdir('/main.sym'); } catch (e) {}   // skip pceas's quadratic symbol dump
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
  # write to a scratch file and move it into place only if every entry
  # succeeded: truncating first means an abort halfway through leaves a short
  # golden that still reports "all passed"
  NEW="$TMP/golden.new"
  : > "$NEW"
  n=0
  for z in "$ROMDIR"/*.pce; do
    [ -e "$z" ] || continue                     # unmatched glob is not a ROM
    name="$(basename "$z")"
    h="$(hash_of "$z" $FRAMES)"
    [ -n "$h" ] || { echo "refusing to bless $name: emulator produced no hash" >&2; exit 1; }
    printf '%s\t%s\n' "$h" "$name" >> "$NEW"
    echo "blessed $h  $name"
    n=$((n+1))
  done
  [ "$n" -gt 0 ] || { echo "refusing to write an empty $GOLDEN (no ROMs in $ROMDIR/)" >&2; exit 1; }
  mv "$NEW" "$GOLDEN"
  echo "wrote $GOLDEN ($n entries, $FRAMES frames each)"
  exit 0
  ;;
bless-carts)
  mkdir -p tests
  assemble_carts || { echo "cannot assemble examples (need node + ./build.sh tools)" >&2; exit 1; }
  NEW="$TMP/carts.new"
  : > "$NEW"
  n=0
  for z in "$TMP"/*.pce; do
    [ -e "$z" ] || continue
    name="$(basename "$z")"
    h="$(hash_abs "$z" $CART_FRAMES)"
    [ -n "$h" ] || { echo "refusing to bless $name: emulator produced no hash" >&2; exit 1; }
    printf '%s\t%s\n' "$h" "$name" >> "$NEW"
    echo "blessed $h  $name"
    n=$((n+1))
  done
  [ "$n" -gt 0 ] || { echo "refusing to write an empty $CARTS (no examples assembled)" >&2; exit 1; }
  mv "$NEW" "$CARTS"
  echo "wrote $CARTS ($n entries, $CART_FRAMES frames each)"
  exit 0
  ;;
esac

pass=0; fail=0; skip=0

# which tiers this invocation runs
TIER="${1:-}"
run_carts=0; run_games=0; run_oracle=0
case "$TIER" in
  '')       run_carts=1; run_games=1 ;;
  carts)    run_carts=1 ;;
  games)    run_games=1 ;;
  oracle)   run_oracle=1 ;;
  all)      run_carts=1; run_games=1; run_oracle=1 ;;
esac

# ---- tier 1: otto's own carts (no ROMs needed) ----
if [ "$run_carts" = 1 ] && [ -f "$CARTS" ]; then
  if assemble_carts; then
    while IFS=$'\t' read -r want name; do
      [ -n "$name" ] || continue
      if [ ! -f "$TMP/$name" ]; then
        echo "FAIL  $name (example did not assemble)"
        fail=$((fail+1))
        continue
      fi
      got="$(hash_abs "$TMP/$name" $CART_FRAMES)"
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
if [ "$run_games" = 1 ] && [ -f "$GOLDEN" ]; then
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

# ---- tier 3: the shipped build must agree with the native one ----
# This is the only tier that exercises web/otto.js, i.e. the actual product.
# Both builds hash the same pixels with the same exported function, so a
# mismatch means the optimizer changed the emulation.
if [ "$run_oracle" = 1 ]; then
  if [ ! -f web/otto.js ]; then
    echo "oracle tier unavailable (run ./build.sh web first)" >&2
    fail=$((fail+1))
  elif ! command -v node >/dev/null 2>&1; then
    echo "oracle tier unavailable (needs node)" >&2
    fail=$((fail+1))
  elif ! assemble_carts; then
    echo "oracle tier unavailable (need ./build.sh tools)" >&2
    fail=$((fail+1))
  else
    for z in "$TMP"/*.pce; do
      [ -e "$z" ] || continue
      name="$(basename "$z")"
      nat="$(hash_abs "$z" $CART_FRAMES)"
      wsm="$(hash_wasm "$z" $CART_FRAMES)"
      if [ -n "$nat" ] && [ "$nat" = "$wsm" ]; then
        echo "PASS  $name (native == wasm: $nat)"
        pass=$((pass+1))
      else
        echo "FAIL  $name (native ${nat:-<none>} != wasm ${wsm:-<none>})"
        fail=$((fail+1))
      fi
    done
    # commercial ROMs too, when the machine has them: deeper coverage of the
    # exact code paths -Oz is most likely to get wrong
    if [ -f "$GOLDEN" ]; then
      while IFS=$'\t' read -r want name; do
        [ -n "$name" ] || continue
        [ -f "$ROMDIR/$name" ] || continue
        wsm="$(hash_wasm "$ROOT/$ROMDIR/$name" $FRAMES)"
        if [ "$wsm" = "$want" ]; then
          echo "PASS  $name (wasm == golden: $wsm)"
          pass=$((pass+1))
        else
          echo "FAIL  $name (golden $want != wasm ${wsm:-<none>})"
          fail=$((fail+1))
        fi
      done < "$GOLDEN"
    fi
  fi
fi

echo "----"
echo "$pass passed, $fail failed, $skip skipped"

if [ "$pass" -eq 0 ] && [ "$fail" -eq 0 ]; then
  echo "NOTHING WAS VERIFIED — a suite that tests nothing is a failing suite." >&2
  exit 1
fi
[ $fail -eq 0 ]
