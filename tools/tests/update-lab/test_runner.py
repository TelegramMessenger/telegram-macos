import importlib.util
import json
import plistlib
import subprocess
from types import SimpleNamespace
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
from contextlib import nullcontext


class RunnerTests(unittest.TestCase):
    def setUp(self):
        self.windows = patch.object(self.lab, "read_windows", return_value=[])
        self.windows.start()
        self.addCleanup(self.windows.stop)

    def test_signed_lab_replays_fallback_followed_by_quit(self):
        self.assertIn("fallback-install-on-quit", self.lab.SCENARIOS)
        self.assertIn("fallback-install-on-quit", self.lab.REQUIRED_ACCEPTANCE)

    def test_ui_sequence_gate_requires_the_original_state_order(self):
        states = ["initializing", "loading", "unarchiving", "readyToInstall", "installing"]
        baseline = [{"name": name, "evidence": {"ui_states": states}} for name in ("arm64", "install-on-quit", "relaunch", "channel")]
        self.assertEqual(self.lab.ui_sequence_failures(baseline, baseline), [])
        candidate = [dict(row, evidence={"ui_states": ["initializing", "readyToInstall", "installing"]}) for row in baseline]
        self.assertTrue(self.lab.ui_sequence_failures(baseline, candidate))
        self.assertTrue(self.lab.ui_sequence_failures(candidate, candidate))
        self.assertTrue(self.lab.ui_sequence_failures([], []))

    @classmethod
    def setUpClass(cls):
        path = Path(__file__).with_name("lab.py")
        spec = importlib.util.spec_from_file_location("update_lab", path)
        cls.lab = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(cls.lab)

    def result(self, seconds=1.0, rss=100000000, passed=True):
        return {"name": "transition", "passed": passed, "seconds": seconds, "rss_bytes": rss, "measurement": {"scope": "process-tree-through-completion", "completed": True, "window_samples": 1, "window_violations": []}}

    def test_failed_scenario_fails_run(self):
        self.assertTrue(self.lab.budget_failures([self.result()], [self.result(passed=False)]))

    def test_missing_scenario_fails_run(self):
        self.assertTrue(self.lab.budget_failures([self.result()], []))

    def test_missing_baseline_fails_run(self):
        self.assertTrue(self.lab.budget_failures([], [self.result()]))

    def test_failed_baseline_cannot_pass(self):
        self.assertTrue(self.lab.budget_failures([self.result(passed=False)], [self.result()]))

    def test_elapsed_budget_is_enforced(self):
        self.assertTrue(self.lab.budget_failures([self.result()], [self.result(seconds=3.0)]))

    def test_memory_budget_is_enforced(self):
        self.assertTrue(self.lab.budget_failures([self.result()], [self.result(rss=200000000)]))

    def test_matching_runs_pass(self):
        self.assertEqual(self.lab.budget_failures([self.result()], [self.result()]), [])

    def test_nonfinite_measurement_cannot_pass(self):
        self.assertTrue(self.lab.budget_failures([self.result()], [self.result(seconds=float("nan"))]))

    def test_zero_measurement_cannot_pass(self):
        self.assertTrue(self.lab.budget_failures([self.result()], [self.result(rss=0)]))

    def test_unsupported_scenario_is_an_error(self):
        with self.assertRaises(ValueError):
            self.lab.select_scenarios(["does-not-exist"])

    def test_default_run_includes_all_current_scenarios(self):
        self.assertGreaterEqual(len(self.lab.select_scenarios([])), 15)
        self.assertEqual(self.lab.select_scenarios([]), self.lab.SCENARIOS)

    def acceptance_report(self):
        return {
            "framework_versions": {"baseline": "1.21.0", "candidate": "2.10.1"},
            "pending_coverage": [],
            "acceptance": [{"name": name, "passed": True, "evidence": {"client_framework": "1.21.0" if name == "old121-to-sparkle2-dsa" else "2.10.1", "installed_framework": "2.10.1", "production_adapter": True, "deploy_generated": True}} for name in self.lab.REQUIRED_ACCEPTANCE],
        }

    def test_legacy_framework_cannot_pass_migration_gate(self):
        report = self.acceptance_report()
        report["framework_versions"]["candidate"] = "1.21.0"
        self.assertTrue(self.lab.acceptance_failures(report))

    def test_pending_coverage_fails_migration_gate(self):
        report = self.acceptance_report()
        report["pending_coverage"] = ["Sparkle 2 EdDSA install"]
        self.assertTrue(self.lab.acceptance_failures(report))

    def test_missing_acceptance_scenario_fails_migration_gate(self):
        report = self.acceptance_report()
        report["acceptance"].pop()
        self.assertTrue(self.lab.acceptance_failures(report))

    def test_failed_acceptance_scenario_fails_migration_gate(self):
        report = self.acceptance_report()
        report["acceptance"][0]["passed"] = False
        self.assertTrue(self.lab.acceptance_failures(report))

    def test_complete_acceptance_report_passes(self):
        self.assertEqual(self.lab.acceptance_failures(self.acceptance_report()), [])

    def test_signed_run_rejects_missing_runtime_evidence_after_running_both_paths(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            framework = root / "framework/Sparkle.framework"
            (framework / "Resources").mkdir(parents=True)
            (framework / "Resources/Info.plist").write_bytes(plistlib.dumps({"CFBundleShortVersionString": "1.21.0"}))
            modern = root / "modern/Sparkle.framework"
            (modern / "Resources").mkdir(parents=True)
            (modern / "Resources/Info.plist").write_bytes(plistlib.dumps({"CFBundleShortVersionString": "2.10.1"}))
            builder = SimpleNamespace(BASELINE="baseline", SPARKLE2_COMMIT="fork", framework_path=lambda _, **kwargs: framework, build=lambda output, framework, baseline: output / "harness", build_sparkle2=lambda _: modern)
            transitions = [{"name": name, "passed": True, "seconds": 1.0, "rss_bytes": 1000000, "evidence": {"client_framework": "1.21.0" if index == 0 else "2.10.1", "installed_framework": "2.10.1", "production_adapter": True, "deploy_generated": True}} for index, name in enumerate(["old121-to-sparkle2-dsa", "sparkle2-to-sparkle2-eddsa"])]
            migration = SimpleNamespace(build=lambda output, framework, command: output / "harness", run=lambda *args: transitions)
            calls = []

            def run(fixtures, executable, output, names, **options):
                calls.append((output.parent.name, names[0]))
                return [dict(self.result(), name=names[0])]

            with patch.dict("os.environ", {"IMAGE_LAB_SIGN_IDENTITY": "test-identity", "SPARKLE2_FRAMEWORK": "/unverified/stock/Sparkle.framework"}), patch.object(self.lab, "load_module", side_effect=[builder, migration]), patch.object(self.lab, "copy_framework", side_effect=lambda source, *args: source), patch.object(self.lab, "make", side_effect=lambda path, identity: path.mkdir()), patch.object(self.lab.shutil, "copy2"), patch.object(self.lab, "sign"), patch.object(self.lab, "run", side_effect=run), patch.object(self.lab, "command", return_value=SimpleNamespace(stdout=b"", stderr=b"")) as consumer_check:
                with self.assertRaisesRegex(ValueError, "required client framework"):
                    self.lab.signed_run(root / "output")
            self.assertEqual(consumer_check.call_count, 1)
            self.assertEqual(consumer_check.call_args.args[0][-1], "test_consumers")
            self.assertEqual(consumer_check.call_args.kwargs["env"]["SPARKLE2_FRAMEWORK"], str(modern))
            self.assertEqual(set(calls), {(role, name) for role in ("baseline", "candidate") for name in self.lab.SCENARIOS})
            report = json.loads((root / "output/summary.json").read_text())
            self.assertTrue(report["failures"])
            self.assertEqual(len(report["measurements"]["baseline"]), len(self.lab.SCENARIOS))
            self.assertEqual(len(report["measurements"]["candidate"]), len(self.lab.SCENARIOS))
            self.assertIn("channel", {row["name"] for row in report["acceptance"]})
            self.assertIn("forbidden", {row["name"] for row in report["acceptance"]})
            self.assertEqual(report["migration"], transitions)
            self.assertEqual(report["framework_versions"]["migration"], "2.10.1")
            self.assertEqual(report["framework_versions"]["candidate"], "2.10.1")
            self.assertIn("old121-to-sparkle2-dsa", {row["name"] for row in report["acceptance"]})

    def test_signed_run_includes_feed_authentication_scenarios(self):
        for name in ["tampered-feed", "unsigned-feed", "bad-feed-signature"]:
            self.assertIn(name, self.lab.select_scenarios([]))

    def test_signed_run_includes_archive_ed_authentication(self):
        self.assertIn("bad-ed-signature", self.lab.select_scenarios([]))

    def test_signed_run_checks_bundle_versions_independently_of_feed_version(self):
        self.assertIn("same-version", self.lab.select_scenarios([]))

    def test_original_lab_rejection_and_lifecycle_cases_are_runnable(self):
        for name in ["unsigned-staged-feed", "forbidden", "minimum-os", "dmg-fallback", "install-on-quit", "relaunch", "channel"]:
            with self.subTest(name=name):
                self.assertIn(name, self.lab.select_scenarios([]))

    def test_acceptance_requires_observed_runtime_and_installation_evidence(self):
        report = self.acceptance_report()
        report["acceptance"][0]["evidence"] = {}
        self.assertTrue(self.lab.acceptance_failures(report))

    def test_relaunch_requires_new_version_launch_from_installed_path(self):
        evidence = {"target_running": True, "ready_observed": True, "version_before_quit": "100", "installed_version": "101", "launches": [{"version": "100", "path": "/lab/UpdLab.app"}]}
        self.assertTrue(self.lab.lifecycle_failures("relaunch", evidence, "/lab/UpdLab.app"))
        evidence["launches"].append({"version": "101", "path": "/other/UpdLab.app"})
        self.assertTrue(self.lab.lifecycle_failures("relaunch", evidence, "/lab/UpdLab.app"))
        evidence["launches"].append({"version": "101", "path": "/lab/UpdLab.app"})
        self.assertEqual(self.lab.lifecycle_failures("relaunch", evidence, "/lab/UpdLab.app"), [])

    def test_install_on_quit_does_not_pass_if_target_was_already_replaced(self):
        evidence = {"target_running": True, "ready_observed": True, "version_before_quit": "101", "installed_version": "101", "launches": []}
        self.assertTrue(self.lab.lifecycle_failures("install-on-quit", evidence, "/lab/UpdLab.app"))
        evidence["version_before_quit"] = "100"
        self.assertEqual(self.lab.lifecycle_failures("install-on-quit", evidence, "/lab/UpdLab.app"), [])

    def test_install_on_quit_must_not_relaunch(self):
        evidence = {"target_running": True, "ready_observed": True, "version_before_quit": "100", "installed_version": "101", "launches": [{"version": "101", "path": "/lab/UpdLab.app"}]}
        self.assertTrue(self.lab.lifecycle_failures("install-on-quit", evidence, "/lab/UpdLab.app"))

    def test_candidate_evidence_cannot_be_claimed_from_framework_metadata_alone(self):
        report = self.acceptance_report()
        report["acceptance"][1]["evidence"]["client_framework"] = "1.21.0"
        self.assertTrue(self.lab.acceptance_failures(report))

    def test_old_client_transition_requires_sparkle2_inside_the_installed_bundle(self):
        report = self.acceptance_report()
        report["acceptance"][0]["evidence"]["installed_framework"] = None
        self.assertTrue(self.lab.acceptance_failures(report))

    def test_baseline_instrumentation_preserves_both_transport_implementations(self):
        builder = self.lab.load_module("baseline_transport_build", Path(__file__).with_name("build.py"))
        baseline = subprocess.check_output(["git", "show", f"{builder.BASELINE}:{builder.UPDATER}"], cwd=builder.ROOT, text=True)
        candidate = (builder.ROOT / builder.UPDATER).read_text()
        instrumented = builder.extract(baseline, candidate)
        self.assertIn(builder.declaration(baseline, r"^private class ExternalUpdateDriver "), instrumented)
        self.assertNotIn("SignedUpdateFeed", instrumented)
        self.assertIn("waiting for quit", instrumented)

    def test_failed_lifecycle_observer_reaps_its_harness(self):
        with tempfile.TemporaryDirectory() as temporary:
            process = SimpleNamespace(pid=123456, returncode=None, wait=lambda: None)
            with patch.object(self.lab, "read_processes", return_value={}), patch.object(self.lab.subprocess, "Popen", return_value=process), patch.object(self.lab.os, "wait4", return_value=(0, 0, None)), patch.object(self.lab.os, "killpg") as kill:
                with self.assertRaisesRegex(ValueError, "observer"):
                    self.lab.measured_run(["harness"], {}, Path(temporary) / "log", tick=lambda: (_ for _ in ()).throw(ValueError("observer")))
                kill.assert_called_once_with(process.pid, self.lab.signal.SIGKILL)

    def test_exiting_harness_does_not_hide_the_observer_failure(self):
        with tempfile.TemporaryDirectory() as temporary:
            process = SimpleNamespace(pid=123456, returncode=None, wait=lambda: None)
            with patch.object(self.lab, "read_processes", return_value={}), patch.object(self.lab.subprocess, "Popen", return_value=process), patch.object(self.lab.os, "wait4", return_value=(0, 0, None)), patch.object(self.lab.os, "killpg", side_effect=ProcessLookupError):
                with self.assertRaisesRegex(ValueError, "observer"):
                    self.lab.measured_run(["harness"], {}, Path(temporary) / "log", tick=lambda: (_ for _ in ()).throw(ValueError("observer")))

    def test_candidate_uses_ed_host_and_its_delta_feed(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            fixtures = root / "fixtures"
            for name in ["host-arm64", "host-arm64-ed"]:
                contents = fixtures / "apps" / name / "UpdLab.app/Contents"
                contents.mkdir(parents=True)
                (contents / "Info.plist").write_bytes(plistlib.dumps({"LabArchive": "host", "LabHost": name}))
            (fixtures / "fixtures.json").write_text(json.dumps({"public_test_key": "test-public-key"}))
            seen = []

            def measured(arguments, environment, log, **options):
                host = Path(environment["TG_UPDATE_ARCH_LAB_HOST"])
                seen.append((plistlib.loads((host / "Contents/Info.plist").read_bytes())["LabHost"], environment["TG_UPDATE_ARCH_LAB_FEED"]))
                Path(environment["TG_UPDATE_ARCH_LAB"]).write_text("loading arm64.delta\nready 101 arm64.delta\n")
                self.assertIn("complete", options)
                self.assertFalse(options["complete"]())
                (host / "Contents/Info.plist").write_bytes(plistlib.dumps({"LabArchive": "arm64"}))
                self.assertTrue(options["complete"]())
                options["metrics"].update(self.result()["measurement"])
                return 0, 1.0, 1000000, False

            with patch.object(self.lab, "measured_run", side_effect=measured), patch.object(self.lab, "running_target", return_value=nullcontext(SimpleNamespace(poll=lambda: None))):
                for baseline in [True, False]:
                    rows = self.lab.run(fixtures, root / "harness", root / str(baseline), ["helper-delta"], baseline=baseline)
                    self.assertEqual(rows[0]["measurement"], self.result()["measurement"])
            self.assertEqual(seen, [("host-arm64", (fixtures / "feeds/delta.xml").as_uri()), ("host-arm64-ed", (fixtures / "feeds2/delta-ed.xml").as_uri())])

    def test_modern_dmg_is_rejected_by_signature_before_extraction(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            fixtures = root / "fixtures"
            contents = fixtures / "apps/host-ed/UpdLab.app/Contents"
            contents.mkdir(parents=True)
            (contents / "Info.plist").write_bytes(plistlib.dumps({"LabArchive": "host", "CFBundleVersion": "100"}))
            (fixtures / "fixtures.json").write_text(json.dumps({"public_test_key": "test-key"}))

            def measured(arguments, environment, log, **options):
                Path(environment["TG_UPDATE_ARCH_LAB"]).write_text("failed SUSparkleErrorDomain 4005 improperly signed\nfailed SUSparkleErrorDomain 3001 signature validation failed\n")
                self.assertIn("complete", options)
                self.assertTrue(options["complete"]())
                return 2, 1.0, 1000000, False

            with patch.object(self.lab, "measured_run", side_effect=measured), patch.object(self.lab, "running_target", return_value=nullcontext(SimpleNamespace(poll=lambda: None))):
                results = self.lab.run(fixtures, root / "harness", root / "run", ["dmg-fallback"])
            self.assertTrue(results[0]["passed"])

    def test_baseline_does_not_link_candidate_crypto_dependency(self):
        builder = self.lab.load_module("baseline_build", Path(__file__).with_name("build.py"))
        baseline = subprocess.check_output(["git", "show", f"{builder.BASELINE}:{builder.UPDATER}"], cwd=builder.ROOT, text=True)
        self.assertNotIn("import CryptoKit", builder.extract(baseline))
        self.assertIn("import CryptoKit", builder.extract((builder.ROOT / builder.UPDATER).read_text()))

    def test_output_must_be_empty(self):
        with tempfile.TemporaryDirectory() as temporary:
            directory = Path(temporary)
            (directory / "keep").write_text("existing")
            with self.assertRaises(ValueError):
                self.lab.prepare_output(directory)
            self.assertEqual((directory / "keep").read_text(), "existing")

    def test_framework_is_copied_before_signing(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            source = root / "existing/Sparkle.framework"
            executable = source / "Versions/A/Resources/Autoupdate.app/Contents/MacOS/Autoupdate"
            executable.parent.mkdir(parents=True)
            executable.write_bytes(b"executable")
            executable.chmod(0o755)
            with patch.object(self.lab, "sign") as sign:
                copied = self.lab.copy_framework(source, root / "lab", "test-identity")
            self.assertEqual(executable.read_bytes(), b"executable")
            self.assertNotEqual(copied, source)
            self.assertTrue(copied.is_dir())
            self.assertTrue(sign.called)
            for call in sign.call_args_list:
                self.assertTrue(call.args[0].is_relative_to(root / "lab"))

    def test_framework_signing_visits_nested_code_before_its_container(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            source = root / "source/Sparkle.framework"
            files = [
                "Versions/B/Sparkle",
                "Versions/B/Autoupdate",
                "Versions/B/Updater.app/Contents/MacOS/Updater",
                "Versions/B/Updater.app/Contents/XPCServices/Worker.xpc/Contents/MacOS/Worker",
                "Versions/B/Updater.app/Contents/Frameworks/Nested.framework/Versions/A/Nested",
                "Versions/B/Updater.app/Contents/Helpers/worker",
            ]
            for name in files:
                path = source / name
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_bytes(b"executable")
                path.chmod(0o755)
            (source / "Versions/Current").symlink_to("B")
            (source / "Sparkle").symlink_to("Versions/Current/Sparkle")
            (source / "Updater.app").symlink_to("Versions/Current/Updater.app")
            visited = []

            def check_order(path, identity):
                relative = path.relative_to(root / "copy/Sparkle.framework")
                if relative == Path("Versions/B/Sparkle"):
                    self.assertIn(Path("Versions/B/Updater.app"), visited)
                for nested in path.rglob("*") if path.is_dir() else []:
                    if not nested.is_symlink() and nested.suffix in (".app", ".xpc", ".framework"):
                        self.assertIn(nested.relative_to(root / "copy/Sparkle.framework"), visited)
                self.assertEqual(identity, "test-identity")
                self.assertFalse(path.is_symlink())
                visited.append(relative)

            with patch.object(self.lab, "sign", side_effect=check_order):
                self.lab.copy_framework(source, root / "copy", "test-identity")
            self.assertEqual(visited[-1], Path("."))
            self.assertEqual(len(visited), len(set(visited)))
            self.assertNotIn(Path("Versions/B/Sparkle"), visited)
            self.assertIn(Path("Versions/B/Autoupdate"), visited)
            self.assertIn(Path("Versions/B/Updater.app/Contents/Helpers/worker"), visited)

    def test_framework_bundle_executables_are_signed_as_bundles(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            source = root / "source/Sparkle.framework"
            app = source / "Versions/B/Updater.app"
            executable = app / "Contents/MacOS/ActualUpdater"
            executable.parent.mkdir(parents=True)
            executable.write_bytes(b"executable")
            executable.chmod(0o755)
            (app / "Contents/Info.plist").write_bytes(plistlib.dumps({"CFBundleExecutable": "ActualUpdater"}))
            with patch.object(self.lab, "sign") as sign:
                self.lab.copy_framework(source, root / "copy", "test-identity")
            paths = [call.args[0].relative_to(root / "copy/Sparkle.framework") for call in sign.call_args_list]
            self.assertEqual(paths, [Path("Versions/B/Updater.app"), Path(".")])


if __name__ == "__main__":
    unittest.main()
