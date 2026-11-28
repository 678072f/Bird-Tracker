#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
"${SWIFTC:-swiftc}" -module-cache-path "$out/cache" -swift-version 5 -D DEBUG \
  "Bird Tracker App/BirdData.swift" "Bird Tracker App/BirdSync.swift" "Bird Tracker App/AviSysImport.swift" Tests/Smoke.swift -o "$out/smoke"
"$out/smoke"
