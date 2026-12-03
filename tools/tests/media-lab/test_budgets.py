import copy
import importlib.util
import math
from pathlib import Path
import unittest


MODULE = Path(__file__).with_name("evaluate.py")
spec = importlib.util.spec_from_file_location("media_lab_evaluate", MODULE)
evaluate = importlib.util.module_from_spec(spec)
spec.loader.exec_module(evaluate)


def passing_report():
    cases = []
    for name in evaluate.REQUIRED_CASES:
        cases.append({
            "name": name,
            "baseline": "unchanged-beta",
            "unchanged_baseline_verified": True,
            "hardware_supported": True,
            "width": 1920 if name.startswith("1080p") else 320,
            "height": 1080 if name.startswith("1080p") else 320,
            "instances": 16 if name == "webm-grid" else 1,
            "samples": [{
                "baseline": {"total_ms": 100, "first_frame_ms": 10, "p95_step_ms": 3, "outputs": 90, "digest": "a", "timing_digest": "b", "eof": True, "playback": {"scheduled": True, "clock": "AVSampleBufferRenderSynchronizer", "audio_samples": 144000, "video_frames": 90, "audio_underruns": 0, "video_stalls": 0, "p95_lateness_ms": 0.5, "av_sync_error_ms": 0.5}},
                "isolated": {"hardware_accelerated": True, "total_ms": 109, "first_frame_ms": 10.9, "p95_step_ms": 3.27, "outputs": 90, "digest": "a", "timing_digest": "b", "eof": True, "playback": {"scheduled": True, "clock": "AVSampleBufferRenderSynchronizer", "audio_samples": 144000, "video_frames": 90, "audio_underruns": 0, "video_stalls": 0, "p95_lateness_ms": 0.5, "av_sync_error_ms": 0.5}},
            } for _ in range(7)],
        })
    startup = {"policy": "completed-prewarm-before-decode", "baseline": {"first_frame_ms": 10, "outputs": 90, "digest": "a", "timing_digest": "b", "eof": True}, "isolated": {"first_frame_ms": 10.9, "outputs": 90, "digest": "a", "timing_digest": "b", "eof": True}}
    return {"startup": {"launch_handshake_ms": 90, "prewarm_completed": True}, "metadata_parity": True, "schema": 1, "separate_process": True, "sandboxed": True, "steady_state_first_use": startup, "cases": cases, "recovery": {"native_decoder_fault": True, "concurrent_healthy_streams": 2, "healthy_reopen_after_restart": True, "healthy_recovered": True, "culprit_terminal": True, "reopen_poisoned": True, "poison_survives_restart": True, "video_timing_matches": True, "audio_timing_matches": True, "audio_pcm_matches": True, "healthy_playback_uninterrupted": True, "seek_timing_matches": True, "av_sync_error_ms": 0.0}}


class BudgetTests(unittest.TestCase):
    def test_healthy_restart_and_received_cases_are_mandatory(self):
        report = passing_report()
        report['recovery']['healthy_reopen_after_restart'] = False
        self.assertFalse(evaluate.evaluate(report)['passed'])
        report = passing_report()
        report['metadata_parity'] = False
        self.assertFalse(evaluate.evaluate(report)['passed'])
        for name in ['thumbnail-h264', 'voice-opus']:
            report = passing_report()
            report['cases'] = [case for case in report['cases'] if case['name'] != name]
            self.assertFalse(evaluate.evaluate(report)['passed'])

    def test_launch_is_measured_separately_from_steady_state(self):
        report = passing_report()
        report['startup']['launch_handshake_ms'] = 900
        self.assertEqual(self.errors(report), [])
        for invalid in [None, 0, -1, math.nan, math.inf]:
            report['startup']['launch_handshake_ms'] = invalid
            self.assertTrue(self.errors(report))
        report = passing_report()
        report['startup']['prewarm_completed'] = False
        self.assertTrue(self.errors(report))

    def test_upload_conversion_is_excluded_from_phase_one(self):
        self.assertFalse(any(name.startswith('export-') for name in evaluate.REQUIRED_CASES))

    def test_native_crash_recovery_and_seek_evidence_is_mandatory(self):
        report = passing_report()
        report.pop("recovery")
        self.assertTrue(self.errors(report))
        for field in ["native_decoder_fault", "healthy_recovered", "culprit_terminal", "reopen_poisoned", "poison_survives_restart", "video_timing_matches", "audio_timing_matches", "audio_pcm_matches", "healthy_playback_uninterrupted", "seek_timing_matches"]:
            report = passing_report()
            report["recovery"][field] = False
            self.assertTrue(self.errors(report), field)
        for field, value in [("concurrent_healthy_streams", 1), ("av_sync_error_ms", 2.0)]:
            report = passing_report()
            report["recovery"][field] = value
            self.assertTrue(self.errors(report), field)


    def test_range_voice_requires_paired_timing_content_and_audio_scheduling(self):
        self.assertIn("voice-opus-range", evaluate.REQUIRED_CASES)
        report = passing_report()
        case = next(case for case in report["cases"] if case["name"] == "voice-opus-range")
        for sample in case["samples"]:
            for side in ("baseline", "isolated"):
                sample[side]["playback"]["video_frames"] = 0
        self.assertEqual(self.errors(report), [])
        for field, value in [("digest", "bad"), ("total_ms", 111)]:
            bad = copy.deepcopy(report)
            case = next(case for case in bad["cases"] if case["name"] == "voice-opus-range")
            for sample in case["samples"]:
                sample["isolated"][field] = value
            self.assertTrue(self.errors(bad))
        case = next(case for case in report["cases"] if case["name"] == "voice-opus-range")
        case["samples"][0]["isolated"]["playback"]["audio_samples"] = 0
        self.assertTrue(self.errors(report))

    def errors(self, report):
        return evaluate.evaluate(report)["failures"]

    def test_mpeg4_part2_fixture_is_mandatory(self):
        self.assertIn("mpeg4-part2", evaluate.REQUIRED_CASES)
        report = passing_report()
        report["cases"] = [case for case in report["cases"] if case["name"] != "mpeg4-part2"]
        self.assertTrue(self.errors(report))

    def test_av1_fixture_is_mandatory(self):
        self.assertIn("av1-hardware", evaluate.REQUIRED_CASES)
        report = passing_report()
        report["cases"] = [case for case in report["cases"] if case["name"] != "av1-hardware"]
        self.assertTrue(self.errors(report))

    def test_av1_supported_mac_requires_actual_hardware_output(self):
        report = passing_report()
        case = next(case for case in report["cases"] if case["name"] == "av1-hardware")
        case["hardware_supported"] = True
        case["samples"][0]["isolated"]["hardware_accelerated"] = False
        self.assertTrue(self.errors(report))

    def test_av1_unsupported_mac_must_exercise_software_output(self):
        report = passing_report()
        case = next(case for case in report["cases"] if case["name"] == "av1-hardware")
        case["hardware_supported"] = False
        self.assertTrue(self.errors(report))

    def test_av1_hardware_evidence_cannot_be_omitted(self):
        for field in ("hardware_supported", "hardware_accelerated"):
            report = passing_report()
            case = next(case for case in report["cases"] if case["name"] == "av1-hardware")
            if field == "hardware_supported":
                case.pop(field)
            else:
                case["samples"][0]["isolated"].pop(field)
            self.assertTrue(self.errors(report))

    def test_av1_software_fallback_on_unsupported_mac_keeps_all_budgets(self):
        report = passing_report()
        case = next(case for case in report["cases"] if case["name"] == "av1-hardware")
        case["hardware_supported"] = False
        for sample in case["samples"]:
            sample["isolated"]["hardware_accelerated"] = False
        self.assertEqual(self.errors(report), [])
        case["samples"][0]["isolated"]["digest"] = "different"
        self.assertTrue(self.errors(report))

    def test_first_decode_after_prewarm_keeps_strict_budgets(self):
        report = passing_report()
        report["steady_state_first_use"]["isolated"]["first_frame_ms"] = 104
        self.assertTrue(self.errors(report))

    def test_prewarmed_decode_measurement_is_required(self):
        report = passing_report()
        report.pop("steady_state_first_use")
        self.assertTrue(self.errors(report))
        report = passing_report()
        report["steady_state_first_use"]["policy"] = "wait-for-prewarm-before-measuring"
        self.assertTrue(self.errors(report))

    def test_prewarmed_first_use_cannot_drop_audio_to_finish_faster(self):
        report = passing_report()
        report["steady_state_first_use"]["isolated"]["outputs"] = 89
        self.assertTrue(self.errors(report))

    def test_playback_requires_real_scheduling_measurements(self):
        report = passing_report()
        report["cases"][0]["samples"][0]["isolated"].pop("playback", None)
        self.assertTrue(self.errors(report))

    def test_video_only_fixture_cannot_claim_av_sync(self):
        report = passing_report()
        case = next(case for case in report["cases"] if case["name"] == "1080p-h264")
        case["samples"][0]["isolated"]["playback"]["audio_samples"] = 0
        self.assertTrue(self.errors(report))

    def test_audio_underruns_and_video_stalls_fail(self):
        for field in ("audio_underruns", "video_stalls"):
            report = passing_report()
            report["cases"][1]["samples"][0]["isolated"]["playback"] = {field: 1}
            self.assertTrue(self.errors(report))

    def test_sync_regression_fails(self):
        report = passing_report()
        report["cases"][1]["samples"][0]["isolated"]["playback"] = {"av_sync_error_ms": 100}
        self.assertTrue(self.errors(report))

    def test_scheduled_output_loss_fails(self):
        for field in ("audio_samples", "video_frames"):
            report = passing_report()
            report["cases"][1]["samples"][0]["isolated"]["playback"][field] -= 1
            self.assertTrue(self.errors(report))

    def test_complete_within_budget_passes(self):
        self.assertEqual(self.errors(passing_report()), [])

    def test_empty_report_fails(self):
        self.assertTrue(self.errors({}))

    def test_missing_case_fails(self):
        report = passing_report()
        report["cases"].pop()
        self.assertTrue(self.errors(report))

    def test_rewritten_backend_cannot_claim_unchanged_baseline(self):
        report = passing_report()
        report["cases"][0]["unchanged_baseline_verified"] = False
        self.assertTrue(self.errors(report))

    def test_duplicate_case_cannot_hide_missing_coverage(self):
        report = passing_report()
        report["cases"][-1] = copy.deepcopy(report["cases"][0])
        self.assertTrue(self.errors(report))

    def test_no_same_process_or_unsandboxed_substitute(self):
        for field in ("separate_process", "sandboxed"):
            report = passing_report()
            report[field] = False
            self.assertTrue(self.errors(report))

    def test_throughput_over_budget_fails(self):
        report = passing_report()
        for sample in report["cases"][0]["samples"]:
            sample["isolated"]["total_ms"] = 110.01
        self.assertTrue(self.errors(report))

    def test_first_frame_absolute_delta_is_also_enforced(self):
        report = passing_report()
        for sample in report["cases"][0]["samples"]:
            sample["baseline"]["first_frame_ms"] = 50
            sample["isolated"]["first_frame_ms"] = 52.01
        self.assertTrue(self.errors(report))

    def test_frame_pacing_over_budget_fails(self):
        report = passing_report()
        for sample in report["cases"][0]["samples"]:
            sample["isolated"]["p95_step_ms"] = 3.301
        self.assertTrue(self.errors(report))

    def test_content_and_timing_are_verified(self):
        for field, wrong in (("outputs", 89), ("digest", "changed"), ("timing_digest", "changed"), ("eof", False)):
            report = passing_report()
            report["cases"][0]["samples"][0]["isolated"][field] = wrong
            self.assertTrue(self.errors(report), field)

    def test_small_clip_cannot_substitute_for_1080p(self):
        report = passing_report()
        case = next(case for case in report["cases"] if case["name"] == "1080p-h264")
        case["width"] = 640
        case["height"] = 360
        self.assertTrue(self.errors(report))

    def test_sticker_grid_requires_concurrency(self):
        report = passing_report()
        report["cases"][0]["instances"] = 1
        self.assertTrue(self.errors(report))

    def test_no_nan_infinity_or_zero_control_time(self):
        for value in (math.nan, math.inf, -1, 0):
            report = passing_report()
            report["cases"][0]["samples"][0]["baseline"]["total_ms"] = value
            self.assertTrue(self.errors(report))

    def test_insufficient_samples_fail(self):
        report = passing_report()
        report["cases"][0]["samples"] = report["cases"][0]["samples"][:1]
        self.assertTrue(self.errors(report))


if __name__ == "__main__":
    unittest.main()
