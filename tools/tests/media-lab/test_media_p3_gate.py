import copy
import unittest
from test_thumbnail_slice import thumbnail_report
from test_budgets import evaluate


def release_report():
    report = thumbnail_report()
    report['slice'] = 'media-p3'
    report['production_scenarios'] = {
        'source_verified': True,
        'baseline_verified': True,
        'memory': dict(passed=True, peak_combined_rss_kib=200_000, samples=100),
        'scenarios': []
    }
    for name in ['hls-1080p', 'chat-20-videos', 'media-grid-scroll']:
        sample = dict(first_frame_ms=20, total_ms=100, video_stalls=0, audio_underruns=0,
                      av_sync_error_ms=0, duration_seconds=60, seek_forward=True,
                      seek_backward=True, quality_switch=True, presented_frames=1800,
                      completed=20, requested=20, main_thread_stalls=0, audio_renderer_present=True)
        report['production_scenarios']['scenarios'].append(dict(name=name, samples=[
            dict(baseline=copy.deepcopy(sample), isolated=copy.deepcopy(sample)) for _ in range(3)]))
    return report


class MediaP3GateTests(unittest.TestCase):
    def test_release_requires_production_scenarios(self):
        report = release_report()
        report.pop('production_scenarios')
        self.assertTrue(any('production scenarios' in f for f in evaluate.evaluate(report)['failures']))

    def test_paired_release_scenarios_pass(self):
        result = evaluate.evaluate(release_report())
        self.assertTrue(result['passed'], result['failures'])

    def test_production_memory_must_be_measured_and_bounded(self):
        for memory in [None, {}, dict(passed=True, peak_combined_rss_kib=600_000, samples=100),
                       dict(passed=True, peak_combined_rss_kib=200_000, samples=0)]:
            report = release_report()
            report['production_scenarios']['memory'] = memory
            self.assertFalse(evaluate.evaluate(report)['passed'], memory)

    def test_short_playback_missing_seek_switch_or_audio_sync_fails(self):
        for field, bad in [('duration_seconds', 3), ('seek_forward', False), ('seek_backward', False),
                           ('quality_switch', False), ('video_stalls', 1), ('audio_underruns', 1),
                           ('av_sync_error_ms', 60), ('presented_frames', 0), ('audio_renderer_present', False)]:
            report = release_report()
            report['production_scenarios']['scenarios'][0]['samples'][0]['isolated'][field] = bad
            self.assertFalse(evaluate.evaluate(report)['passed'], field)

    def test_fifty_millisecond_hls_first_frame_budget(self):
        report = release_report()
        sample = report['production_scenarios']['scenarios'][0]['samples'][0]
        sample['isolated']['first_frame_ms'] = 70
        self.assertTrue(evaluate.evaluate(report)['passed'])
        sample['isolated']['first_frame_ms'] = 70.01
        self.assertFalse(evaluate.evaluate(report)['passed'])

    def test_release_microbenchmark_reports_the_twenty_five_percent_budget(self):
        report = release_report()
        for sample in report['cases'][0]['samples']:
            sample['isolated']['playback']['p50_render_ms'] = sample['baseline']['playback']['p50_render_ms'] * 1.26
        failures = evaluate.evaluate(report)['failures']
        self.assertTrue(any('production render p50_render_ms' in failure and 'exceeds 1.25x' in failure for failure in failures), failures)

    def test_chat_and_scrolling_cannot_drop_valid_previews_or_stall(self):
        for index in [1, 2]:
            for field, bad in [('completed', 19), ('main_thread_stalls', 1), ('first_frame_ms', 100), ('total_ms', 200)]:
                report = release_report()
                report['production_scenarios']['scenarios'][index]['samples'][0]['isolated'][field] = bad
                self.assertFalse(evaluate.evaluate(report)['passed'], field)


if __name__ == '__main__':
    unittest.main()
