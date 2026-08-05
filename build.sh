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
FLAGS="-O2 -fwrapv -fsigned-char -fno-strict-aliasing -Icore"
GCCFLAGS="-fno-aggressive-loop-optimizations"

mkdir -p build

if [ "$TARGET" = "native" ]; then
  for f in $TRIO_SRCS; do
    gcc -std=gnu99 $GCCFLAGS $FLAGS $DEFINES -c "$f" -o "build/$(basename ${f%.c}).o"
  done
  g++ -std=gnu++11 $GCCFLAGS $FLAGS $DEFINES -o build/otto-native otto.cpp $CORE_SRCS build/trio*.o -lz -lm
  echo "built: build/otto-native"
elif [ "$TARGET" = "web" ]; then
  for f in $TRIO_SRCS; do
    emcc -std=gnu99 $FLAGS $DEFINES -c "$f" -o "build/em_$(basename ${f%.c}).o"
  done
  em++ -std=gnu++11 $FLAGS $DEFINES -fwasm-exceptions \
    -sUSE_ZLIB=1 -sALLOW_MEMORY_GROWTH=0 -sINITIAL_MEMORY=96MB -sSTACK_SIZE=2MB \
    -sMODULARIZE=1 -sEXPORT_NAME=OttoModule -sENVIRONMENT=web,node \
    -sEXPORTED_FUNCTIONS=_malloc,_free \
    -sEXPORTED_RUNTIME_METHODS=HEAP8,HEAPU8,HEAP16,HEAP32,HEAPF32,FS,UTF8ToString,stringToNewUTF8 \
    -o web/otto.js otto.cpp $CORE_SRCS build/em_trio*.o
  echo "built: web/otto.js + web/otto.wasm"
else
  echo "usage: $0 [native|web]" >&2
  exit 1
fi
