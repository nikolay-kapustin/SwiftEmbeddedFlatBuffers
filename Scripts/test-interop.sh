#!/bin/sh
# Swift <-> flatc exchange for every fixture case (§6.2, directions 1 and 3).
# Runs inside the Podman image, from the project root. The exchange through
# the memory of the Wasm module is part of Scripts/build-probe.sh wasm.
#
#   1. flatc -> Swift: FixtureTool reads the committed flatc binaries
#      (generate-fixtures.sh check proves they are reproducible).
#   2. Swift -> Swift: FixtureTool encodes the case and reads it back.
#   3. Swift -> flatc: flatc decodes the Swift binary to JSON; it must keep
#      every value of the JSON input (the sign of -0.0 included) and equal
#      flatc's decoding of its own binary.
#   4. Byte identity with flatc is reported, and required where the layout
#      is known to match (cases marked yes below). Elsewhere flatc shares
#      vtables, drops -0.0, orders blocks its own way or pads union vectors
#      differently.
#   5. every schema: the official JS builder -> FixtureTool, and the Swift and
#      flatc binaries -> the official JS reader (Interop/src).
# Output: .build/interop/ (FixtureTool, binaries, JSON).
set -eu

root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$root"
out=.build/interop
rm -rf "$out"
mkdir -p "$out/modules" "$out/swift" "$out/json/flatc" "$out/json/swift"

# The core as its own module; FixtureTool sees only its public API.
flags="-swift-version 6 -enable-experimental-feature Lifetimes -O"
# shellcheck disable=SC2086
swiftc $flags -parse-as-library -wmo -module-name FlatBuffersCore \
  -emit-module -emit-module-path "$out/modules/FlatBuffersCore.swiftmodule" \
  -c Sources/FlatBuffersCore/*.swift -o "$out/FlatBuffersCore.o"
# The Telemetry bindings as their own module, like generated code.
# shellcheck disable=SC2086
swiftc $flags -parse-as-library -wmo -module-name TelemetryBindings -I "$out/modules" \
  -emit-module -emit-module-path "$out/modules/TelemetryBindings.swiftmodule" \
  -c Integration/Schema/TelemetryBindings.swift -o "$out/TelemetryBindings.o"
# Schemas of the fixtures, shared with the Wasm module and the corpus.
# shellcheck disable=SC2086
swiftc $flags -parse-as-library -wmo -module-name FixtureSchemas -I "$out/modules" \
  -emit-module -emit-module-path "$out/modules/FixtureSchemas.swiftmodule" \
  -c Integration/Fixtures/FixtureSchemas.swift -o "$out/FixtureSchemas.o"
# shellcheck disable=SC2086
swiftc $flags -module-name FixtureTool -I "$out/modules" \
  Integration/Host/FixtureTool.swift Integration/Host/Stage5Cases.swift \
  "$out/FlatBuffersCore.o" "$out/TelemetryBindings.o" "$out/FixtureSchemas.o" -o "$out/FixtureTool"
tool=$out/FixtureTool

schema=Integration/Schema
fx=Interop/fixtures

# run_case NAME SCHEMA JSON-INPUT FLATC-FLAG|- BYTE-IDENTICAL(yes|no)
run_case() {
  name=$1 fbs=$2 json=$3 extra=$4 identical=$5
  if [ "$extra" = "-" ]; then extra=""; fi
  "$tool" check "$name" "$fx/$name.bin"
  "$tool" encode "$name" "$out/swift/$name.bin"
  "$tool" check "$name" "$out/swift/$name.bin"
  # shellcheck disable=SC2086
  flatc --json --strict-json --defaults-json $extra -o "$out/json/flatc" \
    "$schema/$fbs" -- "$fx/$name.bin"
  # shellcheck disable=SC2086
  flatc --json --strict-json --defaults-json $extra -o "$out/json/swift" \
    "$schema/$fbs" -- "$out/swift/$name.bin"
  python3 -I - "$name" "$fx/$json" "$out/json/flatc/$name.json" \
    "$out/json/swift/$name.json" <<'PY'
import json, math, sys
name, input_path, flatc_path, swift_path = sys.argv[1:]
given = json.load(open(input_path))
from_flatc = json.load(open(flatc_path))
from_swift = json.load(open(swift_path))

def same(a, b):
    """Equal values; floats also need the same sign, so -0.0 != 0.0."""
    if isinstance(a, float) or isinstance(b, float):
        return float(a) == float(b) and math.copysign(1, a) == math.copysign(1, b)
    return a == b

def subset(expected, actual, path):
    """Every value of the JSON input is in flatc's decoding of the Swift
    binary: objects may gain defaults, lists keep length and order."""
    if isinstance(expected, dict):
        assert isinstance(actual, dict), f"{name}: {path} is not an object"
        for key, value in expected.items():
            assert key in actual, f"{name}: {path}{key} missing"
            subset(value, actual[key], f"{path}{key}.")
    elif isinstance(expected, list):
        assert isinstance(actual, list) and len(actual) == len(expected), \
            f"{name}: {path} length {len(actual) if isinstance(actual, list) else '?'} != {len(expected)}"
        for i, (e, a) in enumerate(zip(expected, actual)):
            subset(e, a, f"{path}[{i}].")
    else:
        assert same(expected, actual), f"{name}: {path} = {actual!r}, expected {expected!r}"

subset(given, from_swift, "")
# The same document as flatc's own binary. Python == treats -0.0 as 0.0,
# which is flatc's own default rule; the sign was checked against the input.
assert from_swift == from_flatc, f"{name}: Swift and flatc binaries decode differently"
print(f"interop {name}: flatc reads the Swift binary with the expected values")
PY
  if cmp -s "$fx/$name.bin" "$out/swift/$name.bin"; then
    echo "interop $name: byte-identical to flatc"
  elif [ "$identical" = yes ]; then
    echo "interop $name: differs from flatc, identity expected" >&2
    exit 1
  else
    echo "interop $name: layout differs from flatc (expected)"
  fi
}

run_case sample Sample.fbs sample.json - yes
run_case sample_prefixed Sample.fbs sample.json --size-prefixed yes
run_case fields_values Fields.fbs fields_values.json - no
run_case fields_empty Fields.fbs fields_empty.json - yes
run_case item_v1 Evolution/ItemV1.fbs item_v1.json - yes
run_case item_v2 Evolution/ItemV2.fbs item_v2.json - yes
run_case collections Collections.fbs collections.json - no
run_case collections_prefixed Collections.fbs collections.json --size-prefixed no
run_case telemetry Telemetry.fbs telemetry.json - no
run_case telemetry_minimal Telemetry.fbs telemetry_minimal.json - no
run_case envelope_v1 Evolution/EnvelopeV1.fbs envelope_v1.json - no
run_case envelope_v2 Evolution/EnvelopeV2.fbs envelope_v2.json - no
run_case union_vector_empty UnionVector.fbs union_vector_empty.json - no
run_case union_vector_mixed UnionVector.fbs union_vector_mixed.json - no
run_case union_vector_absent UnionVector.fbs union_vector_absent.json - yes

sh Scripts/build-interop-js.sh
reference=.build/interop-js/dist/src/reference.js
mkdir -p "$out/js"
timeout 60 node "$reference" list > "$out/js/cases.txt"
[ "$(wc -l < "$out/js/cases.txt")" -eq 15 ] || { echo "interop: expected 15 JS cases" >&2; exit 1; }
while read -r name; do
  timeout 60 node "$reference" encode "$name" "$out/js/$name.bin"
  "$tool" check "$name" "$out/js/$name.bin"
  timeout 60 node "$reference" check "$name" "$out/swift/$name.bin" swift
  timeout 60 node "$reference" check "$name" "$fx/$name.bin" official
  timeout 60 node "$reference" check "$name" "$out/js/$name.bin" official
done < "$out/js/cases.txt"
echo "interop: ok"
