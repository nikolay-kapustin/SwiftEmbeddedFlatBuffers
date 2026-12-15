#!/bin/sh
# Host benchmark (Integration/Benchmark/main.swift): needs a local Swift 6.4
# toolchain and an otherwise idle machine. Not part of any test profile.
set -eu

root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$root"
out=.build/benchmark
rm -rf "$out"
mkdir -p "$out"
flags="-swift-version 6 -enable-experimental-feature Lifetimes -O -wmo -I $out"
if [ "$(uname -s)" = Darwin ]; then flags="$flags -target $(uname -m)-apple-macosx26.0"; fi

# module NAME SOURCE
module() {
  # shellcheck disable=SC2086
  swiftc $flags -parse-as-library -module-name "$1" -emit-module \
    -emit-module-path "$out/$1.swiftmodule" -c $2 -o "$out/$1.o"
}
module FlatBuffersCore "Sources/FlatBuffersCore/*.swift"
module TelemetryBindings Integration/Schema/TelemetryBindings.swift
module FixtureSchemas Integration/Fixtures/FixtureSchemas.swift
# shellcheck disable=SC2086
swiftc $flags -module-name Benchmark Integration/Benchmark/main.swift \
  Integration/Probe/TelemetryProbe.swift Integration/Corpus/MutationCorpus.swift "$out"/*.o -o "$out/benchmark"
"$out/benchmark"
