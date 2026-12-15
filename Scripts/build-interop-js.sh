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
flatc --ts -o "$out/generated" "$root/Integration/Schema/Telemetry.fbs"
ln -s /opt/js/node_modules "$out/node_modules"
"$out/node_modules/.bin/tsc" -p "$out/tsconfig.json"
echo "interop-js: built"
