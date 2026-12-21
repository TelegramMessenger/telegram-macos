#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/../../.." && pwd)"
scratch="${1:?Pass a scratch directory}"
mkdir -p "$scratch"
swiftc -O -module-cache-path "$scratch/module-cache" "$root/packages/OnDeviceSpeech/Sources/OnDeviceSpeech/AudioRecording/AudioWaveform.swift" "$root/tools/tests/audio-waveform-security/AudioWaveformSecurityTests.swift" -o "$scratch/audio-waveform-security"
"$scratch/audio-waveform-security"
swiftc -Onone -sanitize=address -module-cache-path "$scratch/module-cache" "$root/packages/OnDeviceSpeech/Sources/OnDeviceSpeech/AudioRecording/AudioWaveform.swift" "$root/tools/tests/audio-waveform-security/AudioWaveformSecurityTests.swift" -o "$scratch/audio-waveform-security-asan"
"$scratch/audio-waveform-security-asan"
