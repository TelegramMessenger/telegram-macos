#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/../../.." && pwd)"
scratch="${1:?Pass a scratch directory}"
mkdir -p "$scratch"
sources=("$root/packages/OnDeviceSpeech/Sources/OnDeviceSpeech/AudioRecording/AudioWaveform.swift" "$root/tools/tests/audio-waveform-security/AudioWaveformSecurityTests.swift")
flags=(-module-cache-path "$scratch/module-cache" -I "$scratch" -L "$scratch" -lStrings)
swiftc -O -module-cache-path "$scratch/module-cache" -emit-library -static -parse-as-library -module-name Strings -emit-module -emit-module-path "$scratch/Strings.swiftmodule" "$root/packages/Strings/Sources/IdentifiedEquatable/ValueEquatable.swift" -o "$scratch/libStrings.a"
swiftc -O "${flags[@]}" "${sources[@]}" -o "$scratch/audio-waveform-security"
"$scratch/audio-waveform-security"
swiftc -Onone -sanitize=address "${flags[@]}" "${sources[@]}" -o "$scratch/audio-waveform-security-asan"
"$scratch/audio-waveform-security-asan"
