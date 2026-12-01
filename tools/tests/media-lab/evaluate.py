import json
import math
from pathlib import Path
import statistics
import sys
from production_budgets import validate_production_scenarios


REQUIRED_CASES = ("webm-grid", "1080p-h264", "1080p-hevc", "av1-hardware", "mpeg4-part2", "voice-opus", "voice-opus-range", "thumbnail-h264", "thumbnail-hevc")
SLICE_CASES = ("webm-grid", "webm-emoji-chat")
THUMBNAIL_CASES = ("thumbnail-h264", "thumbnail-hevc", "thumbnail-gif-mp4", "thumbnail-rotated", "thumbnail-encrypted", "thumbnail-trimmed", "thumbnail-prores", "thumbnail-mjpeg")
RATIO_BUDGET = 1.10
FIRST_FRAME_DELTA_MS = 2.0
MINIMUM_SAMPLES = 7


def evaluate(report):
    failures = []
    summaries = []
    informational = []
    release = report.get("slice") == "media-p3"
    ratio_budget = 1.25 if release else RATIO_BUDGET
    first_frame_delta_ms = 50.0 if release else FIRST_FRAME_DELTA_MS
    slice_only = report.get("slice") in ("webm-stickers-emoji", "media-p3")
    if release:
        failures.extend(validate_production_scenarios(report.get('production_scenarios')))
    thumbnails = report.get("received_thumbnails") is True
    required = (SLICE_CASES + (THUMBNAIL_CASES if thumbnails else ())) if slice_only else REQUIRED_CASES
    if report.get("schema") != 1:
        failures.append("Unsupported or missing report schema")
    for field in ("separate_process", "sandboxed"):
        if report.get(field) is not True:
            failures.append(f"{field} was not verified")
    if not slice_only and report.get("metadata_parity") is not True:
        failures.append("Received file metadata parity was not verified")
    if thumbnails:
        recovery = report.get("thumbnail_recovery", {})
        if not isinstance(recovery, dict):
            recovery = {}
        for field in ("native_decoder_fault", "culprit_terminal", "poison_survives_restart", "healthy_recovered", "plaintext_redownload_poisoned", "redownload_did_not_decode", "growing_initial_poisoned", "growing_updates_poisoned", "watchdog_terminal", "watchdog_survives_restart", "watchdog_healthy_recovered", "watchdog_growing_updates_poisoned", "watchdog_redownload_did_not_decode"):
            if recovery.get(field) is not True:
                failures.append(f"Thumbnail recovery: {field} was not verified")
        pressure = report.get("thumbnail_pressure", {})
        if not isinstance(pressure, dict):
            pressure = {}
        if pressure.get("requests", 0) < 64 or pressure.get("completed") != pressure.get("requests") or pressure.get("source_width", 0) < 3840 or pressure.get("source_height", 0) < 2160:
            failures.append("Concurrent 4K thumbnails were not verified")
        baseline = pressure.get("baseline_ms")
        isolated = pressure.get("isolated_ms")
        if not all(isinstance(value, (int, float)) and math.isfinite(value) and value > 0 for value in [baseline, isolated]) or isolated > baseline * 1.25:
            failures.append("Concurrent 4K thumbnails exceed 1.25x the unchanged baseline time")
    recovery = report.get("recovery", {})
    if not isinstance(recovery, dict):
        recovery = {}
    recovery_fields = ("native_decoder_fault", "healthy_reopen_after_restart", "healthy_recovered", "culprit_terminal", "reopen_poisoned", "poison_survives_restart", "video_timing_matches", "audio_timing_matches", "audio_pcm_matches", "healthy_playback_uninterrupted", "seek_timing_matches")
    if slice_only:
        recovery_fields = recovery_fields[:6] + ("video_timing_matches", "healthy_video_playback_uninterrupted", "reencrypted_poisoned", "plaintext_migration_poisoned", "plaintext_redownload_poisoned", "changed_payload_not_poisoned", "encrypted_inputs_verified")
        if recovery.get("input_path") != "production-encrypted-MediaBox":
            failures.append("Recovery: production encrypted input was not verified")
    for field in recovery_fields:
        if recovery.get(field) is not True:
            failures.append(f"Recovery: {field} was not verified")
    if recovery.get("concurrent_healthy_streams", 0) < 2:
        failures.append("Recovery: fewer than two healthy concurrent streams")
    if slice_only:
        baseline_playback = recovery.get("healthy_baseline_playback", {})
        isolated_playback = recovery.get("healthy_playback", {})
        if not isinstance(baseline_playback, dict):
            baseline_playback = {}
        if not isinstance(isolated_playback, dict):
            isolated_playback = {}
        for side, playback in (("baseline", baseline_playback), ("isolated", isolated_playback)):
            if playback.get("scheduled") is not True or playback.get("clock") != "AVSampleBufferRenderSynchronizer" or playback.get("error"):
                failures.append(f"Recovery: {side} lacks successful scheduled WebM playback")
            if playback.get("video_stalls") != 0:
                failures.append(f"Recovery: {side} WebM video_stalls must be zero")
            if not isinstance(playback.get("video_frames"), int) or playback["video_frames"] <= 0:
                failures.append(f"Recovery: {side} has no presented WebM frames")
            lateness = playback.get("p95_lateness_ms")
            if not isinstance(lateness, (int, float)) or not math.isfinite(lateness) or lateness < 0:
                failures.append(f"Recovery: {side} invalid WebM p95_lateness_ms")
        if baseline_playback.get("video_frames") != isolated_playback.get("video_frames"):
            failures.append("Recovery: scheduled WebM video_frames differs")
        left = baseline_playback.get("p95_lateness_ms")
        right = isolated_playback.get("p95_lateness_ms")
        if all(isinstance(value, (int, float)) and math.isfinite(value) for value in (left, right)) and right > max(1.0, left) * ratio_budget:
            failures.append(f"Recovery: WebM p95_lateness_ms exceeds {ratio_budget:.2f}x (1ms measurement floor)")
    sync = recovery.get("av_sync_error_ms")
    if not slice_only and (not isinstance(sync, (int, float)) or not math.isfinite(sync) or sync < 0 or sync > 1.0):
        failures.append("Recovery: seek A/V synchronization differs by more than 1 ms")
    if recovery.get("error"):
        failures.append(f"Recovery: {recovery['error']}")
    launch = report.get("startup", {})
    if not isinstance(launch, dict):
        launch = {}
    duration = launch.get("launch_handshake_ms")
    if launch.get("prewarm_completed") is not True or not isinstance(duration, (int, float)) or not math.isfinite(duration) or duration <= 0:
        failures.append("Launch/handshake must be measured separately and prewarm must complete")
    first_use = report.get("steady_state_first_use", {})
    measurements = [("Steady-state first use", first_use, "production-encrypted-MediaBox")]
    if slice_only:
        measurements.append(("Plaintext first use", first_use.get("plaintext", {}) if isinstance(first_use, dict) else {}, "production-plaintext-MediaBox"))
    startup = {}
    for label, first_use, expected_input in measurements:
        if not isinstance(first_use, dict):
            first_use = {}
        if slice_only and first_use.get("workload") != "webm-sticker":
            failures.append(f"{label} must decode a WebM sticker")
        if slice_only and first_use.get("input_path") != expected_input:
            failures.append(f"{label} must include {expected_input} input")
        if first_use.get("policy") != "completed-prewarm-before-decode":
            failures.append(f"{label} measurement requires completed prewarm")
        baseline = first_use.get("baseline", {})
        isolated = first_use.get("isolated", {})
        for side, value in (("baseline", baseline), ("isolated", isolated)):
            if value.get("error") or value.get("eof") is not True or not isinstance(value.get("outputs"), int) or value["outputs"] <= 0:
                failures.append(f"{label}: {side} did not decode complete nonempty input")
        for field in ("outputs", "digest", "timing_digest"):
            if not baseline.get(field) or baseline.get(field) != isolated.get(field):
                failures.append(f"{label}: {field} differs")
        left, right = baseline.get("first_frame_ms"), isolated.get("first_frame_ms")
        metrics = {}
        if any(not isinstance(value, (int, float)) or not math.isfinite(value) or value <= 0 for value in (left, right)):
            failures.append(f"{label}: invalid first_frame_ms")
        else:
            metrics = {"baseline_ms": left, "isolated_ms": right, "ratio": right / left, "delta_ms": right - left}
            if right > left * ratio_budget + 1e-12:
                failures.append(f"{label}: first_frame_ms {right / left:.4f}x exceeds {ratio_budget:.2f}x")
            if right - left > first_frame_delta_ms + 1e-12:
                failures.append(f"{label}: first frame +{right - left:.3f}ms exceeds {first_frame_delta_ms:.1f}ms")
        if label == "Steady-state first use":
            startup.update(metrics)
        else:
            startup["plaintext"] = metrics
    cases = report.get("cases", [])
    if not isinstance(cases, list):
        cases = []
    names = [case.get("name") for case in cases if isinstance(case, dict)]
    for name in required:
        if names.count(name) != 1:
            failures.append(f"{name}: require exactly one result")
    for case in cases:
        if not isinstance(case, dict):
            failures.append("Malformed case")
            continue
        name = case.get("name", "unnamed")
        case_failures_start = len(failures)
        gating = not slice_only or name in required
        thumbnail_gate = thumbnails and name in THUMBNAIL_CASES
        if thumbnail_gate and case.get("input_path") != "production-MediaBox-FFmpeg-first-frame":
            failures.append(f"{name}: production FFmpeg thumbnail input was not verified")
        if slice_only and name in SLICE_CASES and case.get("input_path") != "production-encrypted-MediaBox":
            failures.append(f"{name}: production encrypted input was not verified")
        if case.get("unchanged_baseline_verified") is not True:
            failures.append(f"{name}: unchanged beta in-process baseline is not verified ({case.get('baseline', 'missing')})")
        if name.startswith("1080p") and (case.get("width"), case.get("height")) != (1920, 1080):
            failures.append(f"{name}: fixture is not 1920x1080")
        if slice_only and name in SLICE_CASES and case.get("instances") != (30 if name == "webm-grid" else 20):
            failures.append(f"{name}: require exactly {30 if name == 'webm-grid' else 20} simultaneous instances")
        if not slice_only and name == "webm-grid" and case.get("instances", 0) < 16:
            failures.append(f"{name}: require at least 16 simultaneous stickers")
        if name == "av1-hardware" and not isinstance(case.get("hardware_supported"), bool):
            failures.append(f"{name}: missing VideoToolbox hardware availability")
        samples = case.get("samples", [])
        if not isinstance(samples, list) or len(samples) < MINIMUM_SAMPLES:
            failures.append(f"{name}: fewer than {MINIMUM_SAMPLES} paired samples")
            if not gating:
                informational.extend(failures[case_failures_start:])
                del failures[case_failures_start:]
            continue
        pairs = {field: [] for field in (("total_ms", "first_frame_ms", "p50_step_ms", "p95_step_ms") if slice_only and gating else ("total_ms", "first_frame_ms", "p95_step_ms"))}
        render_pairs = {field: [] for field in ("first_frame_ms", "p50_render_ms", "p95_render_ms", "cached_first_frame_ms", "cached_p50_render_ms", "cached_p95_render_ms")} if slice_only and name in SLICE_CASES else {}
        for index, sample in enumerate(samples):
            baseline = sample.get("baseline", {})
            isolated = sample.get("isolated", {})
            prefix = f"{name} sample {index}"
            if name == "av1-hardware":
                actual = isolated.get("hardware_accelerated")
                if not isinstance(actual, bool):
                    failures.append(f"{prefix}: missing actual hardware decode evidence")
                elif case.get("hardware_supported") is True and actual is not True:
                    failures.append(f"{prefix}: available AV1 hardware was not used")
                elif case.get("hardware_supported") is False and actual is not False:
                    failures.append(f"{prefix}: unsupported AV1 hardware did not exercise software fallback")
            for side, value in (("baseline", baseline), ("isolated", isolated)):
                if value.get("error"):
                    failures.append(f"{prefix}: {side}: {value['error']}")
                if not isinstance(value.get("outputs"), int) or value["outputs"] <= 0 or value.get("eof") is not True:
                    failures.append(f"{prefix}: {side} did not decode complete nonempty input")
            if not name.startswith(("thumbnail", "export-")):
                for side, value in (("baseline", baseline), ("isolated", isolated)):
                    playback = value.get("playback", {})
                    if playback.get("scheduled") is not True or playback.get("clock") != "AVSampleBufferRenderSynchronizer":
                        failures.append(f"{prefix}: {side} lacks scheduled playback")
                    if playback.get("error"):
                        failures.append(f"{prefix}: {side} playback: {playback['error']}")
                    for counter in ("audio_underruns", "video_stalls"):
                        if playback.get(counter) != 0:
                            failures.append(f"{prefix}: {side} {counter} must be zero")
                    if (name.startswith("1080p") or name.startswith("voice-opus")) and playback.get("audio_samples", 0) <= 0:
                        failures.append(f"{prefix}: {side} has no scheduled audio")
                    if not name.startswith("voice-opus") and playback.get("video_frames", 0) <= 0:
                        failures.append(f"{prefix}: {side} has no presented video")
                    for metric in ("p95_lateness_ms", "av_sync_error_ms"):
                        metric_value = playback.get(metric)
                        if not isinstance(metric_value, (int, float)) or not math.isfinite(metric_value) or metric_value < 0:
                            failures.append(f"{prefix}: {side} invalid {metric}")
                for counter in ("audio_samples", "video_frames"):
                    if baseline.get("playback", {}).get(counter) != isolated.get("playback", {}).get(counter):
                        failures.append(f"{prefix}: scheduled {counter} differs")
                for metric in ("p95_lateness_ms", "av_sync_error_ms"):
                    left = baseline.get("playback", {}).get(metric)
                    right = isolated.get("playback", {}).get(metric)
                    if all(isinstance(value, (int, float)) and math.isfinite(value) for value in (left, right)):
                        if right > max(1.0, left) * ratio_budget:
                            failures.append(f"{prefix}: {metric} exceeds {ratio_budget:.2f}x (1ms measurement floor)")
            if render_pairs:
                for side, value in (("baseline", baseline), ("isolated", isolated)):
                    playback = value.get("playback", {})
                    cached = playback.get("cached_playback", {})
                    if playback.get("cache_state") != "empty" or cached.get("cache_state") != "finished":
                        failures.append(f"{prefix}: {side} missing actual empty/finished cache initialization")
                    if cached.get("scheduled") is not True or cached.get("clock") != "AVSampleBufferRenderSynchronizer" or cached.get("error"):
                        failures.append(f"{prefix}: {side} cached playback failed")
                    if cached.get("video_stalls") != 0 or cached.get("video_frames", 0) <= 0 or cached.get("video_frames") != playback.get("video_frames"):
                        failures.append(f"{prefix}: {side} cached playback stalled or lost frames")
            for field, values in render_pairs.items():
                cached = field.startswith("cached_")
                metric = field.removeprefix("cached_")
                pair = []
                for side, value in (("baseline", baseline), ("isolated", isolated)):
                    playback = value.get("playback", {})
                    if cached:
                        playback = playback.get("cached_playback", {})
                    if playback.get("render_path") != "production-WebmRenderer-RendererState":
                        failures.append(f"{prefix}: {side} bypassed production WebM rendering")
                    pair.append(playback.get(metric))
                if any(not isinstance(value, (int, float)) or not math.isfinite(value) or value <= 0 for value in pair):
                    failures.append(f"{prefix}: invalid production render {field}")
                else:
                    values.append(tuple(pair))
            if thumbnail_gate:
                visual = sample.get("visual", {})
                if not isinstance(visual, dict):
                    visual = {}
                if visual.get("width_matches") is not True or visual.get("height_matches") is not True:
                    failures.append(f"{prefix}: thumbnail dimensions differ")
                for metric, limit, minimum in [("psnr_db", 35.0, True), ("ssim", 0.97, True)]:
                    value = visual.get(metric)
                    if not isinstance(value, (int, float)) or not math.isfinite(value) or value < 0 or (value < limit if minimum else value > limit):
                        failures.append(f"{prefix}: thumbnail {metric} exceeds visual tolerance")
            for field in (("outputs", "timing_digest") if thumbnail_gate else ("outputs", "digest", "timing_digest")):
                if not baseline.get(field) or baseline.get(field) != isolated.get(field):
                    failures.append(f"{prefix}: {field} differs")
            for field, values in pairs.items():
                left, right = baseline.get(field), isolated.get(field)
                if any(not isinstance(value, (int, float)) or not math.isfinite(value) or value <= 0 for value in (left, right)):
                    failures.append(f"{prefix}: invalid {field}")
                else:
                    values.append((left, right))
        summary = {"name": name, "baseline": case.get("baseline"), "samples": len(samples)}
        for field, values in pairs.items():
            if len(values) != len(samples):
                continue
            left = statistics.median(value[0] for value in values)
            right = statistics.median(value[1] for value in values)
            ratio = right / left
            summary[field] = {"baseline": left, "isolated": right, "ratio": ratio}
            budget = 1.25 if thumbnail_gate else ratio_budget
            if ratio > budget + 1e-12:
                failures.append(f"{name}: {field} {ratio:.4f}x exceeds {budget:.2f}x")
            if not thumbnail_gate and field == "first_frame_ms" and right - left > first_frame_delta_ms + 1e-12:
                failures.append(f"{name}: first frame +{right - left:.3f}ms exceeds {first_frame_delta_ms:.1f}ms")
        for field, values in render_pairs.items():
            if len(values) != len(samples):
                continue
            left = statistics.median(value[0] for value in values)
            right = statistics.median(value[1] for value in values)
            summary["render_" + field] = {"baseline": left, "isolated": right, "ratio": right / left}
            if right > left * ratio_budget + 1e-12:
                failures.append(f"{name}: production render {field} {right / left:.4f}x exceeds {ratio_budget:.2f}x")
            if field in ("first_frame_ms", "cached_first_frame_ms") and right - left > first_frame_delta_ms + 1e-12:
                failures.append(f"{name}: production first frame +{right - left:.3f}ms exceeds {first_frame_delta_ms:.1f}ms")
        summary["gating"] = gating
        if not gating:
            informational.extend(failures[case_failures_start:])
            del failures[case_failures_start:]
        summaries.append(summary)
    return {"passed": not failures, "ratio_budget": ratio_budget, "first_frame_delta_ms": first_frame_delta_ms, "steady_state_first_use": startup, "cases": summaries, "failures": failures, "informational_failures": informational}


def main():
    if len(sys.argv) != 3:
        raise SystemExit("Usage: evaluate.py measurements.json results.json")
    report = json.loads(Path(sys.argv[1]).read_text())
    result = evaluate(report)
    Path(sys.argv[2]).write_text(json.dumps(result, indent=2, allow_nan=False) + "\n")
    for case in result["cases"]:
        print(case["name"], " ".join(f"{name}={case[name]['ratio']:.3f}x" for name in ("total_ms", "first_frame_ms", "p50_step_ms", "p95_step_ms", "render_first_frame_ms", "render_p50_render_ms", "render_p95_render_ms", "render_cached_first_frame_ms", "render_cached_p50_render_ms", "render_cached_p95_render_ms") if name in case))
    for failure in result["informational_failures"]:
        print(f"INFO: {failure}")
    for failure in result["failures"]:
        print(f"FAIL: {failure}")
    raise SystemExit(0 if result["passed"] else 1)


if __name__ == "__main__":
    main()
