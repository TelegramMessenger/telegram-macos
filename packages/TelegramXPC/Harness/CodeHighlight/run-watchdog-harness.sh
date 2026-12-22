#!/bin/bash
set -eu
scratch="${1:?Provide a writable scratch directory}"
package_dir="$(cd "$(dirname "$0")/../.." && pwd)"
mkdir -p "$scratch"
export CLANG_MODULE_CACHE_PATH="$scratch/clang"
export SWIFTPM_MODULECACHE_OVERRIDE="$scratch/clang"
swift build --package-path "$package_dir" --scratch-path "$scratch/build" --disable-sandbox -c release --target CodeHighlightServer
binary_dir="$(swift build --package-path "$package_dir" --scratch-path "$scratch/build" --disable-sandbox -c release --show-bin-path)"
if [ -f "$binary_dir/CodeHighlightNative.o" ]; then
    modules="$binary_dir"
    native_map="$scratch/build/out/Intermediates.noindex/GeneratedModuleMaps/CodeHighlightNative.modulemap"
    memory_map="$scratch/build/out/Intermediates.noindex/GeneratedModuleMaps/BoundedMemoryNative.modulemap"
    objects=("$binary_dir/CodeHighlightNative.o" "$binary_dir/CodeHighlightCore.o" "$binary_dir/CodeHighlightXPC.o" "$binary_dir/BoundedMemoryNative.o" "$binary_dir/BoundedMemory.o")
else
    modules="$binary_dir/Modules"
    native_map="$binary_dir/CodeHighlightNative.build/module.modulemap"
    memory_map="$binary_dir/BoundedMemoryNative.build/module.modulemap"
    objects=("$binary_dir"/CodeHighlightNative.build/*.o "$binary_dir"/CodeHighlightCore.build/*.o "$binary_dir"/CodeHighlightXPC.build/*.o "$binary_dir"/BoundedMemoryNative.build/*.o "$binary_dir"/BoundedMemory.build/*.o)
fi
swiftc -O -disable-sandbox -module-name CodeHighlightWatchdogHarness -parse-as-library \
    -I "$modules" \
    -I "$package_dir/Sources/CodeHighlightNative/include" \
    -I "$package_dir/../BoundedInflate/Sources/BoundedMemoryNative/include" \
    -Xcc "-fmodule-map-file=$native_map" \
    -Xcc "-fmodule-map-file=$memory_map" \
    "$package_dir/Sources/CodeHighlightServer/CodeHighlightWatchdog.swift" \
    "$package_dir/Harness/CodeHighlight/FileMarker.swift" \
    "$package_dir/Harness/CodeHighlight/WatchdogMain.swift" \
    "${objects[@]}" \
    -lc++ -framework Foundation -framework IOSurface -framework CoreGraphics -framework CoreVideo \
    -o "$scratch/CodeHighlightWatchdogHarness"
python3 - "$scratch" <<'PY'
import json
import signal
import struct
import subprocess
import sys
import time
from pathlib import Path
scratch = Path(sys.argv[1])
results = []
for mode in ['stall', 'crash', 'nested', 'alternatives', 'repetition', 'words']:
    marker = scratch / (mode + '.marker')
    start = time.monotonic()
    process = subprocess.run([str(scratch / 'CodeHighlightWatchdogHarness'), mode, str(marker)], capture_output=True, text=True, timeout=3)
    elapsed = (time.monotonic() - start) * 1000
    value = struct.unpack('<I', marker.read_bytes()[:4])[0]
    result = dict(mode=mode, exit=process.returncode, elapsed_ms=round(elapsed, 3), marker=value)
    if process.stdout.strip(): result['output'] = process.stdout.strip()
    results.append(result)
    assert elapsed < 1500, result
    if mode == 'crash':
        assert process.returncode == -signal.SIGSEGV and value == 2, result
    elif mode == 'stall':
        assert process.returncode == 1 and value == 2, result
    else:
        assert (process.returncode == 1 and value == 2) or (process.returncode == 0 and value == 0 and process.stdout.strip() == 'native_result=-1'), result
print(json.dumps(results, indent=2))
(scratch / 'results.json').write_text(json.dumps(results, indent=2) + '\n')
PY
