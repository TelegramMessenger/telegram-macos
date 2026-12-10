import copy
import os
import subprocess
import tempfile
from pathlib import Path
import unittest
from test_budgets import evaluate, passing_report

ROOT = Path(__file__).resolve().parents[3]
LAB = ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeLab'


def slice_report():
    report = passing_report()
    report['slice'] = 'webm-stickers-emoji'
    report['recovery'].update(input_path='production-encrypted-MediaBox', reencrypted_poisoned=True, plaintext_migration_poisoned=True, plaintext_redownload_poisoned=True, changed_payload_not_poisoned=True, encrypted_inputs_verified=True)
    report['steady_state_first_use']['input_path'] = 'production-encrypted-MediaBox'
    playback = {'scheduled': True, 'clock': 'AVSampleBufferRenderSynchronizer', 'video_stalls': 0, 'audio_underruns': 0, 'audio_samples': 0, 'video_frames': 48, 'p95_lateness_ms': 0.5}
    report['recovery']['healthy_video_playback_uninterrupted'] = True
    report['recovery']['healthy_playback'] = copy.deepcopy(playback)
    report['recovery']['healthy_baseline_playback'] = copy.deepcopy(playback)
    report['steady_state_first_use']['workload'] = 'webm-sticker'
    report['steady_state_first_use']['plaintext'] = copy.deepcopy(report['steady_state_first_use'])
    report['steady_state_first_use']['plaintext']['input_path'] = 'production-plaintext-MediaBox'
    grid = report['cases'][0]
    grid['instances'] = 30
    emoji = copy.deepcopy(grid)
    emoji['name'] = 'webm-emoji-chat'
    emoji['instances'] = 20
    report['cases'].append(emoji)
    for case in [grid, emoji]:
        case['input_path'] = 'production-encrypted-MediaBox'
        for sample in case['samples']:
            for side in ['baseline', 'isolated']:
                sample[side]['playback'].update(cache_state='empty', render_path='production-WebmRenderer-RendererState', first_frame_ms=2, p50_render_ms=1, p95_render_ms=2)
                sample[side]['playback']['cached_playback'] = dict(sample[side]['playback'], cache_state='finished')
            sample['baseline']['p50_step_ms'] = 2
            sample['isolated']['p50_step_ms'] = 2.1
    return report


class SliceTests(unittest.TestCase):
    def test_cached_initialization_is_measured_and_budgeted(self):
        for field, value in [('first_frame_ms', 20), ('p50_render_ms', 5), ('p95_render_ms', 10), ('video_stalls', 1), ('cache_state', 'empty'), ('video_frames', 0)]:
            report = slice_report()
            for sample in report['cases'][0]['samples']:
                sample['isolated']['playback']['cached_playback'][field] = value
            self.assertFalse(evaluate.evaluate(report)['passed'], field)
        report = slice_report()
        del report['cases'][0]['samples'][0]['isolated']['playback']['cached_playback']
        self.assertFalse(evaluate.evaluate(report)['passed'])

    def test_prewarm_initializes_native_webm_and_host_pixel_conversion(self):
        server = (ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeServer/MediaDecodeService.swift').read_text()
        self.assertIn('MDDecoderPrewarm()', server)
        self.assertIn('reply(sandboxed && Self.prewarmed)', server)
        client = (ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeXPC/MediaDecodeClient.swift').read_text()
        prewarm = client.split('public func prewarm(', 1)[1].split('private func connect(', 1)[0]
        self.assertLess(prewarm.index('MediaDecodePixels.prewarm()'), prewarm.index('completion(accepted)'))

    def test_production_and_lab_enable_bounded_webm_read_ahead(self):
        source = (ROOT / 'packages/LottiePlayer/Sources/LottiePlayer/IsolatedVideoSource.swift').read_text()
        self.assertIn('prefetchVideo: false', source)
        self.assertIn('MediaDecodePrefetch(capacity: 1', source)
        for name in ['main.swift', 'Recovery.swift']:
            self.assertIn('prefetchVideo: path.hasSuffix("webm")', (LAB / name).read_text())
        client = (ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeXPC/MediaDecodeClient.swift').read_text()
        self.assertIn('readAhead?.fail(error)', client)
        self.assertIn('MediaDecodeBufferedReader(capacity: 4', client)

    def test_production_render_work_cannot_be_omitted_or_regress(self):
        for metric, bad in [('render_path', 'native-pixels'), ('first_frame_ms', 5), ('p50_render_ms', 1.11), ('p95_render_ms', 2.21)]:
            report = slice_report()
            for sample in report['cases'][0]['samples']:
                sample['isolated']['playback'][metric] = bad
            self.assertFalse(evaluate.evaluate(report)['passed'], metric)
        for metric in ['first_frame_ms', 'p50_render_ms', 'p95_render_ms']:
            report = slice_report()
            del report['cases'][0]['samples'][0]['isolated']['playback'][metric]
            self.assertFalse(evaluate.evaluate(report)['passed'], metric)

    def test_deferred_workloads_and_audio_recovery_are_informational(self):
        report = slice_report()
        report['metadata_parity'] = False
        for key in ['audio_timing_matches', 'audio_pcm_matches', 'healthy_playback_uninterrupted', 'seek_timing_matches']:
            report['recovery'][key] = False
        report['recovery']['av_sync_error_ms'] = 100
        for case in report['cases']:
            if not case['name'].startswith('webm-'):
                case['samples'][0]['isolated']['error'] = 'deferred'
                case['samples'][0]['isolated']['total_ms'] = 1000
        result = evaluate.evaluate(report)
        self.assertTrue(result['passed'], result['failures'])
        self.assertTrue(result['informational_failures'])

    def test_webm_recovery_smoothness_is_mandatory(self):
        for invalid in [False, None]:
            report = slice_report()
            report['recovery']['healthy_video_playback_uninterrupted'] = invalid
            self.assertFalse(evaluate.evaluate(report)['passed'])

    def test_webm_recovery_raw_playback_cannot_hide_stalls_or_late_frames(self):
        for field, value in [('video_stalls', 40), ('p95_lateness_ms', 9598.5), ('video_frames', 47), ('error', 'rejected'), ('scheduled', False), ('clock', 'fake')]:
            report = slice_report()
            report['recovery']['healthy_playback'][field] = value
            self.assertFalse(evaluate.evaluate(report)['passed'], field)
        for field in ['healthy_playback', 'healthy_baseline_playback']:
            report = slice_report()
            del report['recovery'][field]
            self.assertFalse(evaluate.evaluate(report)['passed'], field)

    def test_webm_recovery_lateness_keeps_the_paired_budget(self):
        report = slice_report()
        report['recovery']['healthy_baseline_playback']['p95_lateness_ms'] = 2
        report['recovery']['healthy_playback']['p95_lateness_ms'] = 2.2
        self.assertTrue(evaluate.evaluate(report)['passed'])
        report['recovery']['healthy_playback']['p95_lateness_ms'] = 2.201
        self.assertFalse(evaluate.evaluate(report)['passed'])

    def test_webm_recovery_predicate_requires_video_without_audio(self):
        source = (LAB / 'Recovery.swift').read_text()
        predicate = source.split('report["healthy_playback_uninterrupted"] = ', 1)[1].split('\n', 1)[0]
        program = 'import Foundation\nlet webmOnly = true\n'
        program += 'var playback: [String: Any] = ["scheduled": true, "audio_underruns": 0, "video_stalls": 0, "audio_samples": 0, "video_frames": 48]\n'
        program += 'precondition(' + predicate + ', "Smooth video-only recovery must not require PCM")\n'
        program += 'playback["video_stalls"] = 1\nprecondition(!(' + predicate + '))\n'
        with tempfile.TemporaryDirectory(prefix='media-video-recovery-') as directory:
            path = Path(directory)
            (path / 'main.swift').write_text(program)
            built = subprocess.run(['swiftc', str(path / 'main.swift'), '-o', str(path / 'test')], env=dict(os.environ, CLANG_MODULE_CACHE_PATH='/tmp/media-clang-cache'), capture_output=True, text=True)
            self.assertEqual(built.returncode, 0, built.stderr)
            result = subprocess.run([str(path / 'test')], capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)

    def test_only_slice_cases_are_required(self):
        report = slice_report()
        report['cases'] = [case for case in report['cases'] if case['name'].startswith('webm-')]
        self.assertTrue(evaluate.evaluate(report)['passed'])
        report['cases'].pop()
        self.assertFalse(evaluate.evaluate(report)['passed'])

    def test_exact_concurrency_is_required(self):
        for name, count in [('webm-grid', 30), ('webm-emoji-chat', 20)]:
            for invalid in [count - 1, count + 1]:
                report = slice_report()
                next(case for case in report['cases'] if case['name'] == name)['instances'] = invalid
                self.assertFalse(evaluate.evaluate(report)['passed'])

    def test_p50_frame_time_cannot_be_missing_or_regress(self):
        for name in ['webm-grid', 'webm-emoji-chat']:
            for invalid in [None, 2.21]:
                report = slice_report()
                case = next(case for case in report['cases'] if case['name'] == name)
                for sample in case['samples']:
                    sample['isolated']['p50_step_ms'] = invalid
                self.assertFalse(evaluate.evaluate(report)['passed'])

    def test_webm_stalls_and_first_frame_still_gate(self):
        for name in ['webm-grid', 'webm-emoji-chat']:
            report = slice_report()
            case = next(case for case in report['cases'] if case['name'] == name)
            case['samples'][0]['isolated']['playback']['video_stalls'] = 1
            self.assertFalse(evaluate.evaluate(report)['passed'])
            case['samples'][0]['isolated']['playback']['video_stalls'] = 0
            for sample in case['samples']:
                sample['isolated']['first_frame_ms'] = 11.01
            self.assertFalse(evaluate.evaluate(report)['passed'])

    def test_first_use_must_decode_webm(self):
        report = slice_report()
        report['steady_state_first_use']['workload'] = 'voice-opus'
        self.assertFalse(evaluate.evaluate(report)['passed'])

    def test_lab_produces_the_slice(self):
        main = (LAB / 'main.swift').read_text()
        self.assertIn('("webm-grid", "sticker.webm", false, 30)', main)
        self.assertIn('("webm-emoji-chat", "sticker.webm", false, 20)', main)
        self.assertIn('let firstUsePath = try encrypted.write(sticker, name: "sticker.webm")', main)
        self.assertIn('"slice": "media-p3"', main)
        self.assertIn('webmOnly: true', main)
        self.assertIn('webmOnly ? try encrypted.write(sticker, name: "sticker.webm")', (LAB / "Recovery.swift").read_text())
        self.assertIn('"p50_step_ms"', (LAB / 'Measurements.swift').read_text())

    def test_frame_time_excludes_each_streams_opening_frame(self):
        source = (LAB / 'main.swift').read_text()
        self.assertEqual(source.count('if result.outputs > 0 { result.frameSteps?.append(elapsed) }'), 2)
        self.assertIn('result.frameSteps?.append(contentsOf: value.frameSteps ?? [])', source)
        measurement = (LAB / 'Measurements.swift').read_text()
        self.assertIn('mediaLabPercentile(frameSteps ?? steps, fraction: 0.50)', measurement)
        self.assertIn('mediaLabPercentile(frameSteps ?? steps, fraction: 0.95)', measurement)

    def test_blocking_lab_consumers_do_not_starve_dispatch_workers(self):
        main = (LAB / 'main.swift').read_text()
        grid = main.split('func grid(', 1)[1].split('func runMediaLab(', 1)[0]
        playback = (LAB / 'Playback.swift').read_text().split('func mediaLabPlayback(', 1)[1]
        for body in [grid, playback]:
            self.assertIn('Thread.detachNewThread', body)
            self.assertNotIn('DispatchQueue.global', body)


if __name__ == '__main__':
    unittest.main()
