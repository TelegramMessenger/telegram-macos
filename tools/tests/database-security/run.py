import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import time

root = Path(__file__).resolve().parents[3]
parser = argparse.ArgumentParser()
parser.add_argument('--configuration', choices=['debug', 'release'], default='debug')
parser.add_argument('--scratch', type=Path)
parser.add_argument('--unit-scratch', type=Path)
parser.add_argument('--skip-unit-tests', action='store_true')
args = parser.parse_args()


def wait_for(path, process):
    deadline = time.monotonic() + 25
    while not path.exists():
        if process.poll() is not None:
            output, error = process.communicate()
            raise RuntimeError(f'Process exited before checkpoint: {output} {error}')
        if time.monotonic() >= deadline:
            raise TimeoutError(f'Process checkpoint timed out: {path.name}')
        time.sleep(0.01)


with tempfile.TemporaryDirectory(prefix='database-security-') as temporary:
    directory = args.scratch or Path(temporary)
    directory.mkdir(parents=True, exist_ok=True)
    env = os.environ.copy()
    env['CLANG_MODULE_CACHE_PATH'] = str(directory / 'ModuleCache')
    env['SWIFTPM_MODULECACHE_OVERRIDE'] = str(directory / 'ModuleCache')
    common = ['--disable-sandbox', '--build-system', 'native', '--manifest-cache', 'none', '--jobs', '4', '--configuration', args.configuration]
    package = root / 'submodules/BuildConfig'
    if not args.skip_unit_tests:
        subprocess.run(['swift', 'test', '--package-path', str(package), '--scratch-path', str(args.unit_scratch or directory / 'UnitBuild')] + common, env=env, check=True)
    probe = directory / 'Probe'
    (probe / 'Sources').mkdir(parents=True, exist_ok=True)
    (probe / 'LegacySources').mkdir(parents=True, exist_ok=True)
    shutil.copy2(Path(__file__).with_name('ProcessProbe.swift'), probe / 'Sources/main.swift')
    shutil.copy2(Path(__file__).with_name('LegacyProbe.swift'), probe / 'LegacySources/main.swift')
    shutil.copytree(Path(__file__).with_name('LegacyDatabaseFixture'), probe / 'LegacyFixture', dirs_exist_ok=True)
    dependencies = [package, root / 'submodules/telegram-ios/submodules/CryptoUtils', root / 'submodules/telegram-ios/submodules/MurMurHash32']
    dependencies = ', '.join('.package(path: ' + json.dumps(str(path)) + ')' for path in dependencies)
    (probe / 'Package.swift').write_text('''// swift-tools-version:5.9
import PackageDescription
let package = Package(name: "DatabaseSecurityProbe", platforms: [.macOS(.v10_13)], dependencies: [''' + dependencies + '''], targets: [.executableTarget(name: "DatabaseSecurityProbe", dependencies: [.product(name: "BuildConfig", package: "BuildConfig")], path: "Sources"), .target(name: "LegacyDatabaseFixture", dependencies: [.product(name: "BuildConfig", package: "BuildConfig"), .product(name: "CryptoUtils", package: "CryptoUtils"), .product(name: "MurMurHash32", package: "MurMurHash32")], path: "LegacyFixture"), .executableTarget(name: "LegacyDatabaseProbe", dependencies: ["LegacyDatabaseFixture"], path: "LegacySources")])
''')
    subprocess.run(['swift', 'build', '--package-path', str(probe)] + common, env=env, check=True)
    executable = probe / '.build' / args.configuration / 'DatabaseSecurityProbe'
    legacy_executable = probe / '.build' / args.configuration / 'LegacyDatabaseProbe'
    fixtures = Path(tempfile.mkdtemp(prefix='Fixtures-', dir=directory))

    def inspect(storage, password=None):
        command = [str(executable), 'inspect', str(storage)]
        if password is not None:
            command.append(password)
        return subprocess.check_output(command, text=True, env=probe_env, timeout=25).strip()

    for suffix, magic in [('', b'TGKEY002'), ('-device-bound', b'TGKEY003')]:
        probe_env = env.copy()
        if suffix:
            probe_env['DATABASE_DEVICE_KEY_FILE'] = str(fixtures / ('device-key' + suffix))
        else:
            probe_env.pop('DATABASE_DEVICE_KEY_FILE', None)
        for mode in ['crash-before-credential', 'crash-after-credential']:
            storage = fixtures / (mode + suffix)
            original = inspect(storage)
            old_envelope = (storage / '.tempkeyEncrypted.v2').read_bytes()
            process = subprocess.Popen([str(executable), mode, str(storage)], env=probe_env, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
            try:
                wait_for(storage / 'ready', process)
                process.kill()
                process.communicate(timeout=10)
                assert (storage / '.tempkeyEncrypted.v2').read_bytes() == old_envelope
                assert (storage / '.tempkeyEncrypted.pending').exists()
                restored = inspect(storage, '5678' if mode == 'crash-after-credential' else None)
                assert (storage / '.tempkeyEncrypted.v2').read_bytes()[:8] == magic, mode
                assert restored == original, mode
                assert not (storage / '.tempkeyEncrypted.pending').exists(), mode
                print(f'PASS separate process {mode}{suffix}: exact database key preserved', flush=True)
            finally:
                if process.poll() is None:
                    process.kill()
                    process.communicate(timeout=10)

        storage = fixtures / ('concurrent-processes' + suffix)
        original = inspect(storage)
        processes = [(password, subprocess.Popen([str(executable), 'race', str(storage), password], env=probe_env, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)) for password in ['first', 'second']]
        try:
            for password, process in processes:
                wait_for(storage / ('ready-' + password), process)
            (storage / 'go').touch()
            committed = []
            for password, process in processes:
                output, error = process.communicate(timeout=25)
                assert process.returncode == 0, error
                if output.strip() == 'committed':
                    committed.append(password)
                else:
                    assert output.strip() == 'rejected', output
            assert len(committed) == 1, committed
            assert inspect(storage, committed[0]) == original
            assert (storage / '.tempkeyEncrypted.v2').read_bytes()[:8] == magic
            print(f'PASS separate concurrent processes{suffix}: exactly one credential committed; database key preserved', flush=True)
        finally:
            for _, process in processes:
                if process.poll() is None:
                    process.kill()
                    process.communicate(timeout=10)

        for password in [None, '5678']:
            storage = fixtures / (('downgrade-protected' if password else 'downgrade-unprotected') + suffix)
            original = inspect(storage)
            if password:
                changed = subprocess.check_output([str(executable), 'change', str(storage), password], env=probe_env, text=True, timeout=25).strip()
                assert changed == original
            envelope = (storage / '.tempkeyEncrypted.v2').read_bytes()
            assert envelope[:8] == magic
            command = [str(legacy_executable), str(storage)] + ([password] if password else [])
            assert subprocess.check_output(command, env=env, text=True, timeout=25).strip() == 'locked'
            assert (storage / '.tempkeyEncrypted').is_dir()
            assert (storage / '.tempkeyEncrypted.v2').read_bytes() == envelope
            assert inspect(storage, password) == original
            print(f'PASS legacy production initializer/decrypt{suffix}: guard refuses downgrade; exact database key preserved', flush=True)

            def passcode_state():
                return subprocess.check_output([str(executable), 'passcode-state', str(storage)], env=probe_env, text=True, timeout=25).strip()

            assert passcode_state() == ('set 1 gate-closed' if password else 'not-set 0 gate-open'), passcode_state()
            lock = storage / '.tempkeyEncrypted.lock'
            if lock.exists():
                lock.unlink()
            lock.mkdir()
            state = passcode_state()
            assert state == ('set 8 gate-closed' if password else 'not-set 8 gate-closed'), state
            lock.rmdir()
            if suffix:
                key_file = fixtures / ('device-key' + suffix)
                saved_key = key_file.read_bytes()
                key_file.write_bytes(b'unreadable')
                try:
                    state = passcode_state()
                finally:
                    key_file.write_bytes(saved_key)
                assert state == ('set 2 gate-closed' if password else 'not-set 2 gate-closed'), state
            assert inspect(storage, password) == original
            assert (storage / '.tempkeyEncrypted').is_dir()
            print(f'PASS passcode state{suffix}: {"set" if password else "not set"} read from the envelope header; lock or device-key failures never report a passcode that was not set', flush=True)

    storage = fixtures / 'legacy-unsafe-control'
    storage.mkdir()
    (storage / '.tempkeyEncrypted').write_bytes(envelope)
    replaced = subprocess.check_output([str(legacy_executable), str(storage)], env=env, text=True, timeout=25).strip()
    assert replaced != 'locked' and replaced != original
    assert len((storage / '.tempkeyEncrypted').read_bytes()) == 64
    print('PASS legacy unsafe control reproduces overwritten wrapper, confirming guard test exercises real old behavior', flush=True)
