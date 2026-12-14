#!/bin/sh
# Compile checks for lifetimes and API use from a separate module (host).
# Positive files must compile. Every file in Negative/ must FAIL to compile,
# and the diagnostics must contain the text after its "// EXPECT: " line,
# so a failure for an unrelated reason does not count as a pass.
set -eu

root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$root"
out=.build/compile-checks
rm -rf "$out"
mkdir -p "$out/modules"
flags="-swift-version 6 -parse-as-library -enable-experimental-feature Lifetimes"

# shellcheck disable=SC2086
swiftc $flags -module-name FlatBuffersCore -emit-module \
  -emit-module-path "$out/modules/FlatBuffersCore.swiftmodule" \
  Sources/FlatBuffersCore/*.swift
# shellcheck disable=SC2086
swiftc $flags -wmo -module-name PositiveClient -I "$out/modules" -emit-sil -o /dev/null \
  Integration/CompileChecks/Positive/*.swift
echo "compile-checks: positive ok"

failed=0
for file in Integration/CompileChecks/Negative/*.swift; do
  expect=$(sed -n 's|^// EXPECT: ||p' "$file" | head -n 1)
  if [ -z "$expect" ]; then
    echo "compile-checks: $file has no EXPECT line"; failed=1; continue
  fi
  log="$out/$(basename "$file" .swift).log"
  # shellcheck disable=SC2086
  if swiftc $flags -module-name NegativeClient -I "$out/modules" -emit-sil -o /dev/null \
       "$file" >"$log" 2>&1; then
    echo "compile-checks: $file compiled but must fail"; failed=1
  elif grep -qF -- "$expect" "$log"; then
    echo "compile-checks: $(basename "$file") rejected as expected"
  else
    echo "compile-checks: $file failed for another reason:"; cat "$log"; failed=1
  fi
done
exit "$failed"
