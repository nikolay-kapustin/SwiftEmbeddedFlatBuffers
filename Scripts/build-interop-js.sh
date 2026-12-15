#!/bin/sh
# Generates the TypeScript classes with flatc and compiles Interop/src inside
# the build image. Packages come from the image (Containers/js, pinned by its
# lock file), so no network is needed. Output: .build/interop-js/dist/.
set -eu

root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
out=$root/.build/interop-js
rm -rf "$out"
mkdir -p "$out"
cp -R "$root/Interop/src" "$root/Interop/package.json" "$root/Interop/tsconfig.json" "$out/"
schema=$root/Integration/Schema
flatc --ts -o "$out/generated" "$schema/Telemetry.fbs"
# One directory per schema: the evolution pairs share their namespaces.
for fbs in Sample Fields Collections Evolution/ItemV1 Evolution/ItemV2 Evolution/EnvelopeV1 Evolution/EnvelopeV2 UnionVector; do
  flatc --ts -o "$out/generated/${fbs##*/}" "$schema/$fbs.fbs"
done
ln -s /opt/js/node_modules "$out/node_modules"
"$out/node_modules/.bin/tsc" -p "$out/tsconfig.json"
echo "interop-js: built"
