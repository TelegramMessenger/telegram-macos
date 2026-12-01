#!/bin/bash
set -euo pipefail
if [ "$#" -ne 1 ]; then
    echo "Usage: signed-run.sh OUTPUT_DIRECTORY" >&2
    exit 64
fi
if [ -z "${IMAGE_LAB_SIGN_IDENTITY:-}" ]; then
    echo "IMAGE_LAB_SIGN_IDENTITY must name the driver's signing identity" >&2
    exit 64
fi
if [ "$IMAGE_LAB_SIGN_IDENTITY" = "-" ]; then
    echo "IMAGE_LAB_SIGN_IDENTITY cannot use ad-hoc signing" >&2
    exit 64
fi
unset MEDIA_LAB_FAULT_INJECTION
unset MEDIA_THUMBNAIL_BASELINE_DIR
export MEDIA_BACKEND_SKIP_SURFACE_TESTS=0
lab_dir="$(cd "$(dirname "$0")" && pwd)"
repo_dir="$(cd "$lab_dir/../../.." && pwd)"
mkdir -p "$1"
output_dir="$(cd "$1" && pwd)"
export CLANG_MODULE_CACHE_PATH="$output_dir/clang"
export SWIFTPM_MODULECACHE_OVERRIDE="$output_dir/clang"
python3 "$lab_dir/run_production_scenarios.py" --preflight "$output_dir"
python3 "$repo_dir/tools/tests/media-production/test_phase1_scope.py" > "$output_dir/phase-one-scope.log" 2>&1
python3 "$lab_dir/test_lease_lifetime.py" > "$output_dir/lease-lifetime-tests.log" 2>&1
python3 "$lab_dir/test_round8.py" > "$output_dir/round8-tests.log" 2>&1
python3 "$lab_dir/prepare_renderer.py" --check > "$output_dir/renderer-identity.log" 2>&1
python3 "$lab_dir/prepare_input.py" --check > "$output_dir/input-identity.log" 2>&1
python3 "$lab_dir/test_encrypted_input.py" > "$output_dir/encrypted-input-tests.log" 2>&1
python3 "$repo_dir/tools/tests/gif-player-lifecycle/test_teardown.py" > "$output_dir/gif-teardown-tests.log" 2>&1
python3 "$lab_dir/test_playback_pacing.py" > "$output_dir/playback-pacing-tests.log" 2>&1
python3 "$lab_dir/test_webm_initialization.py" > "$output_dir/webm-initialization-tests.log" 2>&1
python3 "$lab_dir/test_webm_fps.py" > "$output_dir/webm-fps-tests.log" 2>&1
python3 "$lab_dir/test_client_open.py" > "$output_dir/client-open-tests.log" 2>&1
python3 "$lab_dir/test_watchdog_quarantine.py" > "$output_dir/watchdog-quarantine-tests.log" 2>&1
python3 "$repo_dir/tools/tests/media-production/test_chunk_reader.py" > "$output_dir/chunk-admission-tests.log" 2>&1
python3 "$repo_dir/tools/tests/media-thumbnails/test_metadata.py" > "$output_dir/thumbnail-metadata-tests.log" 2>&1
python3 "$repo_dir/tools/tests/media-thumbnails/test_release_review.py" > "$output_dir/thumbnail-release-review-tests.log" 2>&1
python3 "$repo_dir/tools/tests/media-thumbnails/test_stream_memory.py" > "$output_dir/stream-memory-tests.log" 2>&1
python3 "$repo_dir/tools/tests/media-thumbnails/test_render_budget.py" > "$output_dir/thumbnail-render-budget-tests.log" 2>&1
python3 "$repo_dir/tools/tests/media-thumbnails/test_round5.py" > "$output_dir/thumbnail-round5-tests.log" 2>&1
python3 "$repo_dir/tools/tests/media-thumbnails/test_round4.py" > "$output_dir/thumbnail-round4-tests.log" 2>&1
python3 "$repo_dir/tools/tests/media-thumbnails/test_round3_review.py" > "$output_dir/thumbnail-round3-review-tests.log" 2>&1
python3 "$repo_dir/tools/tests/media-thumbnails/test_round2_review.py" > "$output_dir/thumbnail-round2-review-tests.log" 2>&1
python3 "$repo_dir/tools/tests/media-thumbnails/test_review.py" > "$output_dir/thumbnail-review-tests.log" 2>&1
python3 "$repo_dir/tools/tests/media-thumbnails/test_input.py" > "$output_dir/thumbnail-input-tests.log" 2>&1
python3 "$repo_dir/tools/tests/media-thumbnails/test_admission.py" > "$output_dir/thumbnail-admission-tests.log" 2>&1
python3 "$repo_dir/tools/tests/media-thumbnails/test_geometry.py" > "$output_dir/thumbnail-geometry-tests.log" 2>&1
python3 "$repo_dir/tools/tests/media-thumbnails/test_routing.py" > "$output_dir/thumbnail-routing-tests.log" 2>&1
python3 "$repo_dir/tools/tests/media-thumbnails/run-gallery.py" > "$output_dir/thumbnail-gallery-tests.log" 2>&1
python3 "$repo_dir/tools/tests/media-thumbnails/run-lifecycle.py" > "$output_dir/thumbnail-lifecycle-tests.log" 2>&1
python3 "$lab_dir/test_memory_budget.py" > "$output_dir/memory-budget-tests.log" 2>&1
python3 "$lab_dir/test_thumbnail_slice.py" > "$output_dir/thumbnail-budget-tests.log" 2>&1
python3 "$lab_dir/test_slice.py" > "$output_dir/slice-tests.log" 2>&1
python3 "$lab_dir/test_media_p3_gate.py" > "$output_dir/media-p3-gate-tests.log" 2>&1
python3 "$lab_dir/test_production_runner.py" > "$output_dir/production-runner-tests.log" 2>&1
python3 "$lab_dir/test_webm_grid_memory.py" > "$output_dir/webm-grid-memory-tests.log" 2>&1
python3 "$repo_dir/tools/tests/media-production/test_media_p3.py" > "$output_dir/media-p3-routing-tests.log" 2>&1
python3 "$lab_dir/test_close.py" > "$output_dir/close-tests.log" 2>&1
python3 "$lab_dir/test_recovery_close.py" > "$output_dir/recovery-close-tests.log" 2>&1
python3 "$lab_dir/test_warm_recovery.py" > "$output_dir/warm-recovery-tests.log" 2>&1
python3 "$lab_dir/test_surface_pressure.py" > "$output_dir/surface-pressure-tests.log" 2>&1
python3 "$lab_dir/test_error_diagnostics.py" > "$output_dir/error-diagnostics-tests.log" 2>&1
python3 "$lab_dir/test_budgets.py" > "$output_dir/budget-tests.log" 2>&1
python3 "$lab_dir/test_signed_run.py" > "$output_dir/runner-tests.log" 2>&1
python3 "$lab_dir/test_entitlements.py" > "$output_dir/entitlement-tests.log" 2>&1
python3 "$lab_dir/test_runner_support.py" > "$output_dir/runner-support-tests.log" 2>&1
python3 "$lab_dir/test_baseline.py" > "$output_dir/baseline-tests.log" 2>&1
python3 "$lab_dir/test_regressions.py" > "$output_dir/regression-tests.log" 2>&1
python3 "$lab_dir/prepare_baseline.py" "$repo_dir" "$output_dir/baseline"
export MEDIA_LAB_BASELINE_PACKAGE="$output_dir/baseline"
python3 "$lab_dir/prepare_codecs.py" > "$output_dir/codecs-build.log" 2>&1
python3 "$repo_dir/tools/tests/media-thumbnails/test_backend.py" > "$output_dir/thumbnail-backend-tests.log" 2>&1
python3 "$repo_dir/tools/tests/media-thumbnails/test_round6.py" > "$output_dir/thumbnail-round6-tests.log" 2>&1
python3 "$repo_dir/tools/tests/media-thumbnails/typecheck.py" > "$output_dir/thumbnail-10.13-typecheck.log" 2>&1
python3 "$lab_dir/test_renderer.py" > "$output_dir/renderer-tests.log" 2>&1
python3 "$lab_dir/test_app_av1.py" > "$output_dir/app-av1-tests.log" 2>&1
python3 "$lab_dir/test_surface_policy.py" > "$output_dir/surface-policy-tests.log" 2>&1
set +e
python3 "$lab_dir/runner_support.py" diagnostics "$repo_dir" "$output_dir"
diagnostic_status=$?
set -e
swift build --build-system native --package-path "$repo_dir/packages/MediaDecodeXPC" --scratch-path "$output_dir/build" --disable-sandbox -c release -debug-info-format none -Xswiftc -O -Xswiftc -Xfrontend -Xswiftc -disable-reflection-metadata -Xswiftc -Xfrontend -Xswiftc -disable-reflection-names --product MediaDecodeLab > "$output_dir/build.log" 2>&1
swift build --build-system native --package-path "$repo_dir/packages/MediaDecodeXPC" --scratch-path "$output_dir/build" --disable-sandbox -c release -debug-info-format none -Xswiftc -O -Xswiftc -Xfrontend -Xswiftc -disable-reflection-metadata -Xswiftc -Xfrontend -Xswiftc -disable-reflection-names --product MediaDecodeServiceRunner >> "$output_dir/build.log" 2>&1
binary_dir="$(swift build --build-system native --package-path "$repo_dir/packages/MediaDecodeXPC" --scratch-path "$output_dir/build" --disable-sandbox -c release --show-bin-path)"
MEDIA_LAB_FAULT_INJECTION=1 swift build --build-system native --package-path "$repo_dir/packages/MediaDecodeXPC" --scratch-path "$output_dir/fault-build" --disable-sandbox -c release -debug-info-format none -Xswiftc -O -Xswiftc -Xfrontend -Xswiftc -disable-reflection-metadata -Xswiftc -Xfrontend -Xswiftc -disable-reflection-names --product MediaDecodeServiceRunner > "$output_dir/fault-build.log" 2>&1
fault_binary_dir="$(MEDIA_LAB_FAULT_INJECTION=1 swift build --build-system native --package-path "$repo_dir/packages/MediaDecodeXPC" --scratch-path "$output_dir/fault-build" --disable-sandbox -c release --show-bin-path)"
app="$output_dir/MediaDecodeLab.app"
service="$app/Contents/XPCServices/MediaDecodeService.xpc"
fault_service="$app/Contents/XPCServices/MediaDecodeFaultService.xpc"
standby_service="$app/Contents/XPCServices/MediaDecodeStandbyService.xpc"
fault_standby_service="$app/Contents/XPCServices/MediaDecodeFaultStandbyService.xpc"
mkdir -p "$app/Contents/MacOS" "$service/Contents/MacOS" "$fault_service/Contents/MacOS" "$standby_service/Contents/MacOS" "$fault_standby_service/Contents/MacOS"
cp "$binary_dir/MediaDecodeLab" "$app/Contents/MacOS/MediaDecodeLab"
cp "$binary_dir/MediaDecodeServiceRunner" "$service/Contents/MacOS/MediaDecodeService"
cp "$fault_binary_dir/MediaDecodeServiceRunner" "$fault_service/Contents/MacOS/MediaDecodeService"
cp "$binary_dir/MediaDecodeServiceRunner" "$standby_service/Contents/MacOS/MediaDecodeService"
cp "$fault_binary_dir/MediaDecodeServiceRunner" "$fault_standby_service/Contents/MacOS/MediaDecodeService"
python3 - "$app" "$service" "$fault_service" "$standby_service" "$fault_standby_service" "$repo_dir/Telegram-Mac/MediaDecodeService/Info.plist" <<'PY'
import plistlib
import sys
from pathlib import Path
app, service, fault_service, standby_service, fault_standby_service, production_path = map(Path, sys.argv[1:])
production_service = plistlib.loads(production_path.read_bytes())
host = dict(CFBundleIdentifier="org.telegram.MediaDecodeLab", CFBundleName="MediaDecodeLab", CFBundleExecutable="MediaDecodeLab", CFBundlePackageType="APPL", CFBundleVersion="1", LSUIElement=True)
helper = dict(CFBundleIdentifier="org.telegram.MediaDecodeLab.Service", CFBundleName="MediaDecodeService", CFBundleExecutable="MediaDecodeService", CFBundlePackageType="XPC!", CFBundleVersion="1", XPCService=production_service["XPCService"])
(app / "Contents/Info.plist").write_bytes(plistlib.dumps(host))
(service / "Contents/Info.plist").write_bytes(plistlib.dumps(helper))
helper["CFBundleIdentifier"] = "org.telegram.MediaDecodeLab.FaultService"
(fault_service / "Contents/Info.plist").write_bytes(plistlib.dumps(helper))
helper["CFBundleIdentifier"] = "org.telegram.MediaDecodeLab.StandbyService"
(standby_service / "Contents/Info.plist").write_bytes(plistlib.dumps(helper))
helper["CFBundleIdentifier"] = "org.telegram.MediaDecodeLab.FaultStandbyService"
(fault_standby_service / "Contents/Info.plist").write_bytes(plistlib.dumps(helper))
PY
codesign --force --sign "$IMAGE_LAB_SIGN_IDENTITY" --options runtime --entitlements "$repo_dir/Telegram-Mac/MediaDecodeService/MediaDecodeService.entitlements" "$service" > "$output_dir/signing.log" 2>&1
codesign --force --sign "$IMAGE_LAB_SIGN_IDENTITY" --options runtime --entitlements "$repo_dir/Telegram-Mac/MediaDecodeService/MediaDecodeService.entitlements" "$fault_service" >> "$output_dir/signing.log" 2>&1
codesign --force --sign "$IMAGE_LAB_SIGN_IDENTITY" --options runtime --entitlements "$repo_dir/Telegram-Mac/MediaDecodeStandbyService/MediaDecodeStandbyService.entitlements" "$standby_service" >> "$output_dir/signing.log" 2>&1
codesign --force --sign "$IMAGE_LAB_SIGN_IDENTITY" --options runtime --entitlements "$repo_dir/Telegram-Mac/MediaDecodeStandbyService/MediaDecodeStandbyService.entitlements" "$fault_standby_service" >> "$output_dir/signing.log" 2>&1
codesign --force --sign "$IMAGE_LAB_SIGN_IDENTITY" --options runtime "$app" >> "$output_dir/signing.log" 2>&1
codesign --verify --deep --strict "$app" >> "$output_dir/signing.log" 2>&1
codesign --display --entitlements - --xml "$service" > "$output_dir/service-entitlements.plist" 2>> "$output_dir/signing.log"
python3 "$lab_dir/verify_entitlements.py" "$output_dir/service-entitlements.plist"
codesign --display --entitlements - --xml "$fault_service" > "$output_dir/fault-service-entitlements.plist" 2>> "$output_dir/signing.log"
python3 "$lab_dir/verify_entitlements.py" "$output_dir/fault-service-entitlements.plist"
codesign --display --entitlements - --xml "$standby_service" > "$output_dir/standby-service-entitlements.plist" 2>> "$output_dir/signing.log"
python3 "$lab_dir/verify_entitlements.py" "$output_dir/standby-service-entitlements.plist"
codesign --display --entitlements - --xml "$fault_standby_service" > "$output_dir/fault-standby-service-entitlements.plist" 2>> "$output_dir/signing.log"
python3 "$lab_dir/verify_entitlements.py" "$output_dir/fault-standby-service-entitlements.plist"
fixture_dir="${MEDIA_LAB_FIXTURE_DIR:-$output_dir/fixtures}"
if [ -z "${MEDIA_LAB_FIXTURE_DIR:-}" ]; then
    mkdir -p "$fixture_dir"
    cp "$repo_dir/tools/tests/media-thumbnails/fixtures/mjpeg.mov" "$fixture_dir/mjpeg.mov"
    cp "$repo_dir/tools/tests/video-playback/fixtures/h264-rotated.mp4" "$fixture_dir/h264-rotated.mp4"
    cp "$repo_dir/submodules/telegram-ios/submodules/TgVoipWebrtc/BroadcastMedia/Tests/fixtures/mpeg4.mp4" "$fixture_dir/mpeg4.mp4"
    cp "$repo_dir/submodules/telegram-ios/submodules/TgVoipWebrtc/BroadcastMedia/Tests/fixtures/av1.mp4" "$fixture_dir/av1.mp4"
    cp "$repo_dir/submodules/telegram-ios/Telegram/WatchApp/Assets/SampleStickers/sticker_vp9.webm" "$fixture_dir/sticker.webm"
    cp "$repo_dir/submodules/telegram-ios/submodules/TelegramVoip/Tests/Fixtures/listener-audio.ogg" "$fixture_dir/voice.ogg"
    "$app/Contents/MacOS/MediaDecodeLab" --prepare-fixtures "$fixture_dir" > "$output_dir/fixtures.log" 2>&1
fi
python3 "$lab_dir/runner_support.py" provenance "$repo_dir" "$fixture_dir" "$output_dir"
set +e
MEDIA_BACKEND_SKIP_SURFACE_TESTS=0 python3 "$lab_dir/run_audio_parity.py" "$binary_dir" "$fixture_dir" > "$output_dir/audio-parity.log" 2>&1
audio_parity_status=$?
echo "$audio_parity_status" > "$output_dir/informational-audio-parity-status.txt"
python3 "$lab_dir/monitor_memory.py" "$output_dir/memory.json" "$app/Contents/MacOS/MediaDecodeLab" "$fixture_dir" "$output_dir/measurements.json" > "$output_dir/lab.log" 2>&1
lab_status=$?
if [ ! -f "$output_dir/measurements.json" ]; then
    echo "Lab did not produce measurements; see $output_dir/lab.log" >&2
    python3 "$lab_dir/runner_support.py" finish "$output_dir" "$diagnostic_status" "$lab_status" 1
    exit 1
fi
MEDIA_LAB_FIXTURE_DIR="$fixture_dir" MEDIA_THUMBNAIL_BASELINE_DIR="$output_dir/thumbnail-previews" python3 "$repo_dir/tools/tests/media-thumbnails/test_visual_parity.py" > "$output_dir/thumbnail-visual-parity.log" 2>&1
visual_parity_status=$?
python3 "$lab_dir/run_production_scenarios.py" "$output_dir" "$fixture_dir" > "$output_dir/production-scenarios.log" 2>&1
production_status=$?
python3 "$lab_dir/typecheck_production.py" "$output_dir/production-10.13" > "$output_dir/production-10.13-typecheck.log" 2>&1
production_typecheck_status=$?
python3 - "$output_dir" <<'PY'
import json
import sys
from pathlib import Path
directory = Path(sys.argv[1])
path = directory / 'measurements.json'
report = json.loads(path.read_text())
scenario = directory / 'production-scenarios.json'
report['production_scenarios'] = json.loads(scenario.read_text()) if scenario.exists() else {}
path.write_text(json.dumps(report, indent=2) + '\n')
PY
python3 "$lab_dir/evaluate.py" "$output_dir/measurements.json" "$output_dir/results.json" | tee "$output_dir/budgets.log"
budget_status=$?
if [ "$visual_parity_status" -ne 0 ]; then budget_status=1; fi
if [ "$production_status" -ne 0 ]; then budget_status=1; fi
if [ "$production_typecheck_status" -ne 0 ]; then budget_status=1; fi
set -e
python3 "$lab_dir/runner_support.py" finish "$output_dir" "$diagnostic_status" "$lab_status" "$budget_status"
