#!/bin/bash
# otto build script.
#
#   ./build.sh native   headless test harness (build/otto-native)
#   ./build.sh web      dev build: web/otto.js + web/otto.wasm (node-testable)
#   ./build.sh tools    dev build of the forge assembler: web/tools/pceas.js/.wasm
#   ./build.sh dist     THE otto build: one self-contained dist/index.html
#                       (console + forge assembler + otto asm library)
set -e
cd "$(dirname "$0")"

TARGET="${1:-native}"

CORE_SRCS="
core/mednafen/pce/pce.cpp
core/mednafen/pce/huc6280.cpp
core/mednafen/pce/vce.cpp
core/mednafen/pce/huc.cpp
core/mednafen/pce/hes.cpp
core/mednafen/pce/input.cpp
core/mednafen/pce/mcgenjin.cpp
core/mednafen/pce/tsushin.cpp
core/mednafen/pce/debug.cpp
core/mednafen/pce/dis6280.cpp
core/mednafen/debug.cpp
core/mednafen/pce/input/gamepad.cpp
core/mednafen/pce/input/mouse.cpp
core/mednafen/pce/input/tsushinkb.cpp
core/mednafen/hw_video/huc6270/vdc.cpp
core/mednafen/hw_sound/pce_psg/pce_psg.cpp
core/mednafen/hw_misc/arcade_card/arcade_card.cpp
core/mednafen/git.cpp
core/mednafen/state.cpp
core/mednafen/video/resize.cpp
core/mednafen/time/Time_POSIX.cpp
core/mednafen/video/convert.cpp
core/mednafen/endian.cpp
core/mednafen/error.cpp
core/mednafen/memory.cpp
core/mednafen/Stream.cpp
core/mednafen/MemoryStream.cpp
core/mednafen/FileStream.cpp
core/mednafen/VirtualFS.cpp
core/mednafen/NativeVFS.cpp
core/mednafen/video/surface.cpp
core/mednafen/sound/OwlResampler.cpp
core/mednafen/sound/DSPUtility.cpp
core/mednafen/hash/md5.cpp
core/mednafen/string/string.cpp
core/mednafen/compress/GZFileStream.cpp
"

TRIO_SRCS="
core/trio/trio.c
core/trio/triostr.c
core/trio/trionan.c
"

DEFINES="-DLSB_FIRST -DMEDNAFEN_VERSION=\"1.32.1\" -DMEDNAFEN_VERSION_NUMERIC=0x00103201 -DMDFN_PSS_STYLE=1 -DHAVE_MKDIR -DHAVE_FSTAT -DHAVE_LSEEK -DHAVE_FTRUNCATE -DHAVE_UNLINK -DMDFN_DISABLE_PICPIE_ERRWARN -DNDEBUG -DWANT_DEBUGGER -DICONV_CONST="
FLAGS="-fwrapv -fsigned-char -fno-strict-aliasing -Icore"
NATIVEOPT="-O2"
WASMOPT="-Oz -flto"
GCCFLAGS="-fno-aggressive-loop-optimizations"

# Silence the vendored core's warnings. We may not touch mednafen's sources —
# byte-identity with upstream is the point — so the noise is turned off here
# instead, deliberately and with a reason for each:
#
#   #warning (-Wcpp / -W#warnings)  OwlResampler announcing that it built
#       without AVX/SIMD. That is exactly what otto wants: the scalar path is
#       what makes the native and wasm builds bit-identical, and `./test.sh
#       oracle` now proves that on every push, so a compiler notice is no
#       longer the thing keeping us honest.
#   -Wdeprecated-literal-operator   md5.h uses the C++11 `operator"" _md5`
#       spacing that C++23 deprecates. Cosmetic.
#   -Wcharacter-conversion          string.cpp narrows a char32_t whose value
#       the surrounding branch has already bounded below 0x10000.
QUIET="-Wno-cpp"
EMQUIET="-Wno-#warnings -Wno-deprecated-literal-operator -Wno-character-conversion"

# emscripten link flags shared by the otto core builds
CORE_EMFLAGS="-fwasm-exceptions --closure 1 -sFORCE_FILESYSTEM
 -sUSE_ZLIB=1 -sALLOW_MEMORY_GROWTH=0 -sINITIAL_MEMORY=96MB -sSTACK_SIZE=2MB
 -sMODULARIZE=1 -sEXPORT_NAME=OttoModule
 -sEXPORTED_FUNCTIONS=_malloc,_free
 -sEXPORTED_RUNTIME_METHODS=HEAP8,HEAPU8,HEAP16,HEAP32,HEAPF32,FS,FS_writeFile,FS_readFile,FS_unlink,UTF8ToString,stringToNewUTF8"

# The forge: pceas (from jbrandwood/huc, vendored unmodified in forge/pceas)
# and the otto assembly library (forge/lib — elmer's Boost-licensed startup +
# helper code, curated to otto's cartridge-only identity).

PCEAS_SRCS=""
for n in main input assemble expr code command macro func proc symbol pcx output crc pce map mml nes atari; do
  PCEAS_SRCS="$PCEAS_SRCS forge/pceas/$n.c"
done
PCEAS_SRCS="$PCEAS_SRCS $(ls forge/pceas/pngreadwrite/*.c) $(ls forge/pceas/salvador/*.c)"

PCEAS_EMFLAGS="-Oz -flto --closure 1 -sFORCE_FILESYSTEM
 -fwrapv -fno-strict-aliasing -DNDEBUG
 -DPNG_USER_CONFIG -DNO_GZCOMPRESS -DZ_SOLO -DNO_GZIP
 -sMODULARIZE -sEXPORT_NAME=PceasModule
 -sEXPORTED_RUNTIME_METHODS=callMain,FS,FS_writeFile,FS_readFile,ENV
 -sINVOKE_RUN=0 -sEXIT_RUNTIME=0 -sALLOW_MEMORY_GROWTH=1
 -Iforge/pceas/pngreadwrite -Iforge/pceas/salvador"

mkdir -p build

if [ "$TARGET" = "native" ]; then
  for f in $TRIO_SRCS; do
    gcc -std=gnu99 $NATIVEOPT $GCCFLAGS $QUIET $FLAGS $DEFINES -c "$f" -o "build/$(basename ${f%.c}).o"
  done
  g++ -std=gnu++11 $NATIVEOPT $GCCFLAGS $QUIET $FLAGS $DEFINES -o build/otto-native otto.cpp $CORE_SRCS build/trio*.o -lz -lm
  echo "built: build/otto-native"

elif [ "$TARGET" = "web" ]; then
  for f in $TRIO_SRCS; do
    emcc -std=gnu99 $WASMOPT $EMQUIET $FLAGS $DEFINES -c "$f" -o "build/em_$(basename ${f%.c}).o"
  done
  em++ -std=gnu++11 $WASMOPT $EMQUIET $FLAGS $DEFINES $CORE_EMFLAGS -sENVIRONMENT=web,node \
    -o web/otto.js otto.cpp $CORE_SRCS build/em_trio*.o
  echo "built: web/otto.js + web/otto.wasm"

elif [ "$TARGET" = "tools" ]; then
  mkdir -p web/tools
  emcc -std=gnu99 $PCEAS_EMFLAGS -sENVIRONMENT=web,node \
    --embed-file forge/lib@/lib \
    -o web/tools/pceas.js $PCEAS_SRCS
  echo "built: web/tools/pceas.js + web/tools/pceas.wasm (otto asm library embedded)"

elif [ "$TARGET" = "dist" ]; then
  # console
  for f in $TRIO_SRCS; do
    emcc -std=gnu99 $WASMOPT $EMQUIET $FLAGS $DEFINES -c "$f" -o "build/em_$(basename ${f%.c}).o"
  done
  em++ -std=gnu++11 $WASMOPT $EMQUIET $FLAGS $DEFINES $CORE_EMFLAGS -sENVIRONMENT=web -sSINGLE_FILE=1 \
    -o build/otto-sf.js otto.cpp $CORE_SRCS build/em_trio*.o
  # forge assembler
  emcc -std=gnu99 $PCEAS_EMFLAGS -sENVIRONMENT=web -sSINGLE_FILE=1 \
    --embed-file forge/lib@/lib \
    -o build/pceas-sf.js $PCEAS_SRCS
  # one file
  mkdir -p dist
  python3 - <<'EOF'
import os

def need(cond, msg):          # not assert: python3 -O would delete it
    if not cond:
        raise SystemExit('dist: ' + msg)

html = open('web/index.html', encoding='utf-8').read()
otto_js = open('build/otto-sf.js', encoding='utf-8').read()
pceas_js = open('build/pceas-sf.js', encoding='utf-8').read()
editor_js = open('web/vendor/otto-editor.js', encoding='utf-8').read()

for name, js in (('core', otto_js), ('pceas', pceas_js), ('editor', editor_js)):
    need('</script' not in js.lower(), name + ' contains </script>, cannot inline safely')
    need(len(js) > 50000, name + ' blob is implausibly small (%d bytes) — stale build?' % len(js))

for marker, blob in (('<script src="otto.js"></script>', '<script>' + pceas_js + '</script>\n<script>' + otto_js + '</script>'),
                     ('<script src="vendor/otto-editor.js"></script>', '<script>' + editor_js + '</script>')):
    need(html.count(marker) == 1, 'expected exactly one %r, found %d' % (marker, html.count(marker)))
    html = html.replace(marker, blob)

need('src="' not in html, 'inlined page still references an external script')
open('dist/index.html', 'w', encoding='utf-8').write(html)
size = os.path.getsize('dist/index.html')
need(size > 500000, 'dist/index.html is implausibly small (%d bytes)' % size)
print('dist/index.html: %d bytes' % size)
EOF
  echo "built: dist/index.html (single file: console + forge)"

else
  echo "usage: $0 [native|web|tools|dist]" >&2
  exit 1
fi
