#!/bin/sh
set -eu
cd "$(dirname "$0")"
build="$(mktemp -d)"
trap 'rm -rf "$build"' EXIT

swiftc Sources/WindowPresets/Preset.swift Tests/PresetChecks.swift -o "$build/preset-checks"
"$build/preset-checks"
