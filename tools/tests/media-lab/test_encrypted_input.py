import copy
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

from test_slice import slice_report
from evaluate import evaluate
from prepare_baseline import BETA, git_bytes

ROOT = Path(__file__).resolve().parents[3]
LAB = ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeLab'
INPUT_PATH = 'production-encrypted-MediaBox'


def encrypted_report():
    report = slice_report()
    for part in [report['steady_state_first_use'], report['recovery']] + report['cases']:
        part['input_path'] = INPUT_PATH
    for field in ['reencrypted_poisoned', 'changed_payload_not_poisoned', 'encrypted_inputs_verified']:
        report['recovery'][field] = True
    return report


class EncryptedInputTests(unittest.TestCase):
    def test_production_wrapper_with_real_encrypted_media_box_reads(self):
        media = ROOT / 'submodules/telegram-ios'
        pin = subprocess.check_output(['git', '-C', str(ROOT), 'ls-tree', BETA, 'submodules/telegram-ios'], text=True).split()[2]
        with tempfile.TemporaryDirectory(prefix='media-encrypted-input-') as directory:
            directory = Path(directory)
            sources = []
            for name in ['MediaBoxFileCipher.swift', 'MediaBoxContent.swift']:
                relative = 'submodules/Postbox/Sources/' + name
                content = git_bytes(media, pin, relative)
                self.assertEqual(content, (media / relative).read_bytes(), 'Lab must use the production encryption implementation')
                target = directory / name
                target.write_bytes(content)
                sources.append(str(target))
            support = Path(__file__).with_name('baseline-support') / 'Postbox.swift'
            sources.append(str(support))
            sources.append(str(ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeXPC/MediaDecodeFailurePolicy.swift'))
            wrapper = (LAB / 'WebMInput.swift').read_text().split('#if canImport(Postbox)\nimport Postbox\n', 1)[1].split('#else', 1)[0]
            client = (ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeXPC/MediaDecodeClient.swift').read_text()
            digest = client.split('    static func digest(_ data:', 1)[1].split('    static func identity(', 1)[0]
            digest = 'enum MediaDecodeInput { static func digest(_ data:' + digest + '}\n'
            (directory / 'main.swift').write_text('import Foundation\nimport CommonCrypto\n' + digest + wrapper + Path(__file__).with_name('encrypted-input-support.swift').read_text())
            result = subprocess.run(['swiftc', '-O', *sources, str(directory / 'main.swift'), '-o', str(directory / 'test')], env=dict(os.environ, CLANG_MODULE_CACHE_PATH='/tmp/media-clang-cache'), capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            result = subprocess.run([str(directory / 'test')], capture_output=True, text=True, timeout=15)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertIn('off-main forwarding, plaintext control passed', result.stdout)

    def test_plaintext_or_missing_input_evidence_cannot_pass(self):
        good = encrypted_report()
        self.assertTrue(evaluate(good)['passed'])
        for section in ['steady_state_first_use', 'recovery', 'webm-grid', 'webm-emoji-chat']:
            for value in [None, 'descriptor-plaintext']:
                report = copy.deepcopy(good)
                part = report.get(section) or next(case for case in report['cases'] if case['name'] == section)
                part['input_path'] = value
                self.assertFalse(evaluate(report)['passed'], (section, value))

    def test_encrypted_quarantine_evidence_is_mandatory(self):
        for field in ['reencrypted_poisoned', 'changed_payload_not_poisoned', 'encrypted_inputs_verified']:
            for value in [False, None]:
                report = encrypted_report()
                report['recovery'][field] = value
                self.assertFalse(evaluate(report)['passed'], (field, value))

    def test_plaintext_wrapper_cost_is_compared_to_beta_after_prewarm(self):
        for value in [None, {}, {'baseline': {}, 'isolated': {}}]:
            report = encrypted_report()
            report['steady_state_first_use']['plaintext'] = value
            self.assertFalse(evaluate(report)['passed'])
        report = encrypted_report()
        report['steady_state_first_use']['plaintext']['isolated']['first_frame_ms'] = 100
        self.assertFalse(evaluate(report)['passed'])

    def test_plaintext_migration_quarantine_evidence_is_mandatory(self):
        for field in ['plaintext_migration_poisoned', 'plaintext_redownload_poisoned']:
            for value in [False, None]:
                report = encrypted_report()
                report['recovery'][field] = value
                self.assertFalse(evaluate(report)['passed'], (field, value))

    def test_lab_compiles_the_production_input_wrapper(self):
        path = LAB / 'WebMInput.swift'
        self.assertTrue(path.exists(), 'Lab omits production input wrapper')
        production = (ROOT / 'packages/LottiePlayer/Sources/LottiePlayer/IsolatedMediaInput.swift').read_text()
        reader = production[production.index('public final class IsolatedMediaFileInput'):production.index('public final class IsolatedMediaResourceInput')]
        wrapper = production[production.index('public func openIsolatedMedia'):production.index('public func isolatedMediaPreparedImage')]
        wrapper = wrapper.replace('public func openIsolatedMedia(', 'func mediaLabOpenIsolatedMedia(client: MediaDecodeClient, ').replace('MediaDecodeClient.shared', 'client')
        self.assertIn(reader, path.read_text())
        self.assertIn(wrapper, path.read_text())
        result = subprocess.run(['python3', str(Path(__file__).with_name('prepare_input.py')), '--check'], capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_decode_render_and_recovery_all_use_the_wrapper(self):
        for name in ['main.swift', 'Recovery.swift']:
            self.assertIn('mediaLabOpenIsolatedMedia(client: client, path: path', (LAB / name).read_text())
        renderer = Path(__file__).with_name('webm-renderer-support.swift').read_text()
        self.assertIn('mediaLabOpenIsolatedMedia(client: client, path: path', renderer)
        self.assertNotIn('client.open(path:', renderer)
        runner = Path(__file__).with_name('signed-run.sh').read_text()
        self.assertIn('"$lab_dir/prepare_input.py" --check', runner)
        self.assertIn('"$lab_dir/test_encrypted_input.py"', runner)


if __name__ == '__main__':
    unittest.main()
