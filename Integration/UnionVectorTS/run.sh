#!/bin/sh
# Union vector exchange between flatc, TypeScript (generated accessors + npm
# `flatbuffers`) and FlatBuffersCore: every binary is read by all three.
# Runs inside the Podman image, from the project root:
#   sh Scripts/podman-test.sh union-ts
# Not part of the `all` profile: the JS/TS direction joins it in stage 6.
# Output: .build/union-ts/ (binaries, JSON of every reader, generated TS).
set -eu

root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
here=$root/Integration/UnionVectorTS
schema=$root/Integration/Schema/UnionVector.fbs
out=$root/.build/union-ts
rm -rf "$out"
mkdir -p "$out/bin/flatc" "$out/bin/ts" "$out/bin/swift" "$out/json" "$out/in" "$out/modules"
cd "$out"

echo "== flatc: JSON -> binary"
for c in empty mixed absent; do cp "$root/Interop/fixtures/union_vector_$c.json" "in/$c.json"; done
cp "$here/mismatch.json" in/mismatch.json
for c in empty mixed absent mismatch; do flatc --binary -o bin/flatc "$schema" "in/$c.json"; done

echo "== TypeScript: generate, type-check, compile, write"
cp "$here/exchange.ts" "$here/node-shim.d.ts" "$here/package.json" "$here/tsconfig.json" .
flatc --ts -o ts "$schema"
ln -s /opt/js/node_modules node_modules
node_modules/.bin/tsc -p tsconfig.json
for c in empty mixed absent none_middle none_fake; do node out/exchange.js write "$c" "bin/ts/$c.bin"; done

echo "== Swift: the core as its own module, public API only"
flags="-swift-version 6 -enable-experimental-feature Lifetimes -O -parse-as-library"
# shellcheck disable=SC2086
swiftc $flags -wmo -module-name FlatBuffersCore \
  -emit-module -emit-module-path modules/FlatBuffersCore.swiftmodule \
  -c "$root"/Sources/FlatBuffersCore/*.swift -o FlatBuffersCore.o
# shellcheck disable=SC2086
swiftc $flags -module-name SceneTool -I modules "$here/SceneTool.swift" FlatBuffersCore.o -o SceneTool
for c in empty mixed absent; do ./SceneTool write "$c" "bin/swift/$c.bin"; done

echo "== Read every binary with every reader"
for f in bin/*/*.bin; do
  c=$(basename "$f" .bin)
  key=$(basename "$(dirname "$f")")_$c
  if flatc --json --strict-json --defaults-json -o json "$schema" -- "$f" > "json/$key.flatc.log" 2>&1; then
    mv "json/$c.json" "json/$key.flatc.json"
  fi
  # A refusal is a result: compare.py decides whether it was expected.
  node out/exchange.js read "$f" > "json/$key.ts.json" 2> "json/$key.ts.log" || true
  ./SceneTool read "$f" > "json/$key.swift.json" 2> "json/$key.swift.log" || true
done
python3 -I "$here/compare.py" json
