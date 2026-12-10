from pathlib import Path
import plistlib
import subprocess
import unittest

ROOT = Path(__file__).resolve().parents[3]
LAB = ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeLab'


class RoundEightTests(unittest.TestCase):
    def test_thumbnail_pressure_retries_and_webm_renderer_is_preserved(self):
        source = (ROOT / 'packages/LottiePlayer/Sources/LottiePlayer/IsolatedMediaInput.swift').read_text()
        thumbnail = source.split('public func isolatedMediaThumbnail(', 1)[1]
        self.assertIn('isolatedWebmThumbnail(path: path', thumbnail)
        self.assertIn('prefetchVideo: true', source.split('private func isolatedWebmThumbnail', 1)[1].split('public func isolatedMediaThumbnail', 1)[0])
        self.assertIn('if case .failure(.busy) = result', thumbnail)
        self.assertIn('MediaDecodeClient.shared.firstFrame', thumbnail)
        self.assertIn('guard !cancelled.with({ $0 }) else { return }', thumbnail)

    def test_frame_callback_queues_drain_autoreleased_surface_leases_per_reply(self):
        source = (LAB.parent / 'MediaDecodeXPC/MediaDecodeClient.swift').read_text()
        for label in ['org.telegram.MediaDecode.client', 'org.telegram.MediaDecode.stream-replies']:
            declaration = next(line for line in source.splitlines() if '"' + label + '"' in line)
            self.assertIn('autoreleaseFrequency: .workItem', declaration)

    def test_relaunch_policy_does_not_exhaust_healthy_frame_reserve(self):
        path = ROOT / 'Telegram-Mac/MediaDecodeService/Info.plist'
        service = plistlib.loads(path.read_bytes())['XPCService']
        self.assertEqual(service.get('_ThrottleInterval', 10), 0)
        runner = Path(__file__).with_name('signed-run.sh').read_text()
        self.assertIn('production_service["XPCService"]', runner)

    def test_native_fault_is_armed_only_after_healthy_playback_starts(self):
        recovery = (LAB / 'Recovery.swift').read_text()
        self.assertLess(recovery.index('stream.setStateHandler(trace.state)'), recovery.index('report["stage"] = "open culprit"'))
        self.assertLess(recovery.index('guard started.wait('), recovery.index('report["stage"] = "open culprit"'))
        self.assertNotIn('prime culprit', recovery)

    def test_scheduled_webm_uses_production_rendering_and_refill(self):
        playback = (LAB / 'Playback.swift').read_text()
        self.assertIn('return mediaLabWebMPlayback(', playback)
        recovery = (LAB / 'Recovery.swift').read_text()
        self.assertIn('mediaLabWebMRenderedSample', recovery)
        generated = LAB / 'WebMProduction.swift'
        self.assertTrue(generated.exists())
        result = subprocess.run(['python3', str(Path(__file__).with_name('prepare_renderer.py')), '--check'], capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        renderer = generated.read_text()
        self.assertIn('let frame: RenderFrameResult = terminalFailure ? .end : (input.container?.renderResult(', renderer)
        self.assertIn('isolatedWebmPixels(decoded.pixelBuffer', renderer)
        self.assertIn('final class IsolatedVideoSource', renderer)
        self.assertIn('vImageScale_ARGB8888', renderer)

    def test_render_percentiles_exclude_each_streams_opening_frame(self):
        renderer = (LAB / 'WebMProduction.swift').read_text()
        self.assertIn('if input.frame > input.state.startFrame, case .value = frame { renderSteps.append(', renderer)

    def test_new_regressions_and_renderer_identity_gate_signed_run(self):
        runner = Path(__file__).with_name('signed-run.sh').read_text()
        self.assertIn('"$lab_dir/test_round8.py"', runner)
        self.assertIn('"$lab_dir/prepare_renderer.py" --check', runner)


if __name__ == '__main__':
    unittest.main()
