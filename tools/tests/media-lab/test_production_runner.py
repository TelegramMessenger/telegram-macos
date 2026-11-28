import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import run_production_scenarios
import typecheck_production


class ProductionRunnerTests(unittest.TestCase):
    def test_preflight_lists_missing_inputs_without_building_or_signing(self):
        with tempfile.TemporaryDirectory() as directory, patch.dict(os.environ, {}, clear=True):
            with patch('run_production_scenarios.subprocess.run') as run:
                with self.assertRaisesRegex(RuntimeError, 'MEDIA_LAB_APP_BUILD_LOG'):
                    run_production_scenarios.preflight(Path(directory))
                run.assert_not_called()
            report = __import__('json').loads((Path(directory) / 'production-prerequisites.json').read_text())
            self.assertFalse(report['ready'])
            self.assertIn('MEDIA_LAB_APP_BUILD_LOG', report['error'])

    def test_release_typecheck_includes_native_target_module_maps(self):
        with tempfile.TemporaryDirectory() as directory, patch('typecheck_production.subprocess.check_output', return_value='/sdk'):
            output = Path(directory)
            intermediate = output / 'Intermediates.noindex/ArchiveIntermediates/Release/IntermediateBuildFilesPath'
            module_map = intermediate / 'OpusBinding.build/Release/OpusBinding-t.build/OpusBinding.modulemap'
            module_map.parent.mkdir(parents=True)
            module_map.write_text('module OpusBinding { header "/source/PublicHeaders/OpusBinding/OpusBinding.h" export * }')
            products = output / 'Intermediates.noindex/ArchiveIntermediates/Release/BuildProductsPath/Release'
            command = typecheck_production.command(output, output, 'x86_64-apple-macos10.13', products=products, intermediates=intermediate)
            self.assertIn(str(products), command)
            self.assertIn('-fmodule-map-file=' + str(module_map), command)
            self.assertIn('-I/source/PublicHeaders', command)

    def test_missing_prebuilt_app_fails_before_signing_or_running(self):
        with tempfile.TemporaryDirectory() as directory, patch.dict(os.environ, {'IMAGE_LAB_SIGN_IDENTITY': 'driver'}, clear=True):
            with patch('run_production_scenarios.subprocess.run') as run:
                with self.assertRaisesRegex(RuntimeError, 'MEDIA_LAB_APP_BUILD_LOG'):
                    run_production_scenarios.run(Path(directory), Path(directory))
                run.assert_not_called()

    def test_same_run_baseline_retains_beta_decoders(self):
        source = run_production_scenarios.baseline_sources()
        self.assertIn('AVAssetVideoDataReader(', source)
        self.assertIn('FFMpegMediaDataReaderV2(', source)
        self.assertIn('AVAssetImageGenerator(', source)
        self.assertNotIn('IsolatedChunkMediaDataReader(', source)
        self.assertNotIn('MediaDecodeClient', source)

    def test_all_app_sources_and_scenario_module_use_10_13(self):
        with tempfile.TemporaryDirectory() as directory, patch('typecheck_production.subprocess.check_output', return_value='/sdk'):
            output = Path(directory)
            maps = output / 'Intermediates.noindex/GeneratedModuleMaps'
            maps.mkdir(parents=True)
            (maps / 'Dependency.modulemap').write_text('module Dependency { export * }')
            target = 'x86_64-apple-macos10.13'
            command = typecheck_production.command(output, output, target)
            self.assertEqual(command[command.index('-module-name') + 1], 'TelegramMedia')
            sources = sorted((typecheck_production.ROOT / 'packages/TelegramMedia/Sources').rglob('*.swift'))
            self.assertTrue(all(str(source) in command for source in sources))
            scenario = output / 'scenario.swift'
            command = typecheck_production.command(output, output, target, module='ProductionScenarios', files=[scenario])
            self.assertEqual(command[command.index('-target') + 1], target)
            self.assertEqual(command[command.index('-module-name') + 1], 'ProductionScenarios')
            self.assertIn(str(scenario), command)
            self.assertNotIn(str(sources[0]), command)


if __name__ == '__main__':
    unittest.main()
