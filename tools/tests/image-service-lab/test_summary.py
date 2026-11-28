import hashlib
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

from prepare_local_head import REVISION


SUMMARY = Path(__file__).with_name("summarize.py")
CLASSES = ("av64", "av160", "th320", "ph1280", "ph2560", "ph2560to640", "st512", "svgPattern")
PRODUCTION_SOURCES = {"packages/fixture.swift": hashlib.sha256(b"fixture").hexdigest()}
PRODUCTION_HASH = hashlib.sha256(json.dumps(PRODUCTION_SOURCES, sort_keys=True).encode()).hexdigest()
PRODUCTION = f"PRODUCTION sourceSHA256={PRODUCTION_HASH} requestDisplayProfile=none thumbnailWorkers=2 avatarWorkers=5 hostDraw=yes displayConversion=vImage readyAfter=render\n"
WORKLOAD = "SCREENWORKLOAD thumbnails=complete-upright-no-corners avatars=circular avatarComposition=worker-before-ready caCommit=implicit\n"


def screen(name, block, samples=50):
    return (
        f"SCREEN {name} p50=10.000ms p95=11.000ms max=12.000ms n={samples} "
        f"decodeReady p50=9.000ms p95=10.000ms max=11.000ms n={samples} "
        f"firstReady p50=0.500ms p95=0.600ms max=0.700ms n={samples}\n"
        f"PHASE screen-{name} mainBlockMax={block:.3f}ms mainLag max=1.00ms p99=0.50ms n=500 "
        "| footprintPeak host=30.0MB svc=10.0MB mainAPI max=0.010ms total=1.00ms\n"
        f"PUBLICATION {name} mainTurns=500 callbacks={samples * 60} maxCallbacksPerTurn=10\n"
    )


def fixture(native_block=2.0, service_block=1.5):
    latency_counts = dict(av64=100, av160=100, th320=100, ph1280=40, ph2560=30, ph2560to640=40, st512=60, svgPattern=15)
    latencies = "".join(f"LAT {name} p50=1.000ms p95=1.100ms max=1.200ms n={latency_counts[name]}\n" for name in CLASSES)
    throughput = "TPUT n=500 wall=100.0ms rate=5000.0/s failures=0\n"
    memory = "".join(f"MEM {name} host=30.0MB svc=10.0MB svcPid=123\n" for name in (
        "start", "after-latency", "after-screen", "after-throughput-retained", "after-release-3s",
        "after-crash", "before-idle-held-surfaces", "after-idle-exit-held-surfaces", "after-idle-surface-release-3s",
    ))
    provenance = f"LOCALHEAD revision={REVISION} colorSpace=kCGColorSpaceDisplayP3\n" + WORKLOAD + PRODUCTION
    service = provenance + "SERVICE frameworks AppKitLoaded=no pid=123\n" + latencies
    service += "SERVICE frameworks AppKitLoaded=no pid=123\n"
    for name in ("local-head", "local-app", "local-coalesced", "service-stream", "service-default", "service-aggregate", "service-perimage", "local-4w"):
        service += screen(name, native_block if name.startswith("local-") else service_block)
        if name in ("service-stream", "service-default"):
            service += f"TRANSPORT {name} replies=3000 repliesOnMain=0 surfaceReplies=3000 pixelReplies=0 replyQueueMax=0.030ms validationMax=0.050ms\n"
    service += throughput + memory
    service += "CRASH allCompleted=yes killToAllDone=100.0ms nilResults=0 successAfterKill=110 nextDecode=1.0ms newPid=124\n"
    service += "CRASH killToProbe=90.000ms\nCRASH firstCompletionAfterKill=10.000ms\n"
    service += "MIXED defaults=66 invalid=1 callbacks=67 firstSmall=1.000ms lastLarge=10.000ms largeFinishedAtFirstSmall=0/6\n"
    service += "VISIBLE held=35.0s serviceAlive=yes pid=124\n"
    service += "IDLE exitAfter=30.000s retainedSurfacePixels=PASS retainedImageDraw=PASS surfaces=12 bytes=235929600 oldPid=124\n"
    service += "IDLE restartDecode=10.000ms newPid=125\n"
    service += "SERVICE frameworks AppKitLoaded=no pid=125\n"
    local = provenance + latencies + "".join(screen(name, native_block) for name in ("local-head", "local-app", "local-coalesced", "local-4w"))
    local += throughput + memory
    return {
        "cold": "COLD mode=service firstDecode=90.00ms sinceLaunch=190.00ms\n",
        "prewarm": "PREWARM launchLead=300.00ms\nCOLD mode=service firstDecode=8.00ms sinceLaunch=398.00ms\n",
        "local-cold": "COLD mode=local firstDecode=16.00ms sinceLaunch=106.00ms\n",
        "service": service,
        "local": local,
    }


class SummaryTests(unittest.TestCase):
    def summarize(self, logs, *extra, production_mutation=None):
        with tempfile.TemporaryDirectory(prefix="image-lab-summary-") as directory:
            root = Path(directory)
            for name, content in logs.items():
                (root / f"{name}.txt").write_text(content)
            production = root / "production"
            (production / "sources/packages").mkdir(parents=True)
            (production / "sources/packages/fixture.swift").write_text("fixture")
            (production / "Production.generated.swift").write_text("generated")
            (production / "manifest.json").write_text(json.dumps(dict(source_sha256=PRODUCTION_HASH, generated_sha256=hashlib.sha256(b"generated").hexdigest(), sources=PRODUCTION_SOURCES, thumbnail_workers="ThreadPool(threadCount: 2, threadPriority: 0.3)", avatar_workers="ThreadPool(threadCount: 5, threadPriority: 1)", request_display_profile=False)))
            if production_mutation:
                production_mutation(production)
            result = subprocess.run(
                [sys.executable, str(SUMMARY), str(root), "--samples", "50", "--assert-budgets", *extra],
                capture_output=True, text=True,
            )
            report_path = root / "summary.json"
            self.assertTrue(report_path.exists(), result.stdout + result.stderr)
            return result, json.loads(report_path.read_text())

    def assert_rejected(self, logs):
        result, report = self.summarize(logs)
        self.assertNotEqual(result.returncode, 0, result.stdout)
        self.assertFalse(report["complete"] and report["budgets_pass"], result.stdout)
        return report

    def test_complete_same_run_comparison(self):
        result, report = self.summarize(fixture())
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertTrue(report["complete"])
        self.assertTrue(report["budgets_pass"])
        self.assertTrue(report["local_head_provenance"]["valid"])
        self.assertTrue(report["screen_workload"]["valid"])
        self.assertEqual(report["budget_control"], "local-head")
        self.assertEqual(report["main_block_limit_ms"], 2.0)
        self.assertEqual(set(report["service_latency"]), set(CLASSES))
        self.assertEqual(report["service_publication"]["service-stream"]["callbacks"], 3000)

    def test_direct_service_pixels_are_not_production_rendering(self):
        for replacement in ("", PRODUCTION.replace("hostDraw=yes", "hostDraw=no"), PRODUCTION.replace("requestDisplayProfile=none", "requestDisplayProfile=display"), PRODUCTION.replace("thumbnailWorkers=2", "thumbnailWorkers=4"), PRODUCTION.replace("readyAfter=render", "readyAfter=decode"), PRODUCTION.replace(PRODUCTION_HASH, "0" * 64), PRODUCTION * 2):
            with self.subTest(replacement=replacement):
                logs = fixture()
                logs["service"] = logs["service"].replace(PRODUCTION, replacement)
                report = self.assert_rejected(logs)
                self.assertFalse(report["production_budgets_valid"])

    def test_missing_or_tampered_production_snapshot_is_rejected(self):
        for mutation in (
            lambda root: (root / "manifest.json").unlink(),
            lambda root: (root / "Production.generated.swift").write_text("changed generated source"),
            lambda root: (root / "sources/packages/fixture.swift").write_text("changed production source"),
        ):
            with self.subTest(mutation=mutation):
                result, report = self.summarize(fixture(), production_mutation=mutation)
                self.assertNotEqual(result.returncode, 0)
                self.assertFalse(report["production_rendering"]["valid"])
                self.assertFalse(report["production_budgets_valid"])

    def test_every_production_image_requires_one_service_reply(self):
        for replacement in ("replies=2999", "replies=3001"):
            logs = fixture()
            logs["service"] = logs["service"].replace("TRANSPORT service-stream replies=3000", "TRANSPORT service-stream " + replacement)
            report = self.assert_rejected(logs)
            self.assertFalse(report["production_budgets_valid"])

    def test_missing_head_cannot_fall_back_to_display_profile_control(self):
        for mode in ("service", "local"):
            with self.subTest(mode=mode):
                logs = fixture()
                logs[mode] = logs[mode].replace(screen("local-head", 2.0), "")
                report = self.assert_rejected(logs)
                self.assertFalse(report["complete"])
                self.assertFalse(report["production_budgets_valid"])
                self.assertIn("local-app", report[mode])
                if mode == "service":
                    self.assertFalse(report["budgets_pass"])
                    self.assertIsNone(report["main_block_limit_ms"])

    def test_head_provenance_is_required_for_each_run(self):
        for mode in ("service", "local"):
            for replacement in ("", "LOCALHEAD revision=" + "0" * 40, f"LOCALHEAD revision={REVISION}\nLOCALHEAD revision={REVISION}"):
                with self.subTest(mode=mode, replacement=replacement):
                    logs = fixture()
                    logs[mode] = logs[mode].replace(f"LOCALHEAD revision={REVISION}", replacement)
                    report = self.assert_rejected(logs)
                    self.assertFalse(report["production_budgets_valid"])
                    self.assertFalse(report["local_head_provenance"]["valid"])
                    self.assertFalse(report["budgets_pass"])

    def test_matching_screen_workload_is_required_for_each_run(self):
        for mode in ("service", "local"):
            for replacement in ("", WORKLOAD.replace("avatars=circular", "avatars=rectangular"), WORKLOAD.replace("avatarComposition=worker-before-ready", "avatarComposition=main"), WORKLOAD.replace("caCommit=implicit", "caCommit=explicit"), WORKLOAD * 2):
                with self.subTest(mode=mode, replacement=replacement):
                    logs = fixture()
                    logs[mode] = logs[mode].replace(WORKLOAD, replacement)
                    report = self.assert_rejected(logs)
                    self.assertFalse(report["production_budgets_valid"])
                    self.assertFalse(report["screen_workload"]["valid"])
                    self.assertFalse(report["budgets_pass"])

    def test_slower_display_profile_control_cannot_hide_wall_regression(self):
        logs = fixture()
        logs["service"] = logs["service"].replace(screen("local-app", 2.0), screen("local-app", 2.0).replace("p50=10.000ms", "p50=15.000ms", 1).replace("p95=11.000ms", "p95=16.000ms", 1))
        logs["service"] = logs["service"].replace(screen("service-stream", 1.5), screen("service-stream", 1.5).replace("p50=10.000ms", "p50=11.010ms", 1))
        report = self.assert_rejected(logs)
        self.assertTrue(report["complete"])
        self.assertAlmostEqual(report["service"]["service-stream"]["p50_to_head"], 1.101)

    def test_local_comparison_is_informational_and_uses_each_runs_head(self):
        logs = fixture()
        logs["local"] = logs["local"].replace(screen("local-head", 2.0), screen("local-head", 2.0).replace("p50=10.000ms", "p50=20.000ms", 1).replace("p95=11.000ms", "p95=22.000ms", 1).replace("decodeReady p50=9.000ms p95=10.000ms", "decodeReady p50=18.000ms p95=20.000ms"))
        logs["service"] = logs["service"].replace(screen("local-app", 2.0), screen("local-app", 4.0).replace("p50=10.000ms", "p50=30.000ms", 1).replace("p95=11.000ms", "p95=33.000ms", 1).replace("decodeReady p50=9.000ms p95=10.000ms", "decodeReady p50=27.000ms p95=30.000ms"))
        result, report = self.summarize(logs)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertTrue(report["budgets_pass"])
        for mode, ratio in (("service", 3.0), ("local", 0.5)):
            comparison = report["local_comparisons"][mode]
            for key in ("p50_to_head", "p95_to_head", "decode_ready_p50_to_head", "decode_ready_p95_to_head"):
                self.assertEqual(comparison[key], ratio)
        self.assertEqual(report["local_comparisons"]["service"]["display_main_block_ms"], 4.0)
        self.assertIn("LOCALCOMPARISON mode=service variant=local-app control=local-head informational=yes", result.stdout)

    def test_display_profile_main_block_cannot_raise_head_limit(self):
        logs = fixture(native_block=0.078, service_block=0.501)
        logs["service"] = logs["service"].replace(screen("local-app", 0.078), screen("local-app", 4.0))
        report = self.assert_rejected(logs)
        self.assertEqual(report["main_block_limit_ms"], 0.5)

    def test_sub_half_millisecond_main_difference_is_noise(self):
        for service_block in (0.14, 0.5):
            with self.subTest(service_block=service_block):
                result, report = self.summarize(fixture(native_block=0.078, service_block=service_block))
                self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
                self.assertTrue(report["budgets_pass"])
                self.assertEqual(report["main_block_limit_ms"], 0.5)

    def test_above_half_millisecond_main_limit_fails(self):
        report = self.assert_rejected(fixture(native_block=0.078, service_block=0.501))
        self.assertTrue(report["complete"])
        self.assertEqual(report["main_block_limit_ms"], 0.5)

    def test_host_full_precision_failure_cannot_be_rounded_to_pass(self):
        logs = fixture(native_block=0.078, service_block=0.5)
        logs["service"] += "BUDGET service-stream baseline=local-head p50ToHead=1.000x p95ToHead=1.000x decodeReadyToHead=1.000x mainBlock=0.500ms headMainBlock=0.078ms mainBlockLimit=0.500ms verdict=FAIL\n"
        report = self.assert_rejected(logs)
        self.assertTrue(report["production_budgets_valid"])
        self.assertTrue(report["service"]["service-stream"]["meets_budget"])
        self.assertEqual(report["host_budget_failures"], ["service-stream"])
        self.assertFalse(report["budgets_pass"])

    def test_noise_floor_does_not_replace_missing_head_main_measurement(self):
        logs = fixture(native_block=0.078, service_block=0.14)
        logs["service"] = "\n".join(line for line in logs["service"].splitlines() if not line.startswith("PHASE screen-local-head ")) + "\n"
        report = self.assert_rejected(logs)
        self.assertIsNone(report["main_block_limit_ms"])

    def test_main_block_regression_below_historical_ceiling_fails(self):
        report = self.assert_rejected(fixture(native_block=2.0, service_block=2.1))
        self.assertTrue(report["complete"])
        self.assertFalse(report["budgets_pass"])

    def test_main_block_improvement_above_historical_ceiling_passes(self):
        result, report = self.summarize(fixture(native_block=3.0, service_block=2.8))
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertTrue(report["budgets_pass"])

    def test_exit_observer_stall_cannot_hide_behind_reported_main_block(self):
        logs = fixture(native_block=2.0, service_block=1.5)
        logs["service"] += "MAINPATH service-stream wakeIntervalMax=1.500ms exitObserverMax=2.100ms prepareDisplay=no\n"
        report = self.assert_rejected(logs)
        self.assertTrue(report["complete"])
        self.assertEqual(report["service"]["service-stream"]["reported_main_block"], 1.5)
        self.assertEqual(report["service"]["service-stream"]["main_block"], 2.1)
        self.assertFalse(report["budgets_pass"])

    def test_exit_observer_maximum_applies_to_native_and_service_symmetrically(self):
        logs = fixture(native_block=2.0, service_block=2.5)
        logs["service"] += "MAINPATH local-head wakeIntervalMax=2.000ms exitObserverMax=3.000ms prepareDisplay=no\n"
        logs["service"] += "MAINPATH service-stream wakeIntervalMax=2.500ms exitObserverMax=2.800ms prepareDisplay=no\n"
        logs["local"] += "MAINPATH local-head wakeIntervalMax=2.000ms exitObserverMax=3.100ms prepareDisplay=no\n"
        result, report = self.summarize(logs)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(report["service"]["local-head"]["main_block"], 3.0)
        self.assertEqual(report["service"]["service-stream"]["main_block"], 2.8)
        self.assertEqual(report["local"]["local-head"]["main_block"], 3.1)
        self.assertTrue(report["budgets_pass"])

    def test_exit_measurement_does_not_replace_missing_main_block_measurement(self):
        logs = fixture()
        logs["service"] = "\n".join(line for line in logs["service"].splitlines() if not line.startswith("PHASE screen-service-stream ")) + "\n"
        logs["service"] += "MAINPATH service-stream exitObserverMax=1.000ms prepareDisplay=no\n"
        report = self.assert_rejected(logs)
        self.assertIsNone(report["service"]["service-stream"]["main_block"])

    def test_each_wall_percentile_is_gated(self):
        for variant in ("service-stream", "service-default"):
            for original, replacement in (("p50=10.000ms", "p50=11.010ms"), ("p95=11.000ms", "p95=12.110ms")):
                with self.subTest(variant=variant, percentile=original):
                    logs = fixture()
                    logs["service"] = logs["service"].replace(screen(variant, 1.5), screen(variant, 1.5).replace(original, replacement, 1))
                    report = self.assert_rejected(logs)
                    self.assertTrue(report["complete"])
                    self.assertFalse(report["budgets_pass"])

    def test_later_appkit_load_rejects_earlier_absence(self):
        logs = fixture()
        logs["service"] = logs["service"].replace("AppKitLoaded=no pid=125", "AppKitLoaded=yes pid=125")
        report = self.assert_rejected(logs)
        self.assertFalse(report["appkit_absent"])

    def test_shared_cache_mapping_does_not_count_as_appkit_load(self):
        logs = fixture()
        logs["service"] += "SERVICE mappings AppKitMapped=yes vmmapStatus=0 phase=completed\n"
        result, report = self.summarize(logs)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertTrue(report["appkit_absent"])

    def test_deliberate_crash_errors_are_expected_only_inside_kill_window(self):
        error = "CLIENT phase=crash expected=yes reason=deliberate-SIGKILL killedPid=123 message=ImageDecodeService connection failed: Couldn't communicate with a helper application.\n"
        logs = fixture()
        logs["service"] = logs["service"].replace("CRASH allCompleted=", "CRASH killing pid=123 expectedConnectionErrors=yes reason=deliberate-SIGKILL\n" + error * 16 + "CRASH allCompleted=")
        result, report = self.summarize(logs)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(report["connection_errors"]["service"], dict(expected=16, unexpected=0))
        logs["service"] += "CRASH recovered expectedConnectionErrors=no\n" + error
        report = self.assert_rejected(logs)
        self.assertEqual(report["connection_errors"]["service"], dict(expected=16, unexpected=1))

    def test_explicit_crash_window_extends_through_recovery_probe(self):
        logs = fixture()
        logs["service"] = logs["service"].replace("CRASH allCompleted=", "CRASH killing pid=123 expectedConnectionErrors=yes reason=deliberate-SIGKILL\nCRASH allCompleted=")
        logs["service"] = logs["service"].replace("CRASH killToProbe=", "CLIENT phase=crash expected=yes reason=deliberate-SIGKILL killedPid=123 message=ImageDecodeService connection failed: Couldn't communicate with a helper application.\nCRASH recovered expectedConnectionErrors=no\nCRASH killToProbe=")
        result, report = self.summarize(logs)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(report["connection_errors"]["service"], dict(expected=1, unexpected=0))

    def test_connection_errors_outside_crash_fail(self):
        for source in ("cold", "prewarm", "service"):
            with self.subTest(source=source):
                logs = fixture()
                logs[source] += "CLIENT phase=screen-service-stream expected=no reason=none killedPid=0 message=ImageDecodeService connection failed: Couldn't communicate with a helper application.\n"
                report = self.assert_rejected(logs)
                self.assertEqual(report["connection_errors"][source]["unexpected"], 1)

    def test_main_path_measurements_are_preserved(self):
        logs = fixture()
        logs["service"] += "MAINPATH service-stream layerSetMax=0.020ms layerSetTotal=0.500ms slowestTurnLayerSet=0.100ms slowestTurnOther=0.200ms observerTailMax=0.150ms exitObserverMax=1.500ms exitObserverTotal=90.000ms exitObservers=500 resultCallbacksMain=0 resultCallbacksWorker=3000 prepareDisplay=no\n"
        result, report = self.summarize(logs)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        path = report["service_main_path"]["service-stream"]
        self.assertEqual(path["observerTailMax"], 0.150)
        self.assertEqual(path["exitObserverMax"], 1.5)
        self.assertEqual(path["exitObserverTotal"], 90.0)
        self.assertEqual(path["exitObservers"], 500)
        self.assertEqual(path["resultCallbacksMain"], 0)
        self.assertFalse(path["prepare_display"])

    def test_delivery_percentiles_and_sample_counts_are_preserved(self):
        logs = fixture()
        for mode, variant, delay in (("service", "service-stream", 0.150), ("local", "local-app", 0.025)):
            logs[mode] += f"DELIVERY {variant} queueDelay p50={delay:.3f}ms p95=0.500ms max=1.000ms n=3000 screenTail p50=0.200ms p95=0.600ms max=1.100ms n=50\n"
        result, report = self.summarize(logs)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertTrue(report["budgets_pass"])
        self.assertEqual(report["service_delivery"]["service-stream"], dict(
            queue_delay=dict(p50=0.150, p95=0.500, maximum=1.000, samples=3000),
            screen_tail=dict(p50=0.200, p95=0.600, maximum=1.100, samples=50),
        ))
        self.assertEqual(report["local_delivery"]["local-app"]["queue_delay"]["p50"], 0.025)
        self.assertIn("DELIVERY service-stream", result.stdout)

    def test_prepare_display_is_diagnostic_only(self):
        result, report = self.summarize(fixture(), "--prepare-display")
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse(report["production_budgets_valid"])
        self.assertFalse(report["budgets_pass"])

    def test_transport_diagnostics_are_preserved(self):
        logs = fixture()
        logs["service"] += "TRANSPORT service-stream replies=3000 repliesOnMain=0 surfaceReplies=3000 pixelReplies=0 replyQueueMax=0.030ms validationMax=0.050ms\n"
        result, report = self.summarize(logs)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        profile = report["service_transport"]["service-stream"]
        self.assertEqual(profile["surfaceReplies"], 3000)
        self.assertEqual(profile["repliesOnMain"], 0)
        self.assertEqual(profile["validationMax"], 0.050)

    def test_missing_artifacts_fail(self):
        for name in fixture():
            with self.subTest(artifact=name):
                logs = fixture()
                del logs[name]
                self.assert_rejected(logs)

    def test_missing_warm_classes_fail(self):
        for mode in ("service", "local"):
            for name in CLASSES:
                with self.subTest(mode=mode, name=name):
                    logs = fixture()
                    logs[mode] = "\n".join(line for line in logs[mode].splitlines() if not line.startswith(f"LAT {name} "))
                    self.assert_rejected(logs)

    def test_wrong_screen_sample_count_fails(self):
        for mode, variant in (("service", "service-stream"), ("service", "service-default"), ("service", "local-head"), ("local", "local-head"), ("service", "local-app"), ("local", "local-app")):
            with self.subTest(mode=mode, variant=variant):
                logs = fixture()
                logs[mode] = logs[mode].replace(screen(variant, 2.0 if variant.startswith("local-") else 1.5), screen(variant, 2.0 if variant.startswith("local-") else 1.5, samples=49))
                self.assert_rejected(logs)

    def test_throughput_failures_fail(self):
        for mode in ("service", "local"):
            with self.subTest(mode=mode):
                logs = fixture()
                logs[mode] = logs[mode].replace("rate=5000.0/s failures=0", "rate=5000.0/s failures=1")
                self.assert_rejected(logs)

    def test_missing_lifecycle_measurements_fail(self):
        for prefix in ("CRASH allCompleted=", "CRASH killToProbe=", "CRASH firstCompletionAfterKill=", "MIXED ", "IDLE exitAfter=", "IDLE restartDecode="):
            with self.subTest(prefix=prefix):
                logs = fixture()
                logs["service"] = "\n".join(line for line in logs["service"].splitlines() if not line.startswith(prefix))
                self.assert_rejected(logs)


if __name__ == "__main__":
    unittest.main()
