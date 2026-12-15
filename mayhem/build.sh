#!/usr/bin/env bash
#
# mayhem/build.sh — build CyberEngineTweaks' Linux-buildable units as fuzz targets.
#
# Upstream builds a Windows-only .asi with xmake/MSVC that runs inside Cyberpunk 2077, so the real build
# cannot run here. The two translation units that read untrusted data and compile standalone are built
# directly with clang, sanitized, against Debian's fribidi / LuaJIT / sqlite3 (installed in the Dockerfile):
#   - src/common/TextProcessor.cpp   (UTF-8 -> FriBidi Arabic shaping / BiDi reorder)
#   - src/lsqlite3/lsqlite3.cpp      (the sqlite3 Lua module mods use, with CET's authorizer)
# Outputs: /mayhem/fuzz_<t> (libFuzzer), /mayhem/fuzz_<t>-standalone, /mayhem/cet_selftest (test oracle).
set -euo pipefail
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH

: "${SANITIZER_FLAGS=-fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer}"
: "${DEBUG_FLAGS:=-g -gdwarf-3}"
: "${CC:=clang}" ; : "${CXX:=clang++}" ; : "${LIB_FUZZING_ENGINE:=-fsanitize=fuzzer}"
: "${STANDALONE_FUZZ_MAIN:=/opt/mayhem/StandaloneFuzzTargetMain.c}"
: "${MAYHEM_JOBS:=$(nproc)}"
: "${COVERAGE_FLAGS=}"
export SANITIZER_FLAGS DEBUG_FLAGS CC CXX LIB_FUZZING_ENGINE MAYHEM_JOBS COVERAGE_FLAGS

cd "$SRC"
OBJ="$SRC/mayhem/out"          # gitignored (mayhem/.gitignore)
mkdir -p "$OBJ/fuzz" "$OBJ/test"

FRIBIDI_CFLAGS="$(pkg-config --cflags fribidi)"; FRIBIDI_LIBS="$(pkg-config --libs fribidi)"
LUA_CFLAGS="$(pkg-config --cflags luajit)";       LUA_LIBS="$(pkg-config --libs luajit)"
SQLITE_CFLAGS="$(pkg-config --cflags sqlite3)";   SQLITE_LIBS="$(pkg-config --libs sqlite3)"
CXXSTD="-std=c++20"
INC="-I$SRC/src $FRIBIDI_CFLAGS $LUA_CFLAGS $SQLITE_CFLAGS"
# lsqlite3.cpp includes lua.h / lauxlib.h without extern "C" (upstream gets that from its LuaJIT package's
# C++ setup); force-including lua.hpp gives the Lua C API C linkage without touching upstream sources.
LUA_CXX="-include lua.hpp"

# 1) The project units, sanitized + DWARF 3.
FUZZFLAGS="$SANITIZER_FLAGS $DEBUG_FLAGS"
# SanCov for the fuzzed objects: $LIB_FUZZING_ENGINE only links the engine, it adds no edge coverage to a
# separate -c compile.
COVFLAGS="-fsanitize=fuzzer-no-link"
$CXX $CXXSTD $FUZZFLAGS $COVFLAGS $INC -c src/common/TextProcessor.cpp -o "$OBJ/fuzz/TextProcessor.o"
$CXX $CXXSTD $FUZZFLAGS $COVFLAGS $INC $LUA_CXX -c src/lsqlite3/lsqlite3.cpp -o "$OBJ/fuzz/lsqlite3.o"
$CXX $CXXSTD $FUZZFLAGS -c mayhem/lsan_off.cc -o "$OBJ/fuzz/lsan_off.o"
$CC $FUZZFLAGS -c "$STANDALONE_FUZZ_MAIN" -o "$OBJ/fuzz/standalone_main.o"

# 2) Harnesses: libFuzzer binary + standalone reproducer each.
build_harness() {  # name objs libs
  local name="$1" objs="$2" libs="$3"
  $CXX $CXXSTD $FUZZFLAGS $COVFLAGS $INC -c "mayhem/harnesses/fuzz_${name}.cpp" -o "$OBJ/fuzz/fuzz_${name}.o"
  $CXX $FUZZFLAGS $LIB_FUZZING_ENGINE "$OBJ/fuzz/fuzz_${name}.o" $objs "$OBJ/fuzz/lsan_off.o" $libs \
      -o "$SRC/fuzz_${name}"
  $CXX $FUZZFLAGS $COVFLAGS "$OBJ/fuzz/standalone_main.o" "$OBJ/fuzz/fuzz_${name}.o" $objs "$OBJ/fuzz/lsan_off.o" $libs \
      -o "$SRC/fuzz_${name}-standalone"
}
build_harness textprocessor "$OBJ/fuzz/TextProcessor.o" "$FRIBIDI_LIBS"
build_harness lsqlite3 "$OBJ/fuzz/lsqlite3.o" "$LUA_LIBS $SQLITE_LIBS -lm"

# 3) The known-answer self-test, with normal flags (no sanitizers).
TFLAGS="-O1 $COVERAGE_FLAGS"
$CXX $CXXSTD $TFLAGS $INC -c src/common/TextProcessor.cpp -o "$OBJ/test/TextProcessor.o"
$CXX $CXXSTD $TFLAGS $INC $LUA_CXX -c src/lsqlite3/lsqlite3.cpp -o "$OBJ/test/lsqlite3.o"
$CXX $CXXSTD $TFLAGS $INC -c mayhem/harnesses/selftest.cpp -o "$OBJ/test/selftest.o"
$CXX $TFLAGS "$OBJ/test/selftest.o" "$OBJ/test/TextProcessor.o" "$OBJ/test/lsqlite3.o" \
    $FRIBIDI_LIBS $LUA_LIBS $SQLITE_LIBS -lm -o "$SRC/cet_selftest"

echo "built: fuzz_textprocessor fuzz_lsqlite3 (+ -standalone) cet_selftest"
