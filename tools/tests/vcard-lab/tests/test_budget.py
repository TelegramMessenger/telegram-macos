import importlib.util
from pathlib import Path
import subprocess
import tempfile
import unittest


class VCardLabBudgetTests(unittest.TestCase):
    def test_prefetch_cannot_hide_slow_cold_complete_delivery(self):
        report = self.report()
        report.update(displayed_budget_version=1, displayed_sandbox_verified=True)
        for case in report['cases']:
            case.update(displayed_complete=True, displayed_dwell_ns=[300000000] * 51, displayed_baseline_ns=[100] * 51, displayed_isolated_ns=[100] * 51)
        report['cold_launch_ns'] = [60000000] * 20
        self.assertTrue(any('cold' in failure for failure in self.budget.evaluate(report)['failures']))

    def test_independence_results_survive_each_native_failure(self):
        helper = Path(__file__).resolve().parents[1] / 'Sources/VCardLab/ContentionChecks.swift'
        checks = '''
enum Failure: Error { case native }
var ranPDF = false
let recognitionFailure = verifyContention(recognition: { throw Failure.native }, pdf: { ranPDF = true })
precondition(ranPDF && !recognitionFailure.recognition && recognitionFailure.pdf && recognitionFailure.errors.count == 1)
let pdfFailure = verifyContention(recognition: {}, pdf: { throw Failure.native })
precondition(pdfFailure.recognition && !pdfFailure.pdf && pdfFailure.errors.count == 1)
let bothFailed = verifyContention(recognition: { throw Failure.native }, pdf: { throw Failure.native })
precondition(!bothFailed.recognition && !bothFailed.pdf && bothFailed.errors.count == 2)
let passed = verifyContention(recognition: {}, pdf: {})
precondition(passed.recognition && passed.pdf && passed.errors.isEmpty)
'''
        with tempfile.TemporaryDirectory(prefix='vcard-contention-') as directory:
            output = Path(directory)
            source = output / 'main.swift'
            source.write_text(checks)
            base = ['xcrun', 'swiftc', '-module-cache-path', str(output / 'modules'), str(helper), str(source)]
            subprocess.run(base + ['-target', 'x86_64-apple-macos10.13', '-typecheck'], check=True)
            subprocess.run(base + ['-o', str(output / 'checks')], check=True)
            subprocess.run([str(output / 'checks')], check=True)

    def test_pdf_independence_is_checked_after_recognition_failure(self):
        source = (Path(__file__).resolve().parents[1] / 'Sources/VCardLab/main.swift').read_text()
        self.assertNotIn('if let busyOperation, contentionErrors.isEmpty', source)

    def test_native_completion_uses_the_production_watchdog_window(self):
        source = (Path(__file__).resolve().parents[1] / 'Sources/VCardLab/Contention.swift').read_text()
        self.assertIn('Date(timeIntervalSinceNow: DocumentLimits.watchdog + 5)', source)

    def test_native_errors_cannot_be_hidden_by_completion_flags(self):
        report = self.report()
        report['contention_errors'] = ['recognition timed out']
        self.assertTrue(self.budget.evaluate(report)['failures'])

    def test_displayed_measurements_cannot_disable_unprepared_delivery_budgets(self):
        for field in ['fresh_isolated_ns']:
            with self.subTest(field=field):
                report = self.report()
                report['displayed_budget_version'] = 1
                report['displayed_sandbox_verified'] = True
                for case in report['cases']:
                    case.update(displayed_complete=True, displayed_dwell_ns=[300000000] * 51, displayed_baseline_ns=[100] * 51, displayed_isolated_ns=[100] * 51)
                report['cases'][0][field] = [6000000] * 50
                self.assertTrue(self.budget.evaluate(report)['failures'])

    def test_displayed_acceptance_requires_measurements_during_recognition(self):
        report = self.report()
        report['displayed_budget_version'] = 1
        report['displayed_sandbox_verified'] = True
        for case in report['cases']:
            case.update(displayed_complete=True, displayed_dwell_ns=[300000000] * 51, displayed_baseline_ns=[100] * 51, displayed_isolated_ns=[100] * 51)
        del report['cases'][0]['recognition_isolated_ns']
        self.assertTrue(any('recognition' in failure for failure in self.budget.evaluate(report)['failures']))

    def test_contention_checks_independence_and_reports_errors_before_cleanup(self):
        source = (Path(__file__).resolve().parents[1] / 'Sources/VCardLab/Contention.swift').read_text()
        self.assertIn('org.telegram.vcard-lab.DocumentService', source)
        self.assertIn('whileBusy', source)
        self.assertIn('intentionalInvalidation', source)
        self.assertIn('native_result_valid', source)

    def setUp(self):
        spec = importlib.util.spec_from_file_location('vcard_budget', Path(__file__).resolve().parents[1] / 'budget.py')
        self.budget = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(self.budget)

    def report(self):
        return {'baseline_revision': '8c4109ea0', 'cold_launch_ns': [1000000] * 20, 'cold_launch_baseline_ns': [1000000] * 20, 'cold_launch_parity': True, 'sandbox_verified': True, 'recovery_verified': True, 'parser_crash_verified': True, 'fallback_verified': True, 'same_payload_rejected': True, 'unrelated_recovery_verified': True, 'contact_independent_of_recognition': True, 'contact_independent_of_pdf': True, 'cases': [dict(name=name, parity=True, preview_parity=True, cold_baseline_ns=100, cold_isolated_ns=100, cold_preview_ns=100, baseline_ns=[100] * 50, isolated_ns=[100] * 50, preview_ns=[100] * 50, fresh_baseline_ns=[100] * 50, fresh_isolated_ns=[100] * 50, recognition_complete=True, recognition_busy=True, recognition_baseline_ns=[100] * 51, recognition_isolated_ns=[100] * 51, recognition_dwell_ns=[300000000] * 51) for name in ['small', 'full']]}

    def test_cold_launch_open_has_fifty_millisecond_p95(self):
        report = self.report()
        report['cold_launch_ns'] = [1000000] * 19 + [200000000]
        self.assertEqual(self.budget.evaluate(report)['failures'], [])
        report['cold_launch_ns'] = [1000000] * 18 + [50000001] * 2
        self.assertTrue(any('cold_launch' in failure for failure in self.budget.evaluate(report)['failures']))

    def test_cold_launch_samples_and_parity_are_required(self):
        for change in [dict(cold_launch_ns=[1000000] * 19), dict(cold_launch_ns=[0] * 20), dict(cold_launch_parity=False)]:
            report = self.report()
            report.update(change)
            self.assertTrue(self.budget.evaluate(report)['failures'])
        report = self.report()
        del report['cold_launch_ns']
        self.assertTrue(self.budget.evaluate(report)['failures'])

    def test_immediate_cold_and_repeated_delivery_are_reported_without_gating(self):
        report = self.report()
        report['cases'][0].update(cold_isolated_ns=126000000, isolated_ns=[101] * 50, preview_ns=[101] * 50)
        result = self.budget.evaluate(report)
        self.assertEqual(result['failures'], [])
        statistics = {(c['case'], c['statistic']): c for c in result['comparisons']}
        self.assertEqual(statistics[('small', 'cold')]['isolated_ns'], 126000000)
        self.assertIsNone(statistics[('small', 'cold')]['budget'])
        self.assertIn(('small', 'cold_launch_p95'), statistics)

    def test_fresh_delivery_allows_quarter_or_five_milliseconds(self):
        report = self.report()
        report['cases'][0].update(fresh_baseline_ns=[10000000] * 50, fresh_isolated_ns=[12500000] * 50)
        self.assertEqual(self.budget.evaluate(report)['failures'], [])
        report['cases'][0].update(fresh_isolated_ns=[12600000] * 50)
        self.assertTrue(any('fresh_' in value for value in self.budget.evaluate(report)['failures']))
        report['cases'][0].update(fresh_baseline_ns=[100] * 50, fresh_isolated_ns=[4999999] * 50)
        self.assertEqual(self.budget.evaluate(report)['failures'], [])
        report['cases'][0].update(fresh_isolated_ns=[5000000] * 50)
        self.assertTrue(any('fresh_' in value for value in self.budget.evaluate(report)['failures']))

    def test_contacts_require_independence_from_recognition_and_pdf(self):
        for flag in ['contact_independent_of_recognition', 'contact_independent_of_pdf']:
            for value in [False, None]:
                report = self.report()
                report[flag] = value
                self.assertIn(flag + ' is not true', self.budget.evaluate(report)['failures'])

    def test_signed_lab_exercises_separate_services(self):
        lab = Path(__file__).resolve().parents[1]
        source = (lab / 'Sources/VCardLab/Contention.swift').read_text()
        self.assertIn('NSXPCConnection(serviceName:', source)
        self.assertIn('.recognition', source)
        self.assertIn('.pdf', source)
        self.assertIn('boardSlotBusy', source)
        self.assertIn('contact_independent_of_recognition', (lab / 'Sources/VCardLab/main.swift').read_text())

    def test_equal_cost_passes(self):
        self.assertEqual(self.budget.evaluate(self.report())['failures'], [])

    def test_any_fresh_or_displayed_slowdown_beyond_budget_fails(self):
        report = self.report()
        report['cases'][0]['fresh_baseline_ns'] = [10000000] * 50
        report['cases'][0]['fresh_isolated_ns'] = [12600000] * 50
        self.assertTrue(self.budget.evaluate(report)['failures'])

    def test_missing_duplicate_invalid_or_short_samples_fail(self):
        for cases in [[], self.report()['cases'] * 2]:
            report = self.report()
            report['cases'] = cases
            self.assertTrue(self.budget.evaluate(report)['failures'])
        for samples in [[100], [float('nan')] * 50, [0] * 50]:
            report = self.report()
            report['cases'][0]['isolated_ns'] = samples
            self.assertTrue(self.budget.evaluate(report)['failures'])

    def test_parity_sandbox_and_recovery_are_required(self):
        for field in ['sandbox_verified', 'recovery_verified']:
            report = self.report()
            report[field] = False
            self.assertTrue(self.budget.evaluate(report)['failures'])
        report = self.report()
        report['cases'][0]['parity'] = False
        self.assertTrue(self.budget.evaluate(report)['failures'])

    def test_runner_keeps_signing_baseline_and_budget_contract(self):
        lab = Path(__file__).resolve().parents[1]
        runner = (lab / 'signed-run.sh').read_text()
        self.assertIn('"$#" -ne 1', runner)
        self.assertIn('IMAGE_LAB_SIGN_IDENTITY', runner)
        self.assertIn('budget.py', runner)
        self.assertIn('codesign --verify', runner)
        self.assertIn('DocumentFastService/DocumentFastService.entitlements', runner)
        self.assertIn('DocumentRecognitionService/DocumentRecognitionService.entitlements', runner)
        prepare = (lab / 'prepare.py').read_text()
        self.assertIn('git', prepare)
        self.assertIn('8c4109ea0', prepare)
        self.assertIn('baseline-provenance.json', prepare)
        self.assertIn('DocumentFastService.xpc', prepare)
        self.assertIn('DocumentRecognitionService.xpc', prepare)

    def test_sandbox_acceptance_uses_handshake_independently_of_parser_prewarm(self):
        source = (Path(__file__).resolve().parents[1] / 'Sources/VCardLab/main.swift').read_text()
        self.assertNotIn('client.prewarm', source)
        self.assertIn('stage == .sandboxConfirmed', source)

    def test_opening_samples_and_plain_text_parity_are_required(self):
        for field in ['preview_ns', 'cold_preview_ns', 'preview_parity']:
            report = self.report()
            del report['cases'][0][field]
            self.assertTrue(self.budget.evaluate(report)['failures'])

    def test_diagnostic_runs_cannot_pass_signed_acceptance(self):
        for flag in ['native_only', 'opening_only']:
            report = self.report()
            report[flag] = True
            self.assertTrue(self.budget.evaluate(report)['failures'])

    def test_crash_is_injected_in_guarded_helper_parser(self):
        lab = Path(__file__).resolve().parents[1]
        host = (lab / 'Sources/VCardLab/main.swift').read_text()
        service = (lab / 'Sources/VCardLabService/main.swift').read_text()
        self.assertNotIn('SIGKILL', host)
        self.assertIn('DocumentContactLab.parserEntered', service)
        self.assertIn('raise(SIGABRT)', service)
        self.assertIn('-DVCARD_LAB', (lab / 'signed-run.sh').read_text())

    def test_recovery_conditions_have_independent_acceptance_flags(self):
        for flag in ['parser_crash_verified', 'fallback_verified', 'same_payload_rejected', 'unrelated_recovery_verified']:
            report = self.report()
            report[flag] = False
            self.assertIn(flag + ' is not true', self.budget.evaluate(report)['failures'])

    def test_cached_delivery_cannot_replace_fresh_contact_budget(self):
        report = self.report()
        report['cases'][0]['fresh_baseline_ns'] = [100] * 50
        report['cases'][0]['fresh_isolated_ns'] = [5000001] * 50
        self.assertTrue(any('fresh_' in value for value in self.budget.evaluate(report)['failures']))

    def test_displayed_complete_details_have_five_percent_budget(self):
        report = self.report()
        report['displayed_budget_version'] = 1
        report['displayed_sandbox_verified'] = True
        for case in report['cases']:
            case.update(displayed_complete=True, displayed_dwell_ns=[300000000] * 51, displayed_baseline_ns=[100] * 51, displayed_isolated_ns=[105] * 51)
        self.assertEqual(self.budget.evaluate(report)['failures'], [])
        report['cases'][0]['displayed_isolated_ns'] = [106] * 51
        self.assertTrue(self.budget.evaluate(report)['failures'])

    def test_displayed_budget_requires_real_dwell_and_complete_fresh_records(self):
        for change in [dict(displayed_complete=False), dict(displayed_dwell_ns=[299999999] * 51), dict(displayed_isolated_ns=[1] * 50)]:
            report = self.report()
            report['displayed_budget_version'] = 1
            report['displayed_sandbox_verified'] = True
            for case in report['cases']:
                case.update(displayed_complete=True, displayed_dwell_ns=[300000000] * 51, displayed_baseline_ns=[100] * 51, displayed_isolated_ns=[100] * 51)
            report['cases'][0].update(change)
            self.assertTrue(self.budget.evaluate(report)['failures'])

    def test_displayed_helper_requires_its_own_sandbox_confirmation(self):
        report = self.report()
        report['displayed_budget_version'] = 1
        report['displayed_sandbox_verified'] = False
        for case in report['cases']:
            case.update(displayed_complete=True, displayed_dwell_ns=[300000000] * 51, displayed_baseline_ns=[100] * 51, displayed_isolated_ns=[100] * 51)
        self.assertTrue(self.budget.evaluate(report)['failures'])


if __name__ == '__main__':
    unittest.main()
