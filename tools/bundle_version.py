import argparse
import fcntl
import os
from pathlib import Path
import plistlib
import re
import subprocess
from tempfile import TemporaryDirectory


VERSION_FORMATS = {
    'MARKETING_VERSION': r'[0-9]+(?:\.[0-9]+){0,2}',
    'CURRENT_PROJECT_VERSION': r'[0-9]+',
}


def setting(text, key):
    assignments = list(re.finditer(
        rf'^[ \t]*{key}[ \t]*=[ \t]*(.*?)[ \t]*(?://.*)?$', text, re.MULTILINE
    ))
    if len(assignments) != 1 or not re.fullmatch(VERSION_FORMATS[key], assignments[0][1]):
        raise ValueError(f'Expected one numeric {key} setting')
    return assignments[0]


def bump_build_number(path):
    directory = os.open(path.parent, os.O_RDONLY)
    try:
        fcntl.flock(directory, fcntl.LOCK_EX)
        text = path.read_text()
        build = setting(text, 'CURRENT_PROJECT_VERSION')
        start, end = build.span(1)
        updated = text[:start] + str(int(build[1]) + 1) + text[end:]
        with TemporaryDirectory(dir=path.parent) as temp:
            updated_path = Path(temp, path.name)
            updated_path.write_text(updated)
            updated_path.chmod(path.stat().st_mode)
            updated_path.replace(path)
    finally:
        os.close(directory)


def bump_plist(plist):
    with plist.open('rb') as stream:
        build = plistlib.load(stream)['CFBundleVersion']
    if build == '$(CURRENT_PROJECT_VERSION)':
        bump_build_number(plist.parent.parent / 'Telegram-Mac/common.xcconfig')
    elif isinstance(build, str) and re.fullmatch(VERSION_FORMATS['CURRENT_PROJECT_VERSION'], build):
        subprocess.run(['/usr/libexec/PlistBuddy', '-c', f'Set :CFBundleVersion {int(build) + 1}', plist], check=True)
    else:
        raise ValueError(f'Unsupported CFBundleVersion in {plist}')


def verify_bundles(config, plists):
    settings = config.read_text()
    expected = {
        'CFBundleShortVersionString': setting(settings, 'MARKETING_VERSION')[1],
        'CFBundleVersion': setting(settings, 'CURRENT_PROJECT_VERSION')[1],
    }
    for plist in plists:
        with plist.open('rb') as stream:
            info = plistlib.load(stream)
        for key, value in expected.items():
            if info.get(key) != value:
                raise ValueError(f'{plist}: expected {key} {value!r}, found {info.get(key)!r}')


def main():
    parser = argparse.ArgumentParser()
    commands = parser.add_subparsers(dest='command', required=True)
    read = commands.add_parser('get')
    read.add_argument('config', type=Path)
    read.add_argument('key', choices=VERSION_FORMATS)
    bump = commands.add_parser('bump')
    bump.add_argument('config', type=Path)
    verify = commands.add_parser('verify')
    verify.add_argument('config', type=Path)
    verify.add_argument('plists', type=Path, nargs='+')
    args = parser.parse_args()
    try:
        if args.command == 'get':
            print(setting(args.config.read_text(), args.key)[1])
        elif args.command == 'verify':
            verify_bundles(args.config, args.plists)
        elif args.config.suffix == '.plist':
            bump_plist(args.config.resolve())
        else:
            bump_build_number(args.config)
    except (OSError, ValueError, KeyError, plistlib.InvalidFileException, subprocess.CalledProcessError) as error:
        parser.exit(1, f'{args.config}: {error}\n')


if __name__ == '__main__':
    main()
