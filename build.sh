#!/bin/bash
# Otto build script — native headless harness ("native", default) or wasm ("web").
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

DEFINES="-DLSB_FIRST -DMEDNAFEN_VERSION=\\\"1.32.1\\\" -DMEDNAFEN_VERSION_NUMERIC=0x00103201 -DMDFN_PSS_STYLE=1 -DHAVE_MKDIR -DHAVE_FSTAT -DHAVE_LSEEK -DHAVE_FTRUNCATE -DHAVE_UNLINK -DMDFN_DISABLE_PICPIE_ERRWARN -DNDEBUG"
FLAGS="-fwrapv -fsigned-char -fno-strict-aliasing -Icore"
NATIVEOPT="-O2"
WASMOPT="-Oz -flto"
GCCFLAGS="-fno-aggressive-loop-optimizations"

mkdir -p build

if [ "$TARGET" = "native" ]; then
  for f in $TRIO_SRCS; do
    gcc -std=gnu99 $GCCFLAGS $FLAGS $DEFINES -c "$f" -o "build/$(basename ${f%.c}).o"
  done
  g++ -std=gnu++11 $NATIVEOPT $GCCFLAGS $FLAGS $DEFINES -o build/otto-native otto.cpp $CORE_SRCS build/trio*.o -lz -lm
  echo "built: build/otto-native"
elif [ "$TARGET" = "web" ]; then
  for f in $TRIO_SRCS; do
    emcc -std=gnu99 $FLAGS $DEFINES -c "$f" -o "build/em_$(basename ${f%.c}).o"
  done
  em++ -std=gnu++11 $WASMOPT $FLAGS $DEFINES -fwasm-exceptions --closure 1 \
    -sUSE_ZLIB=1 -sALLOW_MEMORY_GROWTH=0 -sINITIAL_MEMORY=96MB -sSTACK_SIZE=2MB \
    -sMODULARIZE=1 -sEXPORT_NAME=OttoModule -sENVIRONMENT=web,node \
    -sEXPORTED_FUNCTIONS=_malloc,_free \
    -sEXPORTED_RUNTIME_METHODS=HEAP8,HEAPU8,HEAP16,HEAP32,HEAPF32,FS,UTF8ToString,stringToNewUTF8 \
    -o web/otto.js otto.cpp $CORE_SRCS build/em_trio*.o
  echo "built: web/otto.js + web/otto.wasm"
elif [ "$TARGET" = "tools" ]; then
  # hucc + pceas compiled to wasm, with the hucc include tree preloaded.
  # These are otto's built-in dev tools: C compiler + assembler in the browser.
  HUCC_SRCS=""
  for n in code const data error expr function gen io lex main optimize pragma preproc primary pseudo stmt sym while struct enum initials; do
    HUCC_SRCS="$HUCC_SRCS huc/src/hucc/$n.c"
  done
  PCEAS_SRCS=""
  for n in main input assemble expr code command macro func proc symbol pcx output crc pce map mml nes atari; do
    PCEAS_SRCS="$PCEAS_SRCS huc/src/mkit/as/$n.c"
  done
  PCEAS_SRCS="$PCEAS_SRCS $(ls huc/src/mkit/as/pngreadwrite/*.c) $(ls huc/src/mkit/as/salvador/*.c)"

  TOOLFLAGS="-O2 -sMODULARIZE -sEXPORTED_RUNTIME_METHODS=callMain,FS,ENV -sINVOKE_RUN=0 -sEXIT_RUNTIME=0 -sALLOW_MEMORY_GROWTH=1 -sENVIRONMENT=web,node --preload-file huc/include/hucc@/include/hucc"
  mkdir -p web/tools
  emcc $TOOLFLAGS -sEXPORT_NAME=HuccModule -o web/tools/hucc.js $HUCC_SRCS
  emcc $TOOLFLAGS -sEXPORT_NAME=PceasModule -Ihuc/src/mkit/as/pngreadwrite -Ihuc/src/mkit/as/salvador -o web/tools/pceas.js $PCEAS_SRCS
  echo "built: web/tools/{hucc,pceas}.{js,wasm,data}"
elif [ "$TARGET" = "dist" ]; then
  # The final otto build: ONE self-contained index.html. The wasm is embedded
  # in the emscripten glue (SINGLE_FILE), which is then inlined into the page.
  for f in $TRIO_SRCS; do
    emcc -std=gnu99 $WASMOPT $FLAGS $DEFINES -c "$f" -o "build/em_$(basename ${f%.c}).o"
  done
  em++ -std=gnu++11 $WASMOPT $FLAGS $DEFINES -fwasm-exceptions --closure 1 \
    -sUSE_ZLIB=1 -sALLOW_MEMORY_GROWTH=0 -sINITIAL_MEMORY=96MB -sSTACK_SIZE=2MB \
    -sMODULARIZE=1 -sEXPORT_NAME=OttoModule -sENVIRONMENT=web -sSINGLE_FILE=1 \
    -sEXPORTED_FUNCTIONS=_malloc,_free \
    -sEXPORTED_RUNTIME_METHODS=HEAP8,HEAPU8,HEAP16,HEAP32,HEAPF32,FS,UTF8ToString,stringToNewUTF8 \
    -o build/otto-sf.js otto.cpp $CORE_SRCS build/em_trio*.o
  mkdir -p dist
  python3 - <<'EOF'
html = open('web/index.html').read()
js = open('build/otto-sf.js').read()
assert '</script' not in js.lower(), 'glue contains </script>, cannot inline safely'
marker = '<script src="otto.js"></script>'
assert marker in html, 'script marker not found in web/index.html'
html = html.replace(marker, '<script>' + js + '</script>')
open('dist/index.html', 'w').write(html)
import os
print('dist/index.html: %d bytes' % os.path.getsize('dist/index.html'))
EOF
  echo "built: dist/index.html (single file)"
else
  echo "usage: $0 [native|web|tools|dist]" >&2
  exit 1
fi
