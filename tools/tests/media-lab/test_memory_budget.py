import importlib.util
from pathlib import Path
import unittest


class MemoryBudgetTests(unittest.TestCase):
    def module(self):
        path = Path(__file__).with_name('monitor_memory.py')
        self.assertTrue(path.exists(), 'Signed thumbnails need a measured service memory bound')
        spec = importlib.util.spec_from_file_location('monitor_memory', path)
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        return module

    def test_only_this_runs_helpers_are_charged(self):
        module = self.module()
        rows = '1 100 /tmp/lab.app/Contents/XPCServices/MediaDecodeService.xpc/Contents/MacOS/MediaDecodeService\n2 900000 /Applications/Telegram.app/Contents/XPCServices/MediaDecodeService.xpc/Contents/MacOS/MediaDecodeService\n3 500 /tmp/lab.app/Contents/MacOS/MediaDecodeLab\n'
        self.assertEqual(module.helper_memory(rows, '/tmp/lab.app/Contents/XPCServices/'), {1: 100})

    def test_missing_samples_and_over_budget_fail(self):
        module = self.module()
        self.assertFalse(module.accepts({}))
        self.assertTrue(module.accepts({1: 512 * 1024}))
        self.assertFalse(module.accepts({1: 512 * 1024 + 1}))

    def test_peak_is_attributed_to_the_case_and_processes(self):
        module = self.module()
        cases = {}
        module.record_sample(cases, 'thumbnail-pressure/isolated', {10: 600000, 11: 12000})
        module.record_sample(cases, 'thumbnail-pressure/isolated', {10: 100000, 11: 12000})
        module.record_sample(cases, 'thumbnail-h264/baseline', {10: 90000})
        peak = cases['thumbnail-pressure/isolated']
        self.assertEqual(peak['peak_combined_rss_kib'], 612000)
        self.assertEqual(peak['processes_at_peak'], {10: 600000, 11: 12000})
        self.assertEqual(peak['samples'], 2)


if __name__ == '__main__':
    unittest.main()
