from pathlib import Path
import os
import subprocess
import tempfile

root = Path(__file__).resolve().parents[3]
main = (root / 'packages/LottiePlayer/Sources/LottiePlayer/LottiePlayer.swift').read_text()
share = (root / 'TelegramShare/SELottiePlayer.swift').read_text()

def section(source, start, end):
    begin = source.index(start)
    return source[begin:source.index(end, begin)]

fixture = Path(__file__).with_name('AnimationFailureTests.swift').read_text()
for name, source in [('MAIN', main), ('SHARE', share)]:
    task = section(source, '        framesTask = ThreadPoolTask {', '        let frameThreadPool =')
    fixture = fixture.replace('__' + name + '_TASK__', task)
context = section(share, 'public final class SE_AnimationPlayerContext {', 'public struct SE_LottieAnimationEntryKey')
fixture = fixture.replace('__SHARE_CONTEXT__', context)
fixture = fixture.replace('__MAIN_START_INITIALIZATION__', section(main, '    private func startInitialization() {', '    private func completeInitialization('))
fixture = fixture.replace('__SHARE_START_INITIALIZATION__', section(share, '    private func startWebPInitialization() {', '    private func completeInitialization('))
with tempfile.TemporaryDirectory(prefix='image-animation-failure-') as directory:
    directory = Path(directory)
    (directory / 'Package.swift').write_text('''// swift-tools-version:5.9
import PackageDescription
let package = Package(name: "AnimationFailure", platforms: [.macOS(.v10_13)], targets: [.testTarget(name: "AnimationFailureTests", path: "Tests")])
''')
    (directory / 'Tests').mkdir()
    (directory / 'Tests/AnimationFailureTests.swift').write_text(fixture)
    environment = dict(os.environ)
    environment['CLANG_MODULE_CACHE_PATH'] = str(directory / 'clang-cache')
    environment['SWIFTPM_MODULECACHE_OVERRIDE'] = str(directory / 'clang-cache')
    raise SystemExit(subprocess.run(['swift', 'test', '--package-path', str(directory), '--disable-sandbox', '--jobs', '4'], env=environment).returncode)
