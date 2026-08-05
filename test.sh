#!/bin/bash
# Otto regression suite.
#
# Runs every HuCard (.pce) in roms/games/ (gitignored) headless for a fixed
# number of frames and compares the visible-framebuffer hash against the
# blessed value in tests/golden.txt. Any core change that alters a single
# visible pixel of any game fails the suite.
#
# usage: ./test.sh          run the suite
#        ./test.sh bless    regenerate tests/golden.txt from current output

set -e
cd "$(dirname "$0")"

FRAMES=600
ROMDIR="roms/games"
GOLDEN="tests/golden.txt"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

[ -x build/otto-native ] || { echo "build/otto-native missing — run ./build.sh native first" >&2; exit 1; }

hash_of() { # $1 = .pce path
  # run inside TMP so battery saves (<game>.sav) land there, not in the repo
  (cd "$TMP" && "$OLDPWD/build/otto-native" "$OLDPWD/$1" $FRAMES 0 . 2>/dev/null) | grep -o "fnv1a: [0-9a-f]*" | cut -d' ' -f2
}

if [ "$1" = "bless" ]; then
  mkdir -p tests
  : > "$GOLDEN"
  for z in "$ROMDIR"/*.pce; do
    name="$(basename "$z")"
    h="$(hash_of "$z")"
    printf '%s\t%s\n' "$h" "$name" >> "$GOLDEN"
    echo "blessed $h  $name"
  done
  echo "wrote $GOLDEN ($(wc -l < "$GOLDEN") entries, $FRAMES frames each)"
  exit 0
fi

[ -f "$GOLDEN" ] || { echo "no $GOLDEN — run ./test.sh bless first" >&2; exit 1; }

pass=0; fail=0; skip=0
while IFS=$'\t' read -r want name; do
  z="$ROMDIR/$name"
  if [ ! -f "$z" ]; then
    echo "SKIP  $name (rom not present)"
    skip=$((skip+1))
    continue
  fi
  got="$(hash_of "$z")"
  if [ "$got" = "$want" ]; then
    echo "PASS  $name"
    pass=$((pass+1))
  else
    echo "FAIL  $name (want $want, got $got)"
    fail=$((fail+1))
  fi
done < "$GOLDEN"

echo "----"
echo "$pass passed, $fail failed, $skip skipped"
[ $fail -eq 0 ]
