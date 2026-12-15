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

# Copies whatever exists of SOURCE... into $out/NAME: after a failure only a
# part of the files is there, and that part is the diagnostics.
keep() {
  name=$1
  shift
  result=0
  for item in "$@"; do
    if [ ! -e "$item" ]; then continue; fi
    mkdir -p "$out/$name" && cp -R "$item" "$out/$name/" || result=1
  done
  return "$result"
}

# Runs on every exit, so a failed profile leaves its binaries and logs too.
# The status of the run is kept; a failed copy fails a successful run.
collect() {
  status=$?
  trap - EXIT
  set +e
  copied=0
  keep interop .build/interop/swift .build/interop/js .build/interop/json || copied=1
  # One archive: flatc writes names that differ only by case (Telemetry.ts,
  # telemetry.ts), which the disk of a Mac cannot hold side by side.
  if [ -d .build/interop-js/generated ]; then
    mkdir -p "$out/interop" &&
      tar -cf "$out/interop/typescript.tar" --exclude=node_modules -C .build interop-js || copied=1
  fi
  keep union-ts .build/union-ts/in .build/union-ts/bin .build/union-ts/json .build/union-ts/ts || copied=1
  keep embedded .build/embedded/* || copied=1
  for target in wasm cortex-m0 rv32 esp32c6; do
    keep "probe-$target" ".build/probe/$target"/* || copied=1
  done
  # What the messages were made from and compared with.
  case "$profile" in
    interop|union-ts|wasm|all) keep inputs Interop/fixtures Integration/Schema || copied=1 ;;
  esac
  if [ "$copied" -ne 0 ]; then
    echo "artifacts: some files were not copied" >&2
    if [ "$status" -eq 0 ]; then status=1; fi
  fi
  if [ "$status" -eq 0 ]; then
    echo "profile $profile: OK"
  else
    echo "profile $profile: FAILED (exit $status), see artifacts/$profile/" >&2
  fi
  exit "$status"
}
trap collect EXIT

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
}

run_embedded() {
  sh Scripts/build-embedded.sh
  sh Scripts/compile-checks.sh
}

run_probe() {
  sh Scripts/build-probe.sh "$1"
}

run_union_ts() {
  sh Integration/UnionVectorTS/run.sh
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
