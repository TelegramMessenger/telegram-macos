import os
from pathlib import Path
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[3]


class ServiceBatchTests(unittest.TestCase):
    def test_range_batches_flush_before_io_and_preserve_pending_output(self):
        service = (ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeServer/MediaDecodeService.swift').read_text()
        reader = service[service.index('private final class MediaDecodeInputReader'):service.index('private final class MediaDecodeSession')]
        method = service.split('    private func readAudioBatch(', 1)[1].split('    func releaseFrame(', 1)[0]
        resources = (ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeServer/MediaDecodeResources.swift').read_text().split('enum MediaDecodeAudioFormat', 1)[1]
        with tempfile.TemporaryDirectory(prefix='media-service-batch-') as directory:
            directory = Path(directory)
            (directory / 'Tests').mkdir()
            (directory / 'Package.swift').write_text('// swift-tools-version:5.9\nimport PackageDescription\nlet package = Package(name: "ServiceBatch", platforms: [.macOS(.v10_13)], targets: [.testTarget(name: "Tests", path: "Tests")])\n')
            support = Path(__file__).with_name('service-batch-tests.swift').read_text()
            support = support.replace('BATCH_READER_IMPLEMENTATION', reader)
            support = support.replace('BATCH_METHOD_IMPLEMENTATION', '    func readAudioBatch(' + method)
            (directory / 'Tests/Tests.swift').write_text(support + '\nenum MediaDecodeAudioFormat' + resources)
            environment = dict(os.environ, CLANG_MODULE_CACHE_PATH='/tmp/media-clang-cache', SWIFTPM_MODULECACHE_OVERRIDE='/tmp/media-swift-cache')
            result = subprocess.run(['swift', 'test', '--build-system', 'native', '--package-path', str(directory), '--disable-sandbox', '--jobs', '4'], env=environment, capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)


if __name__ == '__main__':
    unittest.main()
