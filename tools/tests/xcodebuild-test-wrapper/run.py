import os
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[3]
wrapper = root / 'scripts/xcodebuild-test-with-metallibs.sh'
fake = '#!/bin/bash\nprintf "%s\\n" "$*" >> "$XCODEBUILD_LOG"\n'

with tempfile.TemporaryDirectory(prefix='xcodebuild-test-wrapper-') as directory:
    directory = Path(directory)
    (directory / 'bin').mkdir()
    (directory / 'bin/xcodebuild').write_text(fake)
    (directory / 'bin/xcodebuild').chmod(0o755)
    log = directory / 'calls.log'
    bundle = directory / 'Result.xcresult'
    environment = dict(os.environ, PATH=f"{directory / 'bin'}:{os.environ['PATH']}", XCODEBUILD_LOG=str(log))
    arguments = ['-scheme', 'ChatUI', '-derivedDataPath', str(directory / 'dd'), '-resultBundlePath', str(bundle), '-only-testing:ChatUITests/Example/testOne']
    result = subprocess.run(['/bin/bash', str(wrapper), *arguments], env=environment, capture_output=True, text=True)
    assert result.returncode == 0, result.stderr
    build, test = log.read_text().splitlines()
    assert build.startswith('build-for-testing '), build
    assert '-resultBundlePath' not in build and str(bundle) not in build, build
    assert '-only-testing:ChatUITests/Example/testOne' in build and f"-derivedDataPath {directory / 'dd'}" in build, build
    assert test.startswith('test-without-building '), test
    assert f'-resultBundlePath {bundle}' in test, test
    assert '-skipPackagePluginValidation' in build and '-skipPackagePluginValidation' in test
    print('xcodebuild-test-wrapper: build-for-testing omits -resultBundlePath, test-without-building keeps it')
