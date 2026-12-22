#!/bin/bash
set -eu
scratch="${1:?Provide a writable scratch directory}"
package_dir="$(cd "$(dirname "$0")/../.." && pwd)"
repo_dir="$(cd "$package_dir/../.." && pwd)"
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
swiftc -O -disable-sandbox -module-name CodeHighlightFuzzHarness -parse-as-library \
    -I "$modules" -I "$package_dir/Sources/CodeHighlightNative/include" \
    -I "$package_dir/../BoundedInflate/Sources/BoundedMemoryNative/include" \
    -Xcc "-fmodule-map-file=$native_map" \
    -Xcc "-fmodule-map-file=$memory_map" \
    "$package_dir/Sources/CodeHighlightServer/CodeHighlightWatchdog.swift" \
    "$package_dir/Sources/CodeHighlightTokenizerCore/CodeHighlightTokenizer.swift" \
    "$package_dir/Harness/CodeHighlight/FileMarker.swift" \
    "$package_dir/Harness/CodeHighlight/FuzzMain.swift" "${objects[@]}" \
    -lc++ -framework Foundation -framework IOSurface -framework CoreGraphics -framework CoreVideo -o "$scratch/CodeHighlightFuzzHarness"
python3 - "$scratch" "$repo_dir/submodules/libprisma/libprisma/grammars.dat" <<'PY'
import json
import struct
import subprocess
import sys
import time
from pathlib import Path
scratch = Path(sys.argv[1])
binary = scratch / 'CodeHighlightFuzzHarness'
count = int(subprocess.check_output([str(binary), '--count'], text=True).strip())
results = []
for index in range(count):
    marker = scratch / (str(index) + '.marker')
    start = time.monotonic()
    process = subprocess.run([str(binary), str(index), str(marker), sys.argv[2]], capture_output=True, text=True, timeout=3)
    elapsed = (time.monotonic() - start) * 1000
    value = struct.unpack('<I', marker.read_bytes()[:4])[0]
    result = dict(index=index, exit=process.returncode, elapsed_ms=round(elapsed, 3), marker=value, output=process.stdout.strip())
    results.append(result)
    assert elapsed < 1500, result
    assert (process.returncode == 0 and value == 0) or (process.returncode == 1 and value == 2) or (process.returncode < 0 and value == 2), result
summary = dict(cases=count, validated=sum(' validated ' in item['output'] for item in results), rejected=sum(' rejected ' in item['output'] for item in results), watchdog=sum(item['exit'] == 1 for item in results), native_crashes=sum(item['exit'] < 0 for item in results), maximum_process_ms=max(item['elapsed_ms'] for item in results))
print(json.dumps(summary, indent=2))
(scratch / 'results.json').write_text(json.dumps(dict(summary=summary, cases=results), indent=2) + '\n')
PY
