from pathlib import Path
import os
import subprocess
import tempfile

root = Path(__file__).resolve().parents[3]
base = 'night-base-media:tools/tests/gif-player-lifecycle/'
runner = subprocess.check_output(['git', 'show', base + 'run.py'], cwd=root, text=True)
fixture = (root / 'tools/tests/gif-player-lifecycle/RendererTests.swift').read_text()
start = fixture.index('        let writer = try! AVAssetWriter(')
end = fixture.index('    override class func tearDown()', start)
fixture = fixture[:start] + '        try! FileManager.default.copyItem(atPath: "' + str(root / 'tools/tests/video-playback/fixtures/h264.mp4') + '", toPath: video.path)\n    }\n' + fixture[end:]
fixture = fixture.replace('    override func tearDown() {', '    override func setUpWithError() throws {\n        if ProcessInfo.processInfo.environment["MEDIA_BACKEND_SKIP_SURFACE_TESTS"] == "1" { throw XCTSkip("AVFoundation decode unavailable in unsigned diagnostic; driver runs the full beta lifecycle suite") }\n    }\n    override func tearDown() {')
fixture = 'import AVFoundation\nfunc mediaBoxAsset(path: String, pathExtension: String) -> AVURLAsset { AVURLAsset(url: URL(fileURLWithPath: path)) }\n' + fixture
runner = runner.replace("['swift', 'test',", "['swift', 'test', '--build-system', 'native',")
runner = runner.replace('root = Path(__file__).resolve().parents[3]', 'root = Path(' + repr(str(root)) + ')')
runner = runner.replace('packages/GIFPlayer/Sources/GIFPlayer/GIFPlayerView.swift', 'packages/TelegramMedia/Sources/LocalRecordingPreviewView.swift')
runner = runner.replace("source = source.replace('fileprivate '", "source = source.replace('LocalRecordingPreviewView', 'GIFPlayerView').replace('LocalRecordingPreviewData', 'AVGifData').replace('localRecordingSampleBufferQueue', 'sampleBufferQueue')\nsource = source.replace('fileprivate '")
with tempfile.TemporaryDirectory(prefix='media-local-round-') as directory:
    directory = Path(directory)
    (directory / 'run.py').write_text(runner)
    (directory / 'RendererTests.swift').write_text(fixture)
    environment = dict(os.environ, CLANG_MODULE_CACHE_PATH='/tmp/media-h2-clang', SWIFTPM_MODULECACHE_OVERRIDE='/tmp/media-h2-clang')
    raise SystemExit(subprocess.run(['python3', str(directory / 'run.py')], env=environment).returncode)
