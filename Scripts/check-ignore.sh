#!/bin/sh
# Checks the rules of .gitignore with `git check-ignore --no-index`, which
# judges a path by the rules alone, even when it is tracked or absent. Needs
# only git and a checkout; CI runs it before anything is built.
#
#   1. Every tracked file is visible: no rule hides a file that belongs here.
#   2. Build products, secrets and local files are ignored.
#   3. Files that look similar but belong in the repository are visible.
set -eu

root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$root"
failed=0

# A user's global excludes must not decide.
check() { git -c core.excludesFile=/dev/null check-ignore --no-index "$@"; }

# expect ignored|visible PATH...
expect() {
  want=$1
  shift
  for path in "$@"; do
    code=0
    check -q -- "$path" || code=$?
    case "$code" in
      0) is=ignored ;;
      1) is=visible ;;
      *) echo "check-ignore: git failed on $path (exit $code)" >&2; exit 1 ;;
    esac
    if [ "$is" != "$want" ]; then
      echo "check-ignore: $path is $is, expected $want" >&2
      failed=1
    fi
  done
}

files=$(git ls-files)
[ -n "$files" ] || { echo "check-ignore: no tracked files" >&2; exit 1; }
code=0
hidden=$(printf '%s\n' "$files" | check --stdin) || code=$?
case "$code" in
  0) echo "check-ignore: tracked but ignored:" >&2; printf '%s\n' "$hidden" >&2; failed=1 ;;
  1) ;;
  *) echo "check-ignore: git failed (exit $code)" >&2; exit 1 ;;
esac

expect ignored \
  .build/x a.xcresult/x a.dSYM/x Packages/x DerivedData/x xcuserdata/x a.xcuserstate a.profraw a.profdata \
  .swiftpm/xcode/x .swiftpm/configuration/x \
  node_modules/x Interop/node_modules/x Interop/generated/x.ts Interop/dist/x.js a.tsbuildinfo .npm/x .cache/x \
  artifacts/all/x artifacts/x out/x coverage/x test-results/x \
  a.o a.elf a.map a.wasm a.hex a.bin Interop/sample.bin Integration/Wasm/exchange.wasm \
  .env .env.local .npmrc a.pem a.key a.p12 a.pfx \
  .local/x .podman/x tmp/x a.log .agents/x .DS_Store ._x .idea/x .vscode/x a.swp a~

expect visible \
  .gitignore .env.example .github/workflows/ci.yml README.md LICENSE Package.swift \
  Containers/Containerfile Containers/toolchain.lock Containers/js/package-lock.json \
  Interop/fixtures/new.bin Interop/fixtures/nested/new.bin Interop/fixtures/new.json Interop/src/new.ts \
  Integration/Schema/New.fbs Integration/Schema/Evolution/New.fbs Integration/MCU/new/linker.ld \
  Integration/Fixtures/New.swift Sources/FlatBuffersCore/New.swift Tests/FlatBuffersCoreTests/New.swift Scripts/new.sh

[ "$failed" -eq 0 ] || exit 1
echo "check-ignore: ok"
