#!/usr/bin/env bash
# Verifies the public C header: strict C11 and C++17 compiles, layout asserts,
# link against libCTactile, and hardware-free behaviour checks.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ -n "${TACTILE_BIN:-}" ]]; then
  BIN="$TACTILE_BIN"
else
  swift build --product CTactile >/dev/null
  BIN="$(swift build --show-bin-path)"
fi
INC="Sources/CTactileHeaders/include"
OUT="$(mktemp -d)"
trap 'rm -rf "$OUT"' EXIT
FLAGS=(-Wall -Wextra -Werror -pedantic -I "$INC")
clang -std=c11 "${FLAGS[@]}" -x c -fsyntax-only "$INC/tactile.h"
clang++ -std=c++17 "${FLAGS[@]}" -x c++ -fsyntax-only "$INC/tactile.h"
clang -std=c11 "${FLAGS[@]}" Tests/CABI/header_check.c -L "$BIN" -lCTactile -Wl,-rpath,"$BIN" -o "$OUT/check_c"
clang++ -std=c++17 "${FLAGS[@]}" -x c++ Tests/CABI/header_check.c -L "$BIN" -lCTactile -Wl,-rpath,"$BIN" -o "$OUT/check_cpp"
"$OUT/check_c"
"$OUT/check_cpp"
clang++ -std=c++17 "${FLAGS[@]}" -Ibindings/common Tests/CABI/engine_documents.cpp \
  -L "$BIN" -lCTactile -Wl,-rpath,"$BIN" -o "$OUT/documents"
"$OUT/documents" "$OUT/fixture.tactiletrigger"
clang++ -std=c++17 "${FLAGS[@]}" -Ibindings/common -DTACTILE_LEGACY_FIXTURE \
  Tests/CABI/engine_documents.cpp -L "$BIN" -lCTactile -Wl,-rpath,"$OUT" -o "$OUT/legacy"
# Link against the current ABI, then load an older dylib without either document symbol.
echo 'unsigned tactile_abi_version(void) { return 4; }' | clang -x c -dynamiclib \
  -install_name @rpath/libCTactile.dylib -o "$OUT/libCTactile.dylib" -
"$OUT/legacy"
# Every declared function must be exported by the dylib.
# nm runs once and is matched from memory: piping it into `grep -q` would let
# grep exit early, nm die of SIGPIPE and pipefail report a false "missing".
syms="$(nm -gU "$BIN/libCTactile.dylib")"
missing=0
for fn in $(grep -oE '\btactile_[a-z_]+\(' "$INC/tactile.h" | tr -d '(' | sort -u); do
  if ! grep -q " _$fn\$" <<<"$syms"; then echo "missing export: $fn"; missing=1; fi
done
[ $missing -eq 0 ] && echo "all header functions exported"
exit $missing
