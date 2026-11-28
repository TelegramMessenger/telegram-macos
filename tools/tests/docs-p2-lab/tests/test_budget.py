from pathlib import Path
import runpy
import unittest

LAB = Path(__file__).resolve().parents[1]

class BudgetTests(unittest.TestCase):
    def result(self):
        return {'cases': [{'name': name, 'baseline_ms': [1.0] * 31, 'isolated_ms': [1.0] * 31, 'equivalent': True} for name in ['rtf-small', 'rtf-document', 'rtfd-document', 'markdown-document', 'markdown-prepared', 'svg-favicon']], 'recovery': True, 'terminal_replay': True, 'main_max_gap_ms': 5.0, 'svg_favicon': True, 'lockdown_markdown': True, 'formula_presentation': True, 'formula_pixels': True, 'assistant_links': True, 'svg_document': True, 'paginated_preview': True}

    def test_missing_or_failed_review_regression_fails(self):
        for key in ['svg_favicon', 'lockdown_markdown', 'formula_presentation', 'formula_pixels', 'assistant_links', 'svg_document', 'paginated_preview']:
            for value in [None, False]:
                result = self.result()
                result[key] = value
                self.assertTrue(self.check(result), key)

    def check(self, value):
        return runpy.run_path(str(LAB / 'budget.py'))['failures'](value)

    def test_equal_latency_passes(self):
        self.assertEqual(self.check(self.result()), [])

    def test_slowdown_within_budget_passes(self):
        result = self.result()
        result['cases'][0]['isolated_ms'] = [15.9] + [2.99] * 30
        self.assertEqual(self.check(result), [])

    def test_median_over_two_ms_fails(self):
        result = self.result()
        result['cases'][0]['isolated_ms'] = [1.0] + [3.01] * 30
        self.assertTrue(any('median' in failure for failure in self.check(result)))

    def test_p95_over_five_ms_fails(self):
        result = self.result()
        result['cases'][0]['isolated_ms'] = [1.0] + [1.0] * 27 + [6.01] * 3
        failures = self.check(result)
        self.assertTrue(any('p95' in failure for failure in failures), failures)
        self.assertFalse(any('median' in failure for failure in failures), failures)

    def test_first_use_after_prewarm_over_sixteen_ms_fails(self):
        result = self.result()
        result['cases'][0]['isolated_ms'][0] = 16.01
        self.assertTrue(any('first' in failure for failure in self.check(result)))

    def test_report_keeps_raw_numbers_and_ratios(self):
        report = runpy.run_path(str(LAB / 'budget.py'))['report'](self.result())
        case = report['cases']['rtf-small']
        self.assertEqual(case['baseline_ms']['median'], 1.0)
        self.assertEqual(case['isolated_ms']['p95'], 1.0)
        self.assertEqual(case['ratio']['median'], 1.0)
        self.assertIn('baseline + 2', report['limits'])

    def test_lab_prewarms_before_first_measurement(self):
        source = (LAB / 'Sources/DocsP2Lab/main.swift').read_text()
        run = source.split('func run(output: URL', 1)[1]
        self.assertIn('client.prewarm', run)
        self.assertLess(run.index('client.prewarm'), run.index('benchmark('))

    def test_missing_workload_or_recovery_fails(self):
        result = self.result()
        result['cases'].pop()
        self.assertTrue(self.check(result))
        result = self.result()
        result['terminal_replay'] = False
        self.assertTrue(self.check(result))

    def test_invalid_measurement_or_parity_fails(self):
        for value in [float('nan'), 0, -1]:
            result = self.result()
            result['cases'][0]['isolated_ms'][0] = value
            self.assertTrue(self.check(result))
        result = self.result()
        result['cases'][0]['equivalent'] = False
        self.assertTrue(self.check(result))

    def test_failed_parity_reports_the_observed_outputs(self):
        source = (LAB / 'Sources/DocsP2Lab/main.swift').read_text()
        self.assertIn('baseline_output', source)
        self.assertIn('isolated_output', source)
        self.assertIn('"width":', source)
        self.assertIn('"height":', source)

    def test_prepared_markdown_has_pinned_same_run_baseline(self):
        self.assertIn('originalPreparedMarkdown', (LAB / 'prepare.py').read_text())
        self.assertIn('client.importPreparedMarkdown', (LAB / 'Sources/DocsP2Lab/main.swift').read_text())

    def test_svg_baseline_uses_pinned_native_sources(self):
        source = (LAB / 'prepare.py').read_text()
        self.assertIn('BaselineSvg', source)
        self.assertIn('git_svg_sources', source)

    def test_runner_has_single_argument_and_signing_contract(self):
        source = (LAB / 'signed-run.sh').read_text()
        self.assertIn('"$#" -ne 1', source)
        self.assertIn('IMAGE_LAB_SIGN_IDENTITY', source)
        self.assertIn('budget.py', source)
        self.assertNotIn('|| true', source)

if __name__ == '__main__':
    unittest.main()
