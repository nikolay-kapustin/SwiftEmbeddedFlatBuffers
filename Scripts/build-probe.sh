#!/bin/sh
# Builds and runs the stage-1 smoke probe for one target inside the build
# image: wasm | cortex-m0 | rv32 | esp32c6. Links the separately compiled embedded core
# with a client module, audits the final image (no undefined symbols, no
# allocator) and runs it (Node.js or QEMU) with a time limit. The esp32c6
# image is only built and audited here: Scripts/esp32c6-run.py loads it into
# the RAM of a real board.
# Output: .build/probe/<target>/ (ELF/wasm, link map, nm, logs).
set -eu

target=${1:?usage: build-probe.sh wasm|cortex-m0|rv32|esp32c6}
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$root"

case "$target" in
  wasm) triple=wasm32-unknown-none-wasm ;;
  cortex-m0) triple=armv6m-none-none-eabi ;;
  rv32|esp32c6) triple=riscv32-none-none-eabi ;;
  *) echo "unknown probe target: $target" >&2; exit 2 ;;
esac

# RV32 configuration, the same for QEMU virt and the ESP32-C6 (RV32IMAC).
RV32_MARCH=${RV32_MARCH:-rv32imac_zicsr}
RV32_MABI=${RV32_MABI:-ilp32}

dir=.build/probe/$target
rm -rf "$dir"
mkdir -p "$dir/modules"

extra_swift=""
if [ "$triple" = riscv32-none-none-eabi ]; then
  extra_swift="-Xcc -march=$RV32_MARCH -Xcc -mabi=$RV32_MABI"
fi
export EMBEDDED_EXTRA_FLAGS="$extra_swift"
TRIPLES=$triple sh Scripts/build-embedded.sh

core=.build/embedded/$triple
common="-swift-version 6 -parse-as-library -enable-experimental-feature Embedded -enable-experimental-feature Lifetimes -wmo -Osize -no-allocations -Xfrontend -function-sections"
# The Telemetry bindings as their own module, like generated code.
# shellcheck disable=SC2086
swiftc $common $extra_swift -target "$triple" -module-name TelemetryBindings -I "$core/modules" \
  -emit-module -emit-module-path "$dir/modules/TelemetryBindings.swiftmodule" \
  -c Integration/Schema/TelemetryBindings.swift -o "$dir/TelemetryBindings.o"
# Schemas of the fixtures, shared with the host tool.
# shellcheck disable=SC2086
swiftc $common $extra_swift -target "$triple" -module-name FixtureSchemas -I "$core/modules" -I "$dir/modules" \
  -emit-module -emit-module-path "$dir/modules/FixtureSchemas.swiftmodule" \
  -c Integration/Fixtures/FixtureSchemas.swift -o "$dir/FixtureSchemas.o"
# The corrupted-message corpus, the same module as in the host tests.
# shellcheck disable=SC2086
swiftc $common $extra_swift -target "$triple" -module-name MutationCorpus -I "$core/modules" -I "$dir/modules" \
  -emit-module -emit-module-path "$dir/modules/MutationCorpus.swiftmodule" \
  -c Integration/Corpus/MutationCorpus.swift -o "$dir/MutationCorpus.o"
probe_sources="Integration/Probe/Probe.swift Integration/Probe/TelemetryProbe.swift"
if [ "$target" = esp32c6 ]; then probe_sources="$probe_sources Integration/Probe/VerifyBench.swift"; fi
# shellcheck disable=SC2086
swiftc $common $extra_swift -target "$triple" -module-name Probe -I "$core/modules" -I "$dir/modules" \
  -c $probe_sources -o "$dir/Probe.o"

# Its own object, so that an image can be linked without the corpus.
# shellcheck disable=SC2086
swiftc $common $extra_swift -target "$triple" -module-name CorpusProbe -I "$core/modules" -I "$dir/modules" \
  -c Integration/Probe/CorpusProbe.swift -o "$dir/CorpusProbe.o"

code_objects="$dir/Probe.o $dir/TelemetryBindings.o $core/FlatBuffersCore.o $dir/runtime.o"
objects="$code_objects $dir/CorpusProbe.o $dir/MutationCorpus.o $dir/FixtureSchemas.o $dir/corpus.o"
# MCU images also link the stack meter (Integration/MCU/support/stack.c).
mcu_objects="$objects $dir/stack.o"
cflags="-Os -ffreestanding -fno-builtin -ffunction-sections -fdata-sections -Wall -Werror"

case "$target" in
  wasm)
    # shellcheck disable=SC2086
    clang --target=wasm32-unknown-unknown $cflags -std=c23 -c Integration/MCU/support/corpus.c -o "$dir/corpus.o"
    # shellcheck disable=SC2086
    clang --target=wasm32-unknown-unknown $cflags -c Integration/MCU/support/runtime.c -o "$dir/runtime.o"
    # shellcheck disable=SC2086
    wasm-ld --no-entry --export-memory --export=fb_probe --export=fb_probe_large_struct --export=fb_probe_telemetry \
      --export=fb_corpus_case --export=fb_corpus_value --gc-sections \
      -Map="$dir/probe.map" -o "$dir/probe.wasm" $objects
    image=$dir/probe.wasm
    ;;
  cortex-m0)
    arm="--target=armv6m-none-eabi -mcpu=cortex-m0 -mthumb"
    # shellcheck disable=SC2086
    clang $arm $cflags -std=c23 -c Integration/MCU/support/corpus.c -o "$dir/corpus.o"
    # shellcheck disable=SC2086
    clang $arm $cflags -c Integration/MCU/support/runtime.c -o "$dir/runtime.o"
    # shellcheck disable=SC2086
    clang $arm $cflags -c Integration/MCU/support/stack.c -o "$dir/stack.o"
    # shellcheck disable=SC2086
    clang $arm -c Integration/MCU/cortex-m0/startup.S -o "$dir/startup.o"
    # shellcheck disable=SC2086
    ld.lld -T Integration/MCU/cortex-m0/link.ld --gc-sections -Map="$dir/probe.map" \
      -o "$dir/probe.elf" "$dir/startup.o" $mcu_objects
    image=$dir/probe.elf
    mcu_flags=$arm start_objects=$dir/startup.o
    ;;
  rv32)
    rv="--target=riscv32-unknown-elf -march=$RV32_MARCH -mabi=$RV32_MABI"
    # shellcheck disable=SC2086
    clang $rv $cflags -std=c23 -c Integration/MCU/support/corpus.c -o "$dir/corpus.o"
    # shellcheck disable=SC2086
    clang $rv $cflags -c Integration/MCU/support/runtime.c -o "$dir/runtime.o"
    # shellcheck disable=SC2086
    clang $rv $cflags -c Integration/MCU/support/stack.c -o "$dir/stack.o"
    # shellcheck disable=SC2086
    clang $rv -c Integration/MCU/rv32/startup.S -o "$dir/startup.o"
    # shellcheck disable=SC2086
    ld.lld -T Integration/MCU/rv32/link.ld --gc-sections -Map="$dir/probe.map" \
      -o "$dir/probe.elf" "$dir/startup.o" $mcu_objects
    image=$dir/probe.elf
    mcu_flags=$rv start_objects=$dir/startup.o
    ;;
  esp32c6)
    rv="--target=riscv32-unknown-elf -march=$RV32_MARCH -mabi=$RV32_MABI"
    # shellcheck disable=SC2086
    clang $rv $cflags -std=c23 -c Integration/MCU/support/corpus.c -o "$dir/corpus.o"
    # shellcheck disable=SC2086
    clang $rv $cflags -c Integration/MCU/support/runtime.c -o "$dir/runtime.o"
    # shellcheck disable=SC2086
    clang $rv $cflags -DFB_BOARD -c Integration/MCU/support/stack.c -o "$dir/stack.o"
    # shellcheck disable=SC2086
    clang $rv $cflags -c Integration/MCU/esp32c6/board.c -o "$dir/board.o"
    # shellcheck disable=SC2086
    clang $rv -c Integration/MCU/esp32c6/startup.S -o "$dir/startup.o"
    # shellcheck disable=SC2086
    ld.lld -T Integration/MCU/esp32c6/link.ld --gc-sections -Map="$dir/probe.map" \
      -o "$dir/probe.elf" "$dir/startup.o" "$dir/board.o" $mcu_objects
    image=$dir/probe.elf
    mcu_flags="$rv -DFB_BOARD" start_objects="$dir/startup.o $dir/board.o"
    ;;
esac

# The same image without the corrupted-message corpus: its .text is the code
# size of the library, the bindings and the probes (Integration/targets.md).
if [ "$target" != wasm ]; then
  # shellcheck disable=SC2086
  clang $mcu_flags $cflags -DFB_NO_CORPUS -c Integration/MCU/support/stack.c -o "$dir/stack-code.o"
  # shellcheck disable=SC2086
  ld.lld -T "Integration/MCU/$target/link.ld" --gc-sections -Map="$dir/code.map" \
    -o "$dir/code.elf" $start_objects $code_objects "$dir/stack-code.o"
  llvm-nm "$dir/code.elf" > "$dir/code-nm.txt"
  if ! grep -qw fb_probe_telemetry "$dir/code-nm.txt" || grep -i corpus "$dir/code-nm.txt"; then
    echo "audit: code.elf lacks the probes or still contains the corpus"; exit 1
  fi
  llvm-objdump -h "$dir/code.elf" > "$dir/code-sections.txt"
  awk -v t="$target" '$2 ~ /^\.(text|data|bss)$/ { printf "size %s %s: %s\n", t, $2, $3 }' "$dir/code-sections.txt" |
    while read -r a b c hex; do echo "$a $b $c $((0x$hex)) bytes"; done
fi
if [ "$target" = esp32c6 ]; then python3 Scripts/check-budget.py code "$dir/code-sections.txt"; fi

# --- Audit of the final image -------------------------------------------
# Any tool failure stops the audit: an unreadable symbol table is not "clean".
if ! llvm-nm "$image" > "$dir/nm.txt" 2> "$dir/nm.err"; then
  echo "audit: llvm-nm failed on $image:"; cat "$dir/nm.err"; exit 1
fi
# A missing entry point means the table is not the one we expect to audit.
if ! grep -qw fb_probe "$dir/nm.txt"; then
  echo "audit: fb_probe not found in the symbol table of $image"; exit 1
fi
if [ "$target" != wasm ]; then
  if ! undefined=$(llvm-nm -u "$image"); then
    echo "audit: llvm-nm -u failed on $image"; exit 1
  fi
  if [ -n "$undefined" ]; then
    echo "audit: undefined symbols in $image:"; echo "$undefined"; exit 1
  fi
fi
allocators='(_?malloc|_?calloc|_?realloc|_?free|_?posix_memalign|_?aligned_alloc|swift_allocObject|swift_slowAlloc|swift_allocBox|swift_allocEmptyBox)'
if grep -Ew "$allocators" "$dir/nm.txt"; then
  echo "audit: allocator symbol present in $image"; exit 1
fi
echo "audit: $target image has no undefined or allocator symbols"

# Section sizes and the largest symbols, for the code-size budget.
if ! llvm-nm -S --size-sort "$image" > "$dir/symbol-sizes.txt" 2> "$dir/sizes.err"; then
  echo "audit: llvm-nm -S failed on $image:"; cat "$dir/sizes.err"; exit 1
fi

# The stack meter paints RAM from __bss_end up to the stack: no allocated
# section may lie there (an orphan .got once did, and painting broke it).
if [ "$target" != wasm ]; then
  llvm-objdump -h "$image" > "$dir/sections.txt"
  bss_end=$(awk '$NF == "__bss_end" { print $1 }' "$dir/nm.txt")
  if ! python3 - "$dir/sections.txt" "$bss_end" "$target" <<'PY'
import sys
lines = open(sys.argv[1]).read().splitlines()
bss_end = int(sys.argv[2], 16)
ram = {"cortex-m0": (0x20000000, 0x20004000), "rv32": (0x80000000, 0x80020000),
       "esp32c6": (0x40800000, 0x40820000)}[sys.argv[3]]
bad = []
for line in lines:
    parts = line.split()
    # Idx Name Size VMA [LMA] Type
    if len(parts) < 4 or not parts[0].isdigit() or parts[2] == "00000000":
        continue
    name, size, vma = parts[1], int(parts[2], 16), int(parts[3], 16)
    if ram[0] <= vma < ram[1] and vma + size > bss_end:
        bad.append(f"{name} at 0x{vma:08x}+{size}")
if bad:
    print(f"audit: sections above __bss_end=0x{bss_end:08x}: {', '.join(bad)}")
    sys.exit(1)
PY
  then exit 1; fi
fi

# Both measured entry points must report their stack peak.
require_stack_report() {
  for entry in fb_probe fb_probe_large_struct fb_probe_telemetry; do
    if ! grep -q "^stack $entry: [0-9]* bytes" "$dir/run.log"; then
      echo "$target: no stack report for $entry"; exit 1
    fi
  done
}

# --- Run ----------------------------------------------------------------
case "$target" in
  wasm)
    # No pipe: the exit status must be node's, not tee's.
    timeout 300 node Integration/Wasm/run-probe.mjs "$image" > "$dir/run.log" 2>&1 && status=0 || status=$?
    cat "$dir/run.log"
    if [ "$status" -ne 0 ]; then echo "wasm: FAIL (node exit $status)"; exit 1; fi

    # The exchange module (§4.6): its own image, so that the probe stays as is.
    # shellcheck disable=SC2086
    swiftc $common -target "$triple" -module-name WasmExchange -I "$core/modules" -I "$dir/modules" \
      -c Integration/Wasm/Exports.swift Integration/Wasm/WasmFixtures.swift Integration/Probe/TelemetryProbe.swift -o "$dir/WasmExchange.o"
    # shellcheck disable=SC2086
    clang --target=wasm32-unknown-unknown $cflags -c Integration/Wasm/exports.c -o "$dir/exports.o"
    exports=""
    for name in buffer_ptr capacity encode result_ptr result_len verify check; do exports="$exports --export=fb_$name"; done
    # shellcheck disable=SC2086
    wasm-ld --no-entry --export-memory $exports --gc-sections -Map="$dir/exchange.map" -o "$dir/exchange.wasm" \
      "$dir/WasmExchange.o" "$dir/exports.o" "$dir/FixtureSchemas.o" "$dir/TelemetryBindings.o" "$core/FlatBuffersCore.o" "$dir/runtime.o"
    llvm-nm "$dir/exchange.wasm" > "$dir/exchange-nm.txt"
    if ! grep -qw fb_encode "$dir/exchange-nm.txt" || grep -Ew "$allocators" "$dir/exchange-nm.txt"; then
      echo "audit: exchange.wasm is unreadable or has an allocator"; exit 1
    fi
    sh Scripts/build-interop-js.sh
    timeout 300 node .build/interop-js/dist/src/wasm.js "$dir/exchange.wasm" Interop/fixtures
    ;;
  cortex-m0)
    # Vector table at 0: initial SP inside RAM, Reset handler with Thumb bit.
    llvm-objdump -s -j .vectors "$image" > "$dir/vectors.txt"
    llvm-objcopy -O binary --only-section=.vectors "$image" "$dir/vectors.bin"
    python3 - "$dir/vectors.bin" <<'PY'
import struct, sys
out = open(sys.argv[1], "rb").read()
sp, reset = struct.unpack_from("<II", out, 0)
assert 0x20000000 < sp <= 0x20004000 and sp % 8 == 0, hex(sp)
assert reset & 1 == 1, "Reset handler without Thumb bit: " + hex(reset)
print(f"vectors: SP=0x{sp:08x} Reset=0x{reset:08x} (Thumb)")
PY
    llvm-objdump -d --triple=thumbv6m-none-eabi "$image" > "$dir/disasm.txt"
    timeout 300 qemu-system-arm -M microbit -nographic -monitor none -serial none \
      -semihosting-config enable=on,target=native -kernel "$image" > "$dir/run.log" 2>&1 \
      && status=0 || status=$?
    cat "$dir/run.log"
    if [ "$status" -ne 0 ]; then echo "cortex-m0: FAIL (qemu exit $status)"; exit 1; fi
    echo "cortex-m0: PASS (fb_probe(41) == 42, semihosting exit 0)"
    require_stack_report
    ;;
  rv32)
    # ISA/ABI record of the image (the Swift image ships no llvm-readelf).
    llvm-objdump -s -j .riscv.attributes "$image" > "$dir/attributes.txt"
    if ! grep -q "rv32" "$dir/attributes.txt"; then
      echo "rv32: .riscv.attributes missing or without an arch string"; exit 1
    fi
    llvm-objdump -d "$image" > "$dir/disasm.txt"
    timeout 300 qemu-system-riscv32 -M virt -bios none -nographic -monitor none -serial stdio \
      -kernel "$image" > "$dir/run.log" 2>&1 && status=0 || status=$?
    cat "$dir/run.log"
    if [ "$status" -ne 0 ]; then echo "rv32: FAIL (qemu exit $status)"; exit 1; fi
    echo "rv32: PASS (fb_probe(41) == 42, test finisher 0x5555)"
    require_stack_report
    # The same Swift code as on the ESP32-C6: the board's limit, checked early.
    python3 Scripts/check-budget.py stack "$dir/run.log"
    ;;
  esp32c6)
    llvm-objdump -d "$image" > "$dir/disasm.txt"
    echo "esp32c6: built, not run (no board in the container)"
    ;;
esac
