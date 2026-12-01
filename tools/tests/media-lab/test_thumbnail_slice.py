import copy
from pathlib import Path
import unittest
from test_slice import slice_report
import evaluate


def thumbnail_report():
    report = slice_report()
    report['received_thumbnails'] = True
    report['thumbnail_pressure'] = dict(requests=64, source_width=3840, source_height=2160, completed=64, baseline_ms=100, isolated_ms=100)
    report['thumbnail_recovery'] = dict(native_decoder_fault=True, culprit_terminal=True, poison_survives_restart=True, healthy_recovered=True, plaintext_redownload_poisoned=True, growing_initial_poisoned=True, growing_updates_poisoned=True, watchdog_terminal=True, watchdog_survives_restart=True, watchdog_healthy_recovered=True, watchdog_growing_updates_poisoned=True)
    report['thumbnail_recovery']['redownload_did_not_decode'] = True
    report['thumbnail_recovery']['watchdog_redownload_did_not_decode'] = True
    template = copy.deepcopy(next(case for case in report['cases'] if case['name'] == 'thumbnail-h264'))
    report['cases'] = [case for case in report['cases'] if not case['name'].startswith('thumbnail-')]
    for name in ['thumbnail-h264', 'thumbnail-hevc', 'thumbnail-gif-mp4', 'thumbnail-rotated', 'thumbnail-encrypted', 'thumbnail-trimmed', 'thumbnail-prores', 'thumbnail-mjpeg']:
        case = copy.deepcopy(template)
        case['name'] = name
        case['input_path'] = 'production-MediaBox-FFmpeg-first-frame'
        for sample in case['samples']:
            sample['baseline']['p50_step_ms'] = sample['baseline']['p95_step_ms']
            sample['isolated'] = copy.deepcopy(sample['baseline'])
            sample['isolated']['digest'] = 'visually-equal'
            sample['visual'] = dict(width_matches=True, height_matches=True, mean_absolute_error=1.0, maximum_error=16, psnr_db=45.0, ssim=0.99)
        report['cases'].append(case)
    return report


class ThumbnailSliceTests(unittest.TestCase):
    def test_concurrent_4k_thumbnails_are_required_and_budgeted(self):
        for field, value in [('requests', 1), ('source_width', 1920), ('source_height', 1080), ('completed', 63), ('isolated_ms', 125.01)]:
            report = thumbnail_report()
            report['thumbnail_pressure'][field] = value
            self.assertFalse(evaluate.evaluate(report)['passed'], field)
        report = thumbnail_report()
        del report['thumbnail_pressure']
        self.assertFalse(evaluate.evaluate(report)['passed'])

    def test_current_beta_thumbnail_baseline_is_pinned_and_extracted(self):
        import prepare_baseline
        import tempfile
        root = Path(__file__).resolve().parents[3]
        with tempfile.TemporaryDirectory() as directory:
            result = prepare_baseline.prepare(root, Path(directory))
            self.assertEqual(result.get('thumbnail_beta_revision'), '2e2f1ee125122923c72ff9916c646e0ddf0daff6')
            self.assertEqual((Path(directory) / 'Sources/MediaLabBeta/MediaBoxAsset.swift').read_bytes(), prepare_baseline.git_bytes(root, result['thumbnail_beta_revision'], 'packages/TelegramMedia/Sources/MediaBoxAsset.swift'))

    def test_visual_equivalence_accepts_bounded_rounding(self):
        report = thumbnail_report()
        self.assertTrue(evaluate.evaluate(report)['passed'])
        self.assertEqual(sum(case['gating'] for case in evaluate.evaluate(report)['cases']), 10)

    def test_first_frame_crash_recovery_is_mandatory(self):
        report = thumbnail_report()
        del report['thumbnail_recovery']
        self.assertFalse(evaluate.evaluate(report)['passed'])
        for field in thumbnail_report()['thumbnail_recovery']:
            report = thumbnail_report()
            report['thumbnail_recovery'][field] = False
            self.assertFalse(evaluate.evaluate(report)['passed'], field)

    def test_trimmed_and_prores_thumbnails_are_mandatory(self):
        for name in ['thumbnail-trimmed', 'thumbnail-prores', 'thumbnail-mjpeg']:
            report = thumbnail_report()
            report['cases'] = [case for case in report['cases'] if case['name'] != name]
            self.assertFalse(evaluate.evaluate(report)['passed'], name)

    def test_every_thumbnail_case_is_required(self):
        report = thumbnail_report()
        report['cases'].pop()
        self.assertFalse(evaluate.evaluate(report)['passed'])

    def test_thumbnail_microbenchmarks_allow_at_most_twenty_five_percent(self):
        report = thumbnail_report()
        report['thumbnail_pressure']['isolated_ms'] = 125
        for sample in report['cases'][-1]['samples']:
            for field in ['total_ms', 'first_frame_ms', 'p50_step_ms', 'p95_step_ms']:
                sample['isolated'][field] = sample['baseline'][field] * 1.25
        self.assertTrue(evaluate.evaluate(report)['passed'])
        for sample in report['cases'][-1]['samples']:
            sample['isolated']['total_ms'] = sample['baseline']['total_ms'] * 1.251
        self.assertFalse(evaluate.evaluate(report)['passed'])

    def test_release_visual_tolerance_uses_psnr_and_ssim(self):
        report = thumbnail_report()
        for case in report['cases']:
            for sample in case['samples']:
                if 'visual' in sample:
                    sample['visual'].update(psnr_db=35, ssim=0.97, maximum_error=131, mean_absolute_error=3)
        self.assertTrue(evaluate.evaluate(report)['passed'])

    def test_missing_or_excessive_pixel_difference_fails(self):
        for field, value in [('width_matches', False), ('height_matches', False), ('psnr_db', 34.99), ('ssim', 0.969), ('ssim', float('nan')), ('psnr_db', float('nan'))]:
            report = thumbnail_report()
            report['cases'][-1]['samples'][0]['visual'][field] = value
            self.assertFalse(evaluate.evaluate(report)['passed'], field)
        report = thumbnail_report()
        del report['cases'][-1]['samples'][0]['visual']
        self.assertFalse(evaluate.evaluate(report)['passed'])
        report = thumbnail_report()
        del report['cases'][-1]['samples'][0]['visual']['ssim']
        self.assertFalse(evaluate.evaluate(report)['passed'])

    def test_production_input_cannot_be_replaced_with_descriptor_api(self):
        report = thumbnail_report()
        report['cases'][-1]['input_path'] = 'descriptor'
        self.assertFalse(evaluate.evaluate(report)['passed'])


if __name__ == '__main__':
    unittest.main()
