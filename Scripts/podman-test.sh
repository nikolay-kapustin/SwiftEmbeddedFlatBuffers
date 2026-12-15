#!/bin/sh
# Runs a test profile in a disposable Podman container. Nothing is installed
# on the host: every tool comes from the image built from Containers/.
#
#   sh Scripts/podman-test.sh image      # build the image from Containers/
#   sh Scripts/podman-test.sh fixtures   # regenerate flatc fixtures into artifacts/fixtures/
#   sh Scripts/podman-test.sh host       # Linux debug/release `swift test`
#   sh Scripts/podman-test.sh interop    # FixtureTool <-> flatc for every fixture
#   sh Scripts/podman-test.sh union-ts   # union vectors: core <-> flatc <-> TypeScript
#   sh Scripts/podman-test.sh embedded   # 3 triples, -no-allocations, lifetime checks
#   sh Scripts/podman-test.sh wasm       # probe in Node.js, exchange with JS
#   sh Scripts/podman-test.sh cortex-m0  # probe in qemu-system-arm -M microbit
#   sh Scripts/podman-test.sh rv32       # probe in qemu-system-riscv32 -M virt
#   sh Scripts/podman-test.sh esp32c6    # board image, built and audited only (see Scripts/esp32c6-run.py)
#   sh Scripts/podman-test.sh all        # everything above (image must exist)
#
# Tests run with --network=none, read-only sources, no privileges, and write
# only to artifacts/<profile>/. The per-run volume is removed on any exit.
set -eu

profile=${1:?usage: podman-test.sh image|tools|fixtures|host|interop|embedded|wasm|cortex-m0|rv32|esp32c6|union-ts|all}
# Whitelist before any file operation: the name becomes a path below.
case "$profile" in
  image|tools|fixtures|host|interop|embedded|wasm|cortex-m0|rv32|esp32c6|union-ts|all) ;;
  *) echo "unknown profile: $profile" >&2; exit 2 ;;
esac
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$root"
. Containers/toolchain.lock
image=${FBE_IMAGE:-localhost/flatbuffers-embedded:dev}
# Native architecture of the Podman machine; the base image is multi-arch.
platform=${FBE_PLATFORM:-linux/$(podman info --format '{{.Host.Arch}}')}

if [ "$profile" = image ]; then
  exec podman build --platform "$platform" --build-arg BASE_IMAGE="$BASE_IMAGE" \
    -t "$image" -f Containers/Containerfile Containers
fi

if ! podman image exists "$image"; then
  echo "image $image not found: run 'sh Scripts/podman-test.sh image' first" >&2
  exit 1
fi

volume="fbe-run-$$-$(date +%s)"
podman volume create "$volume" >/dev/null
cleanup() { podman volume rm -f "$volume" >/dev/null 2>&1 || true; }
trap cleanup EXIT
trap 'cleanup; exit 130' INT TERM

mkdir -p artifacts
rm -rf "artifacts/$profile"

podman run --rm --pull=never --network=none --platform "$platform" \
  --cap-drop=all --security-opt=no-new-privileges \
  -v "$root:/src:ro" \
  -v "$volume:/work" \
  -v "$root/artifacts:/artifacts" \
  -w /work "$image" sh /src/Scripts/container-run.sh "$profile"
