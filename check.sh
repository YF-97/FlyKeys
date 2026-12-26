#!/bin/bash
set -eu
cd "$(dirname "$0")"
mkdir -p scratch
args=()
if [ -f .overlay.json ]; then args=(-vfsoverlay "$PWD/.overlay.json"); fi
for name in Test Integration; do
    swiftc "${args[@]}" -module-cache-path "${CACHE:-$PWD/.cache}" -target arm64-apple-macos13.0 Link.swift Edges.swift Pair.swift "$name.swift" -o scratch/"$name"
    scratch/"$name"
done
sed '/^extension Tool/,$d' Control.swift > scratch/turns.swift
cat Tests/HandoffTests.swift >>scratch/turns.swift
swiftc "${args[@]}" -module-cache-path "${CACHE:-$PWD/.cache}" -target arm64-apple-macos13.0 scratch/turns.swift -o scratch/turns
scratch/turns
swiftc "${args[@]}" -module-cache-path "${CACHE:-$PWD/.cache}" -target arm64-apple-macos13.0 Edges.swift Motion.swift Tests/MotionTests.swift -o scratch/motion
scratch/motion
swiftc "${args[@]}" -module-cache-path "${CACHE:-$PWD/.cache}" -target arm64-apple-macos13.0 Edges.swift Tests/EdgeTests.swift -o scratch/edges
scratch/edges
swiftc "${args[@]}" -module-cache-path "${CACHE:-$PWD/.cache}" -target arm64-apple-macos13.0 Input.swift Tests/TransferTests.swift -o scratch/transfer
scratch/transfer
swiftc "${args[@]}" -module-cache-path "${CACHE:-$PWD/.cache}" -target arm64-apple-macos13.0 -Osize Edges.swift Motion.swift Tests/TraceStressTests.swift -o scratch/traceStress
scratch/traceStress
