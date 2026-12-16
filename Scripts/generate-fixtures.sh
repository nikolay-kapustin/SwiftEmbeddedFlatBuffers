#!/bin/sh
# Builds the official binary fixtures with the pinned flatc and turns them
# into Swift byte arrays for the tests. Runs inside the Podman image.
#
#   sh Scripts/generate-fixtures.sh check       # regenerate, compare with Git
#   sh Scripts/generate-fixtures.sh write DIR   # regenerate into DIR/ (same tree)
#
# Outputs (relative to the project root):
#   Interop/fixtures/*.bin                         flatc output, committed
#   Tests/FlatBuffersCoreTests/Fixtures.generated.swift
#   Integration/Benchmark/.../Telemetry_generated.swift   flatc --swift
# It also checks that flatc itself reads the old and new evolution buffers
# with the other schema version.
set -eu

mode=${1:?usage: generate-fixtures.sh check|write DIR}
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$root"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
bin="$tmp/Interop/fixtures"
swift_out="$tmp/Tests/FlatBuffersCoreTests"
google=Integration/Benchmark/Sources/Benchmark
mkdir -p "$bin" "$swift_out" "$tmp/$google" "$tmp/prefixed" "$tmp/json"

schema=Integration/Schema
fx=Interop/fixtures
flatc --binary -o "$bin" "$schema/Sample.fbs" "$fx/sample.json"
flatc --binary --size-prefixed -o "$tmp/prefixed" "$schema/Sample.fbs" "$fx/sample.json"
mv "$tmp/prefixed/sample.bin" "$bin/sample_prefixed.bin"
flatc --binary -o "$bin" "$schema/Fields.fbs" "$fx/fields_values.json" "$fx/fields_empty.json"
flatc --binary -o "$bin" "$schema/Evolution/ItemV1.fbs" "$fx/item_v1.json"
flatc --binary -o "$bin" "$schema/Evolution/ItemV2.fbs" "$fx/item_v2.json"
flatc --binary -o "$bin" "$schema/Collections.fbs" "$fx/collections.json"
flatc --binary --size-prefixed -o "$tmp/prefixed" "$schema/Collections.fbs" "$fx/collections.json"
mv "$tmp/prefixed/collections.bin" "$bin/collections_prefixed.bin"
flatc --binary -o "$bin" "$schema/Telemetry.fbs" "$fx/telemetry.json" "$fx/telemetry_minimal.json"
flatc --binary -o "$bin" "$schema/Evolution/EnvelopeV1.fbs" "$fx/envelope_v1.json"
flatc --binary -o "$bin" "$schema/Evolution/EnvelopeV2.fbs" "$fx/envelope_v2.json"
flatc --binary -o "$bin" "$schema/UnionVector.fbs" \
  "$fx/union_vector_empty.json" "$fx/union_vector_mixed.json" "$fx/union_vector_absent.json"

# Evolution through flatc: each version decodes the other's buffer.
mkdir -p "$tmp/json/v1" "$tmp/json/v2"
flatc --json --strict-json --defaults-json -o "$tmp/json/v1" \
  "$schema/Evolution/ItemV1.fbs" -- "$bin/item_v2.bin"
flatc --json --strict-json --defaults-json -o "$tmp/json/v2" \
  "$schema/Evolution/ItemV2.fbs" -- "$bin/item_v1.bin"
python3 -I - "$tmp/json" <<'PY'
import json, sys
base = sys.argv[1]
old_reads_new = json.load(open(f"{base}/v1/item_v2.json"))
new_reads_old = json.load(open(f"{base}/v2/item_v1.json"))
assert old_reads_new == {"a": 3, "b": 4}, old_reads_new
assert new_reads_old == {"a": 1, "b": 2, "c": 7, "d": None}, new_reads_old
print("fixtures: flatc evolution V1<->V2 ok")
PY

# Enum and union evolution: the new schema reads the old buffer. flatc cannot
# print a new buffer with the old schema at all (an unknown enum value or
# union tag has no name in JSON); the Swift tests check that direction.
mkdir -p "$tmp/json/e1" "$tmp/json/e2"
flatc --json --strict-json --defaults-json -o "$tmp/json/e2" \
  "$schema/Evolution/EnvelopeV2.fbs" -- "$bin/envelope_v1.bin"
if flatc --json --strict-json -o "$tmp/json/e1" \
     "$schema/Evolution/EnvelopeV1.fbs" -- "$bin/envelope_v2.bin" >"$tmp/json/e1.log" 2>&1; then
  echo "fixtures: flatc printed envelope_v2 with V1, expected a refusal" >&2; exit 1
fi
grep -q "unknown enum value" "$tmp/json/e1.log"
python3 -I - "$tmp/json" <<'PY'
import json, sys
new_reads_old = json.load(open(f"{sys.argv[1]}/e2/envelope_v1.json"))
assert new_reads_old == {"level": "High", "message_type": "Ping", "message": {"seq": 1},
    "messages_type": ["Ping", "Ping"], "messages": [{"seq": 2}, {"seq": 3}],
    "priority": 5}, new_reads_old
print("fixtures: flatc envelope V2 reads V1 ok, V1 refuses to print V2 (unknown enum value)")
PY

python3 -I Scripts/fixtures-to-swift.py "$bin" > "$swift_out/Fixtures.generated.swift"
flatc --swift -o "$tmp/$google" "$schema/Telemetry.fbs"

case "$mode" in
  check)
    status=0
    for f in "$bin"/*.bin; do
      name=$(basename "$f")
      cmp -s "$f" "$fx/$name" || { echo "fixtures: $fx/$name differs or is missing"; status=1; }
    done
    for f in "$fx"/*.bin; do
      [ -e "$bin/$(basename "$f")" ] || { echo "fixtures: stale $f"; status=1; }
    done
    cmp -s "$swift_out/Fixtures.generated.swift" Tests/FlatBuffersCoreTests/Fixtures.generated.swift \
      || { echo "fixtures: Fixtures.generated.swift differs"; status=1; }
    cmp -s "$tmp/$google/Telemetry_generated.swift" "$google/Telemetry_generated.swift" \
      || { echo "fixtures: $google/Telemetry_generated.swift differs"; status=1; }
    [ "$status" -eq 0 ] && echo "fixtures: reproducible, match the committed files"
    exit "$status"
    ;;
  write)
    dest=${2:?write needs a destination directory}
    mkdir -p "$dest"
    cp -R "$tmp/Interop" "$tmp/Tests" "$tmp/Integration" "$dest/"
    echo "fixtures: written to $dest"
    ;;
  *) echo "unknown mode: $mode" >&2; exit 2 ;;
esac
