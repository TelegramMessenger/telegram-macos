from pathlib import Path
import unittest

script = Path(__file__).with_name('signed-run.sh')

class SignedWrapperTests(unittest.TestCase):
    def test_rejects_extra_arguments(self):
        source = script.read_text()
        self.assertIn('[[ $# -ne 1 ]]', source)

    def test_requires_identity_before_building(self):
        source = script.read_text()
        self.assertIn('${IMAGE_LAB_SIGN_IDENTITY:?', source)
        self.assertLess(source.index('${IMAGE_LAB_SIGN_IDENTITY:?'), source.index('bash tools/tests/image-service-lab/run.sh'))

    def test_propagates_budgets_and_profiles(self):
        source = script.read_text()
        self.assertIn('--assert-budgets', source)
        self.assertIn('--profile-main "$1"', source)
        runner = script.parent.parent / 'image-service-lab/run.sh'
        source = runner.read_text()
        self.assertIn('prepare_local_head.py', source)
        self.assertIn('prepare_production.py', source)
        self.assertIn('--sign "$identity"', source)
        self.assertIn('--mode service', source)
        self.assertIn('--mode local', source)
        self.assertIn('summary_status != 0', source)

if __name__ == '__main__':
    unittest.main()
