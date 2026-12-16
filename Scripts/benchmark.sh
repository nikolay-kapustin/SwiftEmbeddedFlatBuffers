#!/bin/sh
# Host benchmark against Google's Swift FlatBuffers (Integration/Benchmark):
# needs a local Swift 6.4 toolchain and an otherwise idle machine. The first
# run downloads google/flatbuffers into .build/benchmark; nothing is
# installed. Not part of any test profile. Prints Markdown to paste.
set -eu

root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$root"
swift build -c release --package-path Integration/Benchmark --scratch-path .build/benchmark >&2

if [ "$(uname -s)" = Darwin ]; then
  cpu=$(sysctl -n machdep.cpu.brand_string)
  os="macOS $(sw_vers -productVersion)"
else
  # ARM kernels do not always name the processor.
  cpu=$(sed -n 's/^model name[^:]*: *//p' /proc/cpuinfo | head -n 1)
  os=$(. /etc/os-release && echo "$PRETTY_NAME")
fi
echo "${cpu:-unknown CPU}, $(uname -m), $os"
swift --version 2>/dev/null | grep -m 1 'Swift version'
echo
exec .build/benchmark/release/Benchmark
