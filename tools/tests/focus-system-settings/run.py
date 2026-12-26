import argparse
from datetime import datetime
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import subprocess


LAUNCH_SERVICES = '/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister'


def require_hosted_runner():
    if os.environ.get('GITHUB_ACTIONS') != 'true' or os.environ.get('RUNNER_ENVIRONMENT') != 'github-hosted':
        raise SystemExit('System Settings tests run only on disposable GitHub-hosted macOS runners.')
    if os.uname().sysname != 'Darwin':
        raise SystemExit('System Settings tests require macOS.')


def command(arguments, log, check=True, timeout=60):
    with log.open('a') as stream:
        stream.write('Command: ' + repr(arguments) + '\n')
        stream.flush()
        result = subprocess.run(arguments, stdout=stream, stderr=subprocess.STDOUT, timeout=timeout)
    if check and result.returncode:
        print('\n'.join(log.read_text().splitlines()[-70:]))
        raise subprocess.CalledProcessError(result.returncode, arguments)
    return result


def relocate_target(value, original, application):
    if isinstance(value, dict):
        for key, child in value.items():
            value[key] = relocate_target(child, original, application)
    elif isinstance(value, list):
        return [relocate_target(child, original, application) for child in value]
    elif isinstance(value, str):
        return value.replace(str(original), str(application)).replace(
            "__TESTROOT__/Debug/" + original.name, str(application)
        )
    return value


def install_fixture(manifest, output):
    original = Path(manifest['app'])
    destination = Path.home() / 'Applications' / original.name
    destination.parent.mkdir(exist_ok=True)
    if destination.exists():
        raise RuntimeError(f'Refusing to replace an existing fixture: {destination}')
    command([LAUNCH_SERVICES, '-u', str(original)], output / 'registration.log', check=False)
    shutil.move(str(original), destination)
    command([LAUNCH_SERVICES, '-f', str(destination)], output / 'registration.log')
    command(['pluginkit', '-m', '-A', '-D', '-v', '-i', manifest['bundle_id'] + '.FocusIntents'],
            output / 'registration.log', check=False)
    source = Path(manifest['xctestrun'])
    run = plistlib.loads(source.read_bytes())
    relocate_target(run, original, destination)
    target = source.with_name('FocusSystemSettings-installed.xctestrun')
    target.write_bytes(plistlib.dumps(run))
    return destination, target


def collect_diagnostics(output, manifest):
    command(['pluginkit', '-m', '-A', '-D', '-v', '-i', manifest['bundle_id'] + '.FocusIntents'],
            output / 'registration.log', check=False)
    command(['/usr/bin/log', 'show', '--last', '15m', '--style', 'compact', '--predicate',
             'process == "Telegram Focus CI" OR process == "Telegram Focus Filters"'],
            output / 'extension-system.log', check=False)
    collect_restore_diagnostics(output, manifest['bundle_id'])


def collect_restore_diagnostics(output, bundle_id):
    ui_log = output / 'ui-tests.log'
    if not ui_log.is_file():
        return
    marker = re.search(r'^FOCUS_UI_RESTORE_EPOCH (\d+)$', ui_log.read_text(), re.MULTILINE)
    if marker is None:
        return
    epoch = int(marker[1])
    start, end = [datetime.fromtimestamp(epoch + offset).strftime('%Y-%m-%d %H:%M:%S') for offset in (-2, 25)]
    processes = re.compile(r'^\d{4}-\d{2}-\d{2} \S+\s+\S+\s+Telegram Focus (?:CI|Filters)\[(\d+):')
    pids = set()
    for line in (output / 'extension-system.log').read_text().splitlines():
        match = processes.match(line) if start <= line[:19] < end else None
        if match:
            pids.add(match[1])
    fixture_terms = [f'eventMessage CONTAINS[c] {json.dumps(bundle_id)}', 'eventMessage CONTAINS "Telegram Focus CI"']
    if pids:
        ids = '(' + '|'.join(sorted(pids)) + ')'
        fixture_terms.append(f'eventMessage MATCHES[c] ".*(pid[ =:]+{ids}([^0-9].*|$)|[(]{ids}[)].*)"')
    daemon = '(process == "linkd" OR process == "sandboxd" OR (process == "kernel" AND eventMessage CONTAINS[c] "Sandbox:"))'
    predicate = daemon + ' AND (' + ' OR '.join(fixture_terms) + ')'
    command(['/usr/bin/log', 'show', '--start', start, '--end', end, '--style', 'compact',
             '--info', '--debug', '--predicate', predicate], output / 'restore-registration.log', check=False)


def main():
    require_hosted_runner()
    parser = argparse.ArgumentParser()
    parser.add_argument('--output', type=Path, required=True)
    args = parser.parse_args()
    output = args.output.resolve()
    manifest = json.loads((output / 'manifest.json').read_text())
    if 'team_id' in manifest or 'xctestrun' not in manifest or manifest.get('bundle_id') != 'org.telegram.FocusSettingsCI':
        raise SystemExit('Only the disposable System Settings test app can run this suite.')
    application, run = install_fixture(manifest, output)
    result = None
    try:
        extension = application / 'Contents/Extensions/FocusIntents.appex'
        info = plistlib.loads((extension / 'Contents/Info.plist').read_bytes())
        command(['xcrun', 'dwarfdump', '--uuid', str(application / 'Contents/MacOS/Telegram Focus CI'),
                 str(extension / 'Contents/MacOS' / info['CFBundleExecutable'])], output / 'installation.log')
        command([str(application / 'Contents/MacOS/Telegram Focus CI'), '--verify-installation'], output / 'installation.log')
        result = command([
            'xcodebuild', 'test-without-building', '-xctestrun', str(run),
            '-destination', 'platform=macOS', '-parallel-testing-enabled', 'NO',
            '-resultBundlePath', str(output / 'SystemSettings.xcresult'),
            '-test-timeouts-enabled', 'YES', '-default-test-execution-time-allowance', '120',
            '-maximum-test-execution-time-allowance', '300',
        ], output / 'ui-tests.log', check=False, timeout=1080)
    finally:
        try:
            collect_diagnostics(output, manifest)
        except subprocess.TimeoutExpired as error:
            print(f'Diagnostic collection timed out: {error.cmd[0]}')
        command([LAUNCH_SERVICES, '-u', str(application)], output / 'registration.log', check=False)
    log_lines = (output / 'ui-tests.log').read_text().splitlines()
    print('\n'.join(line for line in log_lines if 'FOCUS_UI_STEP' in line))
    print('\n'.join(log_lines[-120:]))
    summary = json.loads(subprocess.check_output([
        'xcrun', 'xcresulttool', 'get', 'test-results', 'summary',
        '--path', str(output / 'SystemSettings.xcresult'),
    ], text=True, timeout=30))
    (output / 'test-summary.json').write_text(json.dumps(summary, indent=2) + '\n')
    print(json.dumps(summary, indent=2))
    if result is None or result.returncode:
        raise SystemExit(result.returncode if result else 1)
    expected = {'totalTestCount': 9, 'passedTests': 9, 'failedTests': 0, 'skippedTests': 0, 'expectedFailures': 0}
    if any(summary.get(key) != value for key, value in expected.items()):
        raise RuntimeError(f'Expected nine executed passing UI tests: {summary}')
    print('PASS: all nine real System Settings Focus editor integration tests completed.')


if __name__ == '__main__':
    main()
