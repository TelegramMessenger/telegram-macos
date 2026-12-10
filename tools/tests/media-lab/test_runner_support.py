import importlib.util
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch


spec = importlib.util.spec_from_file_location("media_lab_runner_support", Path(__file__).with_name("runner_support.py"))
support = importlib.util.module_from_spec(spec)
spec.loader.exec_module(support)


class RunnerSupportTests(unittest.TestCase):
    def test_thumbnail_pixel_failures_are_recorded_and_gate_the_run(self):
        def run(command, **kwargs):
            return subprocess.CompletedProcess(command, 3 if command[-1].endswith('media-thumbnails/run-pixels.py') else 0)
        with tempfile.TemporaryDirectory() as directory:
            result = support.diagnostics(Path('/repo'), Path(directory), run=run)
        self.assertFalse(result['passed'])
        self.assertTrue(any(check['name'] == 'thumbnail-native-pixels' and check['gating'] and check['exit_code'] == 3 for check in result['checks']))

    def test_deferred_diagnostic_failures_are_recorded_without_gating_webm(self):
        deferred = {'run-local-round-preview.py', 'run-audio-timing.py'}
        def run(command, **kwargs):
            return subprocess.CompletedProcess(command, 5 if Path(command[-1]).name in deferred else 0)
        with tempfile.TemporaryDirectory() as directory:
            result = support.diagnostics(Path('/repo'), Path(directory), run=run)
        self.assertTrue(result['passed'])
        failed = [check for check in result['checks'] if check['exit_code']]
        self.assertEqual(len(failed), 2)
        self.assertTrue(all(check['gating'] is False for check in failed))

    def test_webm_diagnostic_failure_still_gates(self):
        def run(command, **kwargs):
            return subprocess.CompletedProcess(command, 5 if command[-1].endswith('run-webm-starvation.py') else 0)
        with tempfile.TemporaryDirectory() as directory:
            result = support.diagnostics(Path('/repo'), Path(directory), run=run)
        self.assertFalse(result['passed'])

    def test_provenance_records_the_shared_app_codec_selector(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            relative = 'submodules/telegram-ios/submodules/FFMpegBinding/Sources/FFMpegAVCodec.m'
            source = root / relative
            source.parent.mkdir(parents=True)
            source.write_text('codec selection')
            self.assertIn(relative, support.source_hashes(root))

    def test_recording_scope_and_playback_failure_run_in_driver_diagnostics(self):
        commands = []
        def run(command, **kwargs):
            commands.append(command)
            return subprocess.CompletedProcess(command, 0)
        with tempfile.TemporaryDirectory() as directory:
            support.diagnostics(Path('/repo'), Path(directory), run=run)
        self.assertIn('/repo/tools/tests/ffmpeg-player-seek/run.py', {command[-1] for command in commands})

    def test_diagnostics_record_failures_and_continue(self):
        commands = []
        def run(command, **kwargs):
            commands.append((command, kwargs))
            return subprocess.CompletedProcess(command, 7 if command[0] == "swift" else 9)
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory)
            result = support.diagnostics(Path("/repo"), output, run=run)
            stored = json.loads((output / "diagnostics.json").read_text())
        self.assertFalse(result["passed"])
        self.assertEqual(stored, result)
        self.assertEqual(len(commands), 37)
        self.assertEqual([value["exit_code"] for value in result["checks"]], [7] + [9] * 36)

    def test_round_four_preview_and_terminal_transitions_are_required(self):
        commands = []
        def run(command, **kwargs):
            commands.append(command)
            return subprocess.CompletedProcess(command, 0)
        with tempfile.TemporaryDirectory() as directory:
            support.diagnostics(Path('/repo'), Path(directory), run=run)
        scripts = {command[-1] for command in commands}
        for name in ['test_phase1_scope.py', 'run-terminal-video.py', 'run-preview-contract.py', 'run-reviewed-callers.py']:
            self.assertIn('/repo/tools/tests/media-production/' + name, scripts)

    def test_media_h2_regressions_are_required(self):
        commands = []
        def run(command, **kwargs):
            commands.append(command)
            return subprocess.CompletedProcess(command, 0)
        with tempfile.TemporaryDirectory() as directory:
            support.diagnostics(Path('/repo'), Path(directory), run=run)
        scripts = {command[-1] for command in commands}
        for path in ['media-production/run-chunk-failure.py', 'media-production/run-local-round-preview.py', 'media-lab/test_pipeline_capacity.py', 'media-transport.sh', 'media-production/run-chat-timing.py']:
            self.assertIn('/repo/tools/tests/' + path, scripts)

    def test_native_builder_and_production_harnesses_are_required(self):
        commands = []
        def run(command, **kwargs):
            commands.append(command)
            return subprocess.CompletedProcess(command, 0)
        with tempfile.TemporaryDirectory() as directory:
            support.diagnostics(Path("/repo"), Path(directory), run=run)
        self.assertIn("--build-system", commands[0])
        self.assertEqual(commands[0][commands[0].index("--build-system") + 1], "native")
        for name in ("test_phase1_scope.py", "run-assistant.py", "test_native_fault.py", "run-input.py", "media-decoded-buffer/run.py", "run-webm-pixels.py"):
            self.assertTrue(any(any(part.endswith("/" + name) for part in command) for command in commands), name)

    def test_avatar_export_and_waveform_regressions_are_required(self):
        commands = []
        def run(command, **kwargs):
            commands.append(command)
            return subprocess.CompletedProcess(command, 0)
        with tempfile.TemporaryDirectory() as directory:
            support.diagnostics(Path('/repo'), Path(directory), run=run)
        scripts = {command[-1] for command in commands}
        for path in ['avatar-conversion/run.py', 'media-production/test_phase1_scope.py', 'media-production/run-sender.py']:
            self.assertIn('/repo/tools/tests/' + path, scripts)

    def test_round_three_regressions_run_in_driver_diagnostics(self):
        commands = []
        def run(command, **kwargs):
            commands.append(command)
            return subprocess.CompletedProcess(command, 0)
        with tempfile.TemporaryDirectory() as directory:
            support.diagnostics(Path("/repo"), Path(directory), run=run)
        scripts = {command[-1] for command in commands[1:]}
        self.assertIn('/repo/tools/tests/media-lab/test_service_batch.py', scripts)
        for name in ("media-production/run-timing-parity.py", "gif-player-lifecycle/run.py", "media-production/run-frame-source.py", "media-chunk-reader/test_input_harness.py", "media-production/run-preview.py", "media-production/run-input-wait.py", "media-production/run-webm-starvation.py", "media-chunk-reader/run.py", "media-chunk-reader/run-input.py", "media-production/run-direct-controls.py", "media-production/run-audio-timing.py", "media-client-recovery.py", "media-production/test_boundary.py", "media-production/test_hardware_policy.py", "media-service-project.py", "video-playback/test_runner.py"):
            self.assertIn("/repo/tools/tests/" + name, scripts)

    def test_baseline_only_modules_do_not_collide_with_production_harnesses(self):
        commands = []
        def run(command, **kwargs):
            commands.append((command, dict(kwargs["env"])))
            return subprocess.CompletedProcess(command, 0)
        with tempfile.TemporaryDirectory() as directory, patch.dict(os.environ, {"MEDIA_LAB_BASELINE_PACKAGE": "/baseline"}):
            support.diagnostics(Path("/repo"), Path(directory), run=run)
        self.assertEqual(commands[0][1]["MEDIA_LAB_BASELINE_PACKAGE"], "/baseline")
        for command, environment in commands[2:]:
            self.assertFalse("MEDIA_LAB_BASELINE_PACKAGE" in environment, "Production harness inherited baseline-only modules")

    def test_swift_tests_share_release_build_configuration(self):
        commands = []
        def run(command, **kwargs):
            commands.append((command, kwargs))
            return subprocess.CompletedProcess(command, 0)
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory)
            result = support.diagnostics(Path("/repo"), output, run=run)
            swift = commands[0][0]
            self.assertEqual(swift[:2], ["swift", "test"])
            self.assertIn("--disable-sandbox", swift)
            self.assertEqual(swift[swift.index("--scratch-path") + 1], str(output / "build"))
            self.assertEqual(swift[swift.index("-c") + 1], "release")
            self.assertEqual(swift[swift.index("-debug-info-format") + 1], "none")
        self.assertTrue(result["passed"])

    def test_backend_explicitly_disables_inherited_surface_skip(self):
        commands = []
        def run(command, **kwargs):
            commands.append((command, kwargs))
            return subprocess.CompletedProcess(command, 0)
        with tempfile.TemporaryDirectory() as directory, patch.dict(os.environ, {"MEDIA_BACKEND_SKIP_SURFACE_TESTS": "1"}):
            support.diagnostics(Path("/repo"), Path(directory), run=run)
        self.assertTrue(commands[1][0][1].endswith("/test-backend.py"))
        self.assertEqual(commands[1][1]["env"]["MEDIA_BACKEND_SKIP_SURFACE_TESTS"], "0")

    def test_source_hashes_include_dirty_untracked_content(self):
        with tempfile.TemporaryDirectory() as directory:
            repo = Path(directory)
            file = repo / "packages/MediaDecodeXPC/Sources/MediaDecodeServer/Service.swift"
            file.parent.mkdir(parents=True)
            file.write_text("let version = 1\n")
            before = support.source_hashes(repo)
            file.write_text("let version = 2\n")
            after = support.source_hashes(repo)
        key = "packages/MediaDecodeXPC/Sources/MediaDecodeServer/Service.swift"
        self.assertIn(key, before)
        self.assertNotEqual(before[key], after[key])

    def test_source_hashes_cover_client_backend_and_entitlements(self):
        names = ["packages/MediaDecodeXPC/Sources/MediaDecodeXPC/Client.swift", "packages/MediaDecodeXPC/Sources/MediaDecodeFFmpeg/Decoder.c", "Telegram-Mac/MediaDecodeService/MediaDecodeService.entitlements"]
        with tempfile.TemporaryDirectory() as directory:
            repo = Path(directory)
            for name in names:
                file = repo / name
                file.parent.mkdir(parents=True, exist_ok=True)
                file.write_text(name)
            hashes = support.source_hashes(repo)
        self.assertEqual(set(hashes), set(names))

    def test_provenance_covers_production_and_copied_harness_sources(self):
        names = [
            "packages/MediaPlayerCore/Sources/MediaPlayerCore/IsolatedMediaFrameSource.swift",
            "packages/LottiePlayer/Sources/LottiePlayer/IsolatedWebmPixels.swift",
            "packages/LottiePlayer/Sources/LottiePlayer/LottiePlayer.swift",
            "packages/GIFPlayer/Sources/GIFPlayer/GIFPlayerView.swift",
            "packages/GalleryUI/Sources/GalleryUI/HLSNative/HLSNativePartStore.swift",
            "packages/TelegramCallsCore/Sources/TelegramCallsCore/GroupCallStreamPlayer.swift",
            "packages/TelegramCallsCore/Package.swift",
            "packages/HLSPlayback/Sources/HLSPlayback/HLSFragmentTiming.swift",
            "core-xprojects/ffmpeg/ffmpeg/build.sh",
            "packages/MediaPlayerCore/Sources/MediaPlayerCore/MediaPlayer.swift",
            "packages/SoftwareVideoPlayer/Sources/SoftwareVideoPlayer/SoftwareVideoLayerFrameManager.swift",
            "packages/ChunkMediaPlayer/Sources/ChunkMediaPlayer/ChunkMediaPlayerV2.swift",
            "packages/GalleryUI/Sources/GalleryUI/MediaPlayerFramePreview.swift",
            "packages/GalleryUI/Sources/GalleryUI/IsolatedMediaFramePreviewSource.swift",
            "packages/ChunkMediaPlayer/Sources/ChunkMediaPlayer/IsolatedChunkMediaDataReader.swift",
            "Telegram-Mac/app/main.swift",
            "Telegram.xcodeproj/project.pbxproj",
            "buildbox/swift-optimization.xcconfig",
            "packages/TelegramMediaUtils/Sources/TelegramMediaUtils/FetchCachedRepresentations.swift",
            "submodules/telegram-ios/submodules/MediaPlayer/Sources/MediaFrameSource.swift",
            "submodules/telegram-ios/submodules/MediaPlayer/Sources/MediaTrackFrameBuffer.swift",
            "tools/tests/media-production/InputTests.swift",
            "tools/tests/media-decoded-buffer/DecodedBufferTests.swift",
            "tools/tests/media-chunk-reader/Tests/ReaderTests.swift",
            "tools/tests/media-client-recovery.py",
            "tools/tests/media-service-project.py",
            "tools/tests/video-playback/run.py",
            "tools/tests/video-playback/VideoPlaybackTests.swift",
        ]
        with tempfile.TemporaryDirectory() as directory:
            repo = Path(directory)
            for name in names:
                file = repo / name
                file.parent.mkdir(parents=True, exist_ok=True)
                file.write_text(name)
            self.assertEqual(set(support.source_hashes(repo)), set(names))

    def test_overall_result_keeps_diagnostic_failure_after_good_measurements(self):
        with tempfile.TemporaryDirectory() as directory:
            result = support.finish(Path(directory), diagnostic_status=1, lab_status=0, budget_status=0)
        self.assertFalse(result["passed"])
        self.assertEqual(result["diagnostics_exit_code"], 1)

    def test_overall_result_requires_every_stage_to_pass(self):
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory)
            self.assertFalse(support.finish(output, 0, 2, 0)["passed"])
            self.assertFalse(support.finish(output, 0, 0, 3)["passed"])
            self.assertTrue(support.finish(output, 0, 0, 0)["passed"])


if __name__ == "__main__":
    unittest.main()
