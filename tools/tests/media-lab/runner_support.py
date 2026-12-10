import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys


def diagnostics(repo, output, run=subprocess.run):
    environment = dict(os.environ)
    environment["CLANG_MODULE_CACHE_PATH"] = str(output / "clang")
    environment["SWIFTPM_MODULECACHE_OVERRIDE"] = str(output / "clang")
    environment["MEDIA_BACKEND_SKIP_SURFACE_TESTS"] = "0"
    environment.pop("MEDIA_LAB_FAULT_INJECTION", None)
    commands = [
        ("swift-tests", ["swift", "test", "--build-system", "native", "--package-path", str(repo / "packages/MediaDecodeXPC"), "--scratch-path", str(output / "build"), "--disable-sandbox", "-c", "release", "-debug-info-format", "none"]),
        ("backend-tests", [sys.executable, str(repo / "tools/tests/media-lab/test-backend.py")]),
        ("chunk-failure", [sys.executable, str(repo / "tools/tests/media-production/run-chunk-failure.py")]),
        ("local-round-preview", [sys.executable, str(repo / "tools/tests/media-production/run-local-round-preview.py")]),
        ("pipeline-capacity", [sys.executable, str(repo / "tools/tests/media-lab/test_pipeline_capacity.py")]),
        ("transport", ["bash", str(repo / "tools/tests/media-transport.sh")]),
        ("phase-one-scope", [sys.executable, str(repo / "tools/tests/media-production/test_phase1_scope.py")]),
        ("native-fault", [sys.executable, str(repo / "tools/tests/media-lab/test_native_fault.py")]),
        ("terminal-video", [sys.executable, str(repo / "tools/tests/media-production/run-terminal-video.py")]),
        ("assistant-media", [sys.executable, str(repo / "tools/tests/media-production/run-assistant.py")]),
        ("avatar-conversion", [sys.executable, str(repo / "tools/tests/avatar-conversion/run.py")]),
        ("preview-contract", [sys.executable, str(repo / "tools/tests/media-production/run-preview-contract.py")]),
        ("reviewed-callers", [sys.executable, str(repo / "tools/tests/media-production/run-reviewed-callers.py")]),
        ("sender-media", [sys.executable, str(repo / "tools/tests/media-production/run-sender.py")]),
        ("service-batch", [sys.executable, str(repo / "tools/tests/media-lab/test_service_batch.py")]),
        ("production-input", [sys.executable, str(repo / "tools/tests/media-production/run-input.py")]),
        ("chat-timing", [sys.executable, str(repo / "tools/tests/media-production/run-chat-timing.py")]),
        ("timing-parity", [sys.executable, str(repo / "tools/tests/media-production/run-timing-parity.py")]),
        ("gif-lifecycle", [sys.executable, str(repo / "tools/tests/gif-player-lifecycle/run.py")]),
        ("player-failure-and-local-scope", [sys.executable, str(repo / "tools/tests/ffmpeg-player-seek/run.py")]),
        ("frame-source", [sys.executable, str(repo / "tools/tests/media-production/run-frame-source.py")]),
        ("chunk-input-harness", [sys.executable, str(repo / "tools/tests/media-chunk-reader/test_input_harness.py")]),
        ("production-buffer", [sys.executable, str(repo / "tools/tests/media-decoded-buffer/run.py")]),
        ("webm-pixels", [sys.executable, str(repo / "tools/tests/media-production/run-webm-pixels.py")]),
        ("production-preview", [sys.executable, str(repo / "tools/tests/media-production/run-preview.py")]),
        ("input-wait", [sys.executable, str(repo / "tools/tests/media-production/run-input-wait.py")]),
        ("webm-starvation", [sys.executable, str(repo / "tools/tests/media-production/run-webm-starvation.py")]),
        ("chunk-reader", [sys.executable, str(repo / "tools/tests/media-chunk-reader/run.py")]),
        ("chunk-input", [sys.executable, str(repo / "tools/tests/media-chunk-reader/run-input.py")]),
        ("direct-controls", [sys.executable, str(repo / "tools/tests/media-production/run-direct-controls.py")]),
        ("audio-timing", [sys.executable, str(repo / "tools/tests/media-production/run-audio-timing.py")]),
        ("client-recovery", [sys.executable, str(repo / "tools/tests/media-client-recovery.py")]),
        ("production-boundary", [sys.executable, str(repo / "tools/tests/media-production/test_boundary.py")]),
        ("hardware-policy", [sys.executable, str(repo / "tools/tests/media-production/test_hardware_policy.py")]),
        ("service-project", [sys.executable, str(repo / "tools/tests/media-service-project.py")]),
        ("video-playback-runner", [sys.executable, str(repo / "tools/tests/video-playback/test_runner.py")]),
        ("thumbnail-native-pixels", [sys.executable, str(repo / "tools/tests/media-thumbnails/run-pixels.py")]),
    ]
    gating = {
        "thumbnail-native-pixels", "swift-tests", "backend-tests", "pipeline-capacity", "transport", "phase-one-scope", "native-fault",
        "production-input", "webm-pixels", "input-wait", "webm-starvation", "client-recovery",
        "production-boundary", "hardware-policy", "service-project",
        "chunk-failure", "frame-source", "production-buffer", "production-preview", "chunk-reader", "chunk-input", "direct-controls", "timing-parity", "player-failure-and-local-scope",
    }
    checks = []
    for name, command in commands:
        log = output / f"{name}.log"
        command_environment = dict(environment)
        if name == "thumbnail-native-pixels":
            command_environment["MEDIA_THUMBNAIL_DIAGNOSTICS"] = str(output / "thumbnail-native-previews")
        if name != "swift-tests":
            command_environment.pop("MEDIA_LAB_BASELINE_PACKAGE", None)
        with log.open("w") as stream:
            try:
                code = run(command, stdout=stream, stderr=subprocess.STDOUT, env=command_environment, check=False).returncode
            except OSError as error:
                stream.write(str(error) + "\n")
                code = 127
        checks.append({"name": name, "exit_code": code, "log": log.name, "gating": name in gating})
    result = {"passed": all(check["exit_code"] == 0 for check in checks if check["gating"]), "surface_checks_enabled": True, "checks": checks}
    (output / "diagnostics.json").write_text(json.dumps(result, indent=2) + "\n")
    return result


def source_hashes(repo):
    package = repo / "packages/MediaDecodeXPC"
    candidates = [package / "Package.swift"]
    for directory in (package / "Sources", package / "Tests", repo / "Telegram-Mac/MediaDecodeService", repo / "tools/tests/media-lab", repo / "tools/tests/media-production", repo / "tools/tests/media-thumbnails", repo / "tools/tests/media-decoded-buffer", repo / "tools/tests/media-chunk-reader", repo / "tools/tests/video-playback", repo / "tools/tests/gif-player-lifecycle", repo / "tools/tests/ffmpeg-player-seek"):
        candidates.extend(directory.rglob("*"))
    production = repo / "packages/TelegramMedia/Sources"
    player_core = repo / "packages/MediaPlayerCore/Sources/MediaPlayerCore"
    chunk_player = repo / "packages/ChunkMediaPlayer/Sources/ChunkMediaPlayer"
    lottie = repo / "packages/LottiePlayer/Sources/LottiePlayer"
    candidates.extend(production.glob("Isolated*.swift"))
    candidates.extend(player_core.glob("Isolated*.swift"))
    candidates.extend(chunk_player.glob("Isolated*.swift"))
    candidates.extend(lottie.glob("Isolated*.swift"))
    candidates.append(production / "LocalRecordingPreviewView.swift")
    candidates.extend(player_core / name for name in ("LocalMediaFrameSource.swift", "MediaPlayerView.swift", "VideoPlayerProxy.swift", "MediaPlayer.swift"))
    candidates.append(chunk_player / "ChunkMediaPlayerV2.swift")
    candidates.append(repo / "packages/GIFPlayer/Sources/GIFPlayer/GIFPlayerView.swift")
    candidates.append(repo / "packages/SoftwareVideoPlayer/Sources/SoftwareVideoPlayer/SoftwareVideoLayerFrameManager.swift")
    candidates.extend(lottie / name for name in ("LottiePlayer.swift", "LottieBufferCompressor.swift", "LottieFrameCodec.swift"))
    candidates.extend(repo / name for name in ("Telegram-Mac/app/main.swift", "Telegram.xcodeproj/project.pbxproj", "buildbox/swift-optimization.xcconfig", "tools/tests/media-client-recovery.py", "tools/tests/media-service-project.py"))
    candidates.extend(repo / name for name in ("packages/TelegramCallsCore/Sources/TelegramCallsCore/GroupCallStreamPlayer.swift", "packages/TelegramCallsCore/Package.swift", "packages/HLSPlayback/Sources/HLSPlayback/HLSFragmentTiming.swift", "core-xprojects/ffmpeg/ffmpeg/build.sh"))
    candidates.extend(repo / name for name in ("packages/ImageCanvasUI/Sources/ImageCanvasUI/EditImageCanvasStickerAnimation.swift", "packages/ImageCanvasUI/Package.swift", "tools/agent-harness/Packages/LocalAgent/Sources/LocalAgent/AIAssistantHistory.swift", "tools/agent-harness/Packages/LocalAgent/Package.swift", "packages/AIAssistantUI/Sources/AIAssistantUI/AIAssistantChatContents.swift", "Telegram-Mac/packages-integration/hooks/PreviewSenderUIHooksInstall.swift"))
    candidates.extend(repo / name for name in ("packages/ImageCanvasUI/Sources/ImageCanvasUI/EditVideoExport.swift", "packages/ImageCanvasUI/Sources/ImageCanvasUI/EditVideoIsolatedReader.swift", "packages/ImageCanvasUI/Sources/ImageCanvasUI/EditVideoController.swift", "packages/ChatHistoryModel/Sources/ChatHistoryModel/SenderController.swift", "packages/ChatHistoryModel/Package.swift", "packages/StoriesUI/Sources/StoriesUI/StoryCreationAudioTrack.swift", "packages/StoriesUI/Package.swift", "packages/AvatarEditorUI/Sources/AvatarEditorUI/MediaObjectToAvatar.swift"))
    candidates.extend((repo / "tools/tests/avatar-conversion").glob("*"))
    candidates.extend(repo / name for name in ("packages/GalleryUI/Sources/GalleryUI/HLSNative/HLSNativePartStore.swift", "packages/GalleryUI/Sources/GalleryUI/MediaPlayerFramePreview.swift", "packages/GalleryUI/Sources/GalleryUI/IsolatedMediaFramePreviewSource.swift", "packages/GalleryUI/Sources/GalleryUI/MGalleryVideoItem.swift", "packages/GalleryUI/Package.swift", "packages/ImageCanvasUI/Sources/ImageCanvasUI/EditVideoPreview.swift", "packages/ImageCanvasUI/Sources/ImageCanvasUI/EditVideoPreviewThumbnails.swift"))
    candidates.extend(repo / name for name in ("packages/AvatarEditorUI/Sources/AvatarEditorUI/AvatarMediaPreparation.swift", "packages/AvatarEditorUI/Package.swift", "packages/AIAssistantUI/Package.swift", "packages/PreviewSenderUI/Sources/PreviewSenderUI/PreviewSenderLoomLibrary.swift", "packages/PreviewSenderUI/Sources/PreviewSenderUI/CanCollage.swift"))
    candidates.extend(repo / name for name in ("packages/ChatUI/Sources/ChatUI/RecordingPreviewPlayer.swift", "packages/MediaRecorderUI/Sources/MediaRecorderUI/VideoRecorderModalView.swift", "tools/tests/media-transport.c", "tools/tests/media-transport.sh", "packages/ChatUI/Tests/ChatUITests/ChatHLSFragmentTimingTests.swift", "packages/ChatUI/Package.swift"))
    candidates.append(repo / "packages/TelegramMediaUtils/Sources/TelegramMediaUtils/FetchCachedRepresentations.swift")
    candidates.append(repo / "submodules/telegram-ios/submodules/FFMpegBinding/Sources/FFMpegAVCodec.m")
    shared = repo / "submodules/telegram-ios/submodules/MediaPlayer/Sources"
    candidates.extend(shared / name for name in ("MediaFrameSource.swift", "MediaTrackFrameBuffer.swift"))
    suffixes = {".swift", ".c", ".m", ".h", ".entitlements", ".plist", ".py", ".sh", ".pbxproj", ".xcconfig"}
    return {str(path.relative_to(repo)): hashlib.sha256(path.read_bytes()).hexdigest() for path in sorted(candidates) if path.is_file() and (path.suffix in suffixes or path.parent == repo / "tools/tests/media-thumbnails/fixtures")}


def provenance(repo, fixtures, output):
    def revision(path):
        return subprocess.check_output(["git", "-C", str(path), "rev-parse", "HEAD"], text=True).strip()
    files = {path.name: hashlib.sha256(path.read_bytes()).hexdigest() for path in sorted(fixtures.iterdir()) if path.is_file()}
    record = {"repository_revision": revision(repo), "media_revision": revision(repo / "submodules/telegram-ios"), "requested_beta": "8c4109ea0", "fixture_sha256": files, "source_sha256": source_hashes(repo), "signing_identity_provided": True}
    baseline = output / "baseline/baseline-provenance.json"
    if baseline.is_file():
        record["baseline"] = json.loads(baseline.read_text())
    (output / "provenance.json").write_text(json.dumps(record, indent=2) + "\n")


def finish(output, diagnostic_status, lab_status, budget_status):
    result = {"passed": diagnostic_status == lab_status == budget_status == 0, "diagnostics_exit_code": diagnostic_status, "lab_exit_code": lab_status, "budgets_exit_code": budget_status}
    (output / "run-status.json").write_text(json.dumps(result, indent=2) + "\n")
    return result


if __name__ == "__main__":
    arguments = sys.argv[1:]
    if len(arguments) == 3 and arguments[0] == "diagnostics":
        result = diagnostics(Path(arguments[1]), Path(arguments[2]))
        raise SystemExit(0 if result["passed"] else 1)
    if len(arguments) == 4 and arguments[0] == "provenance":
        provenance(*map(Path, arguments[1:]))
    elif len(arguments) == 5 and arguments[0] == "finish":
        result = finish(Path(arguments[1]), *map(int, arguments[2:]))
        raise SystemExit(0 if result["passed"] else 1)
    else:
        raise SystemExit("Usage: runner_support.py diagnostics REPO OUTPUT | provenance REPO FIXTURES OUTPUT | finish OUTPUT DIAGNOSTICS_STATUS LAB_STATUS BUDGET_STATUS")
