#!/bin/sh
# Entry point INSIDE the build container (started by Scripts/podman-test.sh).
# /src is the read-only project, /work a throw-away volume, /artifacts the
# only writable host directory. Copies an explicit file list (no .git, no
# local settings or secrets) and runs the requested profile.
set -eu

profile=${1:?usage: container-run.sh tools|fixtures|host|interop|embedded|wasm|cortex-m0|rv32|esp32c6|union-ts|all}
case "$profile" in
  tools|fixtures|host|interop|embedded|wasm|cortex-m0|rv32|esp32c6|union-ts|all) ;;
  *) echo "unknown profile: $profile" >&2; exit 2 ;;
esac

cd /src
tar -cf - Package.swift Sources Tests Integration Interop Scripts Containers/toolchain.lock \
  | tar -C /work -xf -
cd /work

out=/artifacts/$profile
mkdir -p "$out"

run_host() {
  python3 -I Scripts/test-check-budget.py
  swift --version
  sh Scripts/generate-fixtures.sh check
  swift build --build-tests
  swift test
  swift test -c release -Xswiftc -enable-testing
}

run_interop() {
  sh Scripts/test-interop.sh
  mkdir -p "$out/interop"
  cp -R .build/interop/swift .build/interop/json "$out/interop/"
}

run_embedded() {
  sh Scripts/build-embedded.sh
  sh Scripts/compile-checks.sh
  mkdir -p "$out/embedded"
  cp -R .build/embedded/. "$out/embedded/"
}

run_probe() {
  sh Scripts/build-probe.sh "$1"
  mkdir -p "$out/probe-$1"
  cp -R ".build/probe/$1/." "$out/probe-$1/"
}

run_union_ts() {
  sh Integration/UnionVectorTS/run.sh
  mkdir -p "$out/union-ts"
  cp -R .build/union-ts/bin .build/union-ts/json .build/union-ts/ts "$out/union-ts/"
}

run_tools() {
  flatc --version
  node --version
  qemu-system-arm --version | head -n 1
  qemu-system-riscv32 --version | head -n 1
  swift sdk list
}

case "$profile" in
  host) run_host ;;
  interop) run_interop ;;
  embedded) run_embedded ;;
  wasm|cortex-m0|rv32|esp32c6) run_probe "$profile" ;;
  union-ts) run_union_ts ;;
  tools) run_tools ;;
  fixtures) sh Scripts/generate-fixtures.sh write "$out" ;;
  all)
    run_tools
    run_host
    run_interop
    run_union_ts
    run_embedded
    run_probe wasm
    run_probe cortex-m0
    run_probe rv32
    run_probe esp32c6
    ;;
  *) echo "unknown profile: $profile" >&2; exit 2 ;;
esac
echo "profile $profile: OK"
