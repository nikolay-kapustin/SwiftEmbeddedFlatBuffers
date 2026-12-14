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
mkdir -p "$bin" "$swift_out" "$tmp/prefixed" "$tmp/json"

schema=Integration/Schema
fx=Interop/fixtures
flatc --binary -o "$bin" "$schema/Sample.fbs" "$fx/sample.json"
flatc --binary --size-prefixed -o "$tmp/prefixed" "$schema/Sample.fbs" "$fx/sample.json"
mv "$tmp/prefixed/sample.bin" "$bin/sample_prefixed.bin"
flatc --binary -o "$bin" "$schema/Fields.fbs" "$fx/fields_values.json" "$fx/fields_empty.json"
flatc --binary -o "$bin" "$schema/Evolution/ItemV1.fbs" "$fx/item_v1.json"
flatc --binary -o "$bin" "$schema/Evolution/ItemV2.fbs" "$fx/item_v2.json"
flatc --binary -o "$bin" "$schema/Collections.fbs" "$fx/collections.json"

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

python3 -I Scripts/fixtures-to-swift.py "$bin" > "$swift_out/Fixtures.generated.swift"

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
    [ "$status" -eq 0 ] && echo "fixtures: reproducible, match the committed files"
    exit "$status"
    ;;
  write)
    dest=${2:?write needs a destination directory}
    mkdir -p "$dest"
    cp -R "$tmp/Interop" "$tmp/Tests" "$dest/"
    echo "fixtures: written to $dest"
    ;;
  *) echo "unknown mode: $mode" >&2; exit 2 ;;
esac
