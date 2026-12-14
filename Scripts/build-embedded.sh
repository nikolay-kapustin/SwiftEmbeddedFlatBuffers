#!/bin/sh
# Compiles the whole core module (WMO, Embedded, -no-allocations) for every
# target triple, then a separately compiled client that imports it and calls
# the real API, so specialisations are checked in the client module too.
# Runs without SwiftPM and without linking. Output: .build/embedded/.
set -eu

root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$root"
out=.build/embedded
triples=${TRIPLES:-"armv6m-none-none-eabi riscv32-none-none-eabi wasm32-unknown-none-wasm"}
common="-swift-version 6 -parse-as-library -enable-experimental-feature Embedded -enable-experimental-feature Lifetimes -wmo -Osize -no-allocations -Xfrontend -function-sections"

for triple in $triples; do
  dir="$out/$triple"
  rm -rf "$dir"
  mkdir -p "$dir/modules"
  # EMBEDDED_EXTRA_FLAGS: target CPU/ISA options from the calling script.
  # shellcheck disable=SC2086
  swiftc $common ${EMBEDDED_EXTRA_FLAGS:-} -module-name FlatBuffersCore -target "$triple" \
    -emit-module -emit-module-path "$dir/modules/FlatBuffersCore.swiftmodule" \
    -c Sources/FlatBuffersCore/*.swift -o "$dir/FlatBuffersCore.o"
  # shellcheck disable=SC2086
  swiftc $common ${EMBEDDED_EXTRA_FLAGS:-} -module-name EmbeddedClient -target "$triple" \
    -I "$dir/modules" \
    -c Integration/CompileChecks/Positive/*.swift -o "$dir/EmbeddedClient.o"
  echo "embedded: $triple ok"
done
