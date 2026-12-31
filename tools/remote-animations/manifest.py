#!/usr/bin/env python3
import argparse
import hashlib
import json
import os
import re
import sys

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), '..', '..'))
MANIFEST = os.path.join(ROOT, 'packages/LocalAnimations/Sources/LocalAnimations/Resources/remote_animations.json')
ASSETS = os.path.join(ROOT, 'Telegram-Mac/Assets.xcassets')
SEARCH = ['Resources', 'Telegram-Mac/Assets.xcassets', 'TelegramShare', 'packages']

REMOTE_STICKERS = '''
affiliate_link birthday_cake brilliant_loading brilliant_static business_away_message business_chatbot
business_greeting_message business_hours business_links business_location business_quick_reply change_sim
countdown5s destructor device_android device_chrome device_firefox device_ipad device_iphone device_linux
device_mac device_safari device_ubuntu device_windows diamond direct_messages discussion fly_dollar
fragment_username freeze_duck gift gigagroup global_autoremove graph_loading hand_animation improving_video
invitations keyboard_typing monkey_see monkey_unsee police premium_addone premium_double premium_gift_12
premium_gift_3 premium_gift_6 premium_reaction_6 premium_reaction_effect_1 premium_reaction_effect_2
premium_reaction_effect_3 premium_reaction_effect_4 premium_reaction_effect_5 premium_unlock request_join_link
share_folder show_status_profile show_status_read smart_guy stories_archive swap_money think_spectacular
thumbsup ton_gift_blue ton_gift_green ton_gift_red topics wallet_word_check wallet_word_list write_words zoom
'''.split()

REMOTE_FILES = {
}

NEVER_REMOTE_PACKAGES = ('packages/AuthUI', 'TelegramShare', 'packages/FeatureScreensUI/Sources/FeatureScreensUI/PasscodeUI', 'packages/FeatureScreensUI/Sources/FeatureScreensUI/CrashRecoveryUI')


def bundled_files():
    result = {}
    for folder in SEARCH:
        for dirpath, dirnames, filenames in os.walk(os.path.join(ROOT, folder)):
            dirnames[:] = [d for d in dirnames if d not in ('.build', 'Devkit')]
            for filename in filenames:
                if not filename.endswith('.tgs'):
                    continue
                name = filename[:-4]
                path = os.path.join(dirpath, filename)
                if name in result:
                    sys.exit('duplicate animation name %s: %s and %s' % (name, result[name], path))
                result[name] = path
    return dict(sorted(result.items()))


def is_remote(name, path):
    rel = os.path.relpath(path, ROOT).replace('\\', '/')
    if not rel.startswith('Resources/tgs/'):
        return False
    if name.startswith('menu_'):
        return False
    if name == 'banned':
        return os.path.isdir(os.path.join(ASSETS, name + '.imageset'))
    return name in REMOTE_STICKERS


SWIFT_STRING_OR_COMMENT = re.compile(
    r'(?P<string>(?P<raw>#+)".*?"(?P=raw)|"""(?:\\.|[^\\])*?"""|"(?:\\.|[^"\\\n])*")|(?<!:)//[^\n]*|/\*', re.S)
SWIFT_COMMENT_EDGE = re.compile(r'/\*|\*/')


def _strip_swift_comments(text):
    out = []
    start = 0
    while token := SWIFT_STRING_OR_COMMENT.search(text, start):
        out.append(text[start:token.start()])
        start = token.end()
        if token.group('string'):
            out.append(token.group())
        elif token.group() == '/*':
            depth = 1
            while depth and (edge := SWIFT_COMMENT_EDGE.search(text, start)):
                depth += 1 if edge.group() == '/*' else -1
                start = edge.end()
            if depth:
                start = len(text)
    out.append(text[start:])
    return ''.join(out)


def _prelogin_error(name, remote):
    if remote and name in REMOTE_STICKERS and used_before_login(name):
        return '%s is shown before login and cannot load remotely' % name
    return None


def used_before_login(name):
    swift_pattern = re.compile(r'\.' + re.escape(name) + r'\s*[,.)]')
    loom_pattern = re.compile(r'"(?:lottie:(?:app\.)?|frames:app\.)' + re.escape(name) + r'(?:[:\[][^"\r\n]*)?"')
    for package in NEVER_REMOTE_PACKAGES:
        for dirpath, dirnames, filenames in os.walk(os.path.join(ROOT, package)):
            dirnames[:] = [d for d in dirnames if d not in ('.build', 'Tests')]
            for filename in filenames:
                is_swift = filename.endswith('.swift')
                is_loom = filename.endswith('.loom') and not filename.endswith(('.test.loom', '.mock.loom'))
                if not (is_swift or is_loom):
                    continue
                with open(os.path.join(dirpath, filename), encoding='utf-8', errors='ignore') as handle:
                    text = handle.read()
                if is_swift:
                    stripped = _strip_swift_comments(text)
                    if swift_pattern.search(stripped) or '"%s"' % name in stripped:
                        return True
                if is_loom and loom_pattern.search(text):
                    return True
    return False


def schema_problems(manifest):
    failures = []
    if not isinstance(manifest, dict):
        return ['the manifest is not an object']
    for key, kind in (('version', int), ('channelId', int), ('username', str), ('entries', list)):
        if key not in manifest or not isinstance(manifest[key], kind) or isinstance(manifest[key], bool):
            failures.append('the manifest needs %s as %s' % (key, kind.__name__))
    if failures:
        return failures
    if not (0 <= manifest['channelId'] < 2 ** 63):
        failures.append('channelId is out of range')
    if manifest['username'] and not re.fullmatch(r'[A-Za-z][A-Za-z0-9_]{3,31}', manifest['username']):
        failures.append('username is not a valid public username')
    names = set()
    for index, entry in enumerate(manifest['entries']):
        if not isinstance(entry, dict):
            failures.append('entry %d is not an object' % index)
            continue
        label = entry.get('name', 'entry %d' % index)
        for key, kind in (('name', str), ('sha256', str), ('size', int), ('remote', bool), ('messageId', int)):
            if key not in entry or not isinstance(entry[key], kind) or (kind is int and isinstance(entry[key], bool)):
                failures.append('%s needs %s as %s' % (label, key, kind.__name__))
        if failures and failures[-1].startswith(str(label)):
            continue
        if not re.fullmatch(r'[A-Za-z0-9_]+', entry['name']):
            failures.append('%s is not a valid animation name' % label)
        ext = entry.get('ext', 'tgs')
        if not isinstance(ext, str) or not re.fullmatch(r'[a-z0-9]{1,8}', ext):
            failures.append('%s has an invalid ext' % label)
            continue
        if (entry['name'], ext) in names:
            failures.append('%s.%s appears twice' % (label, ext))
        names.add((entry['name'], ext))
        if not re.fullmatch(r'[0-9a-f]{64}', entry['sha256']):
            failures.append('%s has an invalid sha256' % label)
        if not (0 < entry['size'] <= 2 * 1024 * 1024):
            failures.append('%s has an invalid size' % label)
        if not (0 <= entry['messageId'] < 2 ** 31):
            failures.append('%s has an invalid messageId' % label)
    return failures


def remote_files():
    result = {}
    for file_name, rel in sorted(REMOTE_FILES.items()):
        path = os.path.join(ROOT, rel)
        if not os.path.isfile(path):
            sys.exit('remote file %s is missing at %s' % (file_name, rel))
        result[file_name] = path
    return result


def split(file_name):
    name, ext = os.path.splitext(file_name)
    return name, ext[1:]


def load(path):
    if not os.path.exists(path):
        return {'version': 1, 'channelId': 0, 'username': 'macostgs', 'entries': []}
    with open(path) as handle:
        return json.load(handle)


def fail(message):
    sys.stderr.write('manifest.py: %s\n' % message)
    sys.exit(2)


def load_or_fail(path, strict):
    name = os.path.relpath(path, ROOT).replace(os.sep, '/')
    try:
        manifest = load(path)
    except UnicodeDecodeError:
        fail('%s is not UTF-8' % name)
    except ValueError:
        fail('%s is not valid JSON' % name)
    except OSError as error:
        fail('%s: %s' % (name, error.strerror))
    if strict:
        schema = schema_problems(manifest)
        if schema:
            fail('%s: %s' % (name, schema[0]))
    return manifest


def generate(args):
    previous = load_or_fail(MANIFEST, True)
    known = {(entry['name'], entry['sha256']): entry.get('messageId', 0) for entry in previous['entries']}
    entries = []
    for name, path in bundled_files().items():
        with open(path, 'rb') as handle:
            data = handle.read()
        sha = hashlib.sha256(data).hexdigest()
        remote = is_remote(name, path)
        error = _prelogin_error(name, remote)
        if error:
            sys.exit(error)
        entries.append({
            'name': name,
            'sha256': sha,
            'size': len(data),
            'remote': remote,
            'messageId': known.get((name, sha), 0),
        })
    known_files = {(entry['name'], entry.get('ext', 'tgs'), entry['sha256']): entry.get('messageId', 0) for entry in previous['entries']}
    for file_name, path in remote_files().items():
        with open(path, 'rb') as handle:
            data = handle.read()
        sha = hashlib.sha256(data).hexdigest()
        name, ext = split(file_name)
        entries.append({
            'name': name,
            'ext': ext,
            'sha256': sha,
            'size': len(data),
            'remote': True,
            'messageId': known_files.get((name, ext, sha), 0),
        })
    manifest = {
        'version': 1,
        'channelId': previous.get('channelId', 0),
        'username': previous.get('username', 'macostgs'),
        'entries': entries,
    }
    failures = schema_problems(manifest)
    if failures:
        sys.exit('\n'.join(failures))
    os.makedirs(os.path.dirname(MANIFEST), exist_ok=True)
    with open(MANIFEST, 'w') as handle:
        json.dump(manifest, handle, indent=1, sort_keys=True)
        handle.write('\n')
    remote = [entry for entry in entries if entry['remote']]
    print('%d files, %d remote (%d bytes), %d with a message id' % (len(entries), len(remote), sum(entry['size'] for entry in remote), sum(1 for entry in entries if entry['messageId'])))


def problems(manifest):
    schema = schema_problems(manifest)
    if schema:
        return schema
    files = bundled_files()
    others = remote_files()
    failures = []
    for entry in manifest['entries']:
        ext = entry.get('ext', 'tgs')
        if ext == 'tgs':
            path = files.get(entry['name'])
        else:
            path = others.get(entry['name'] + '.' + ext)
        if path is None:
            failures.append('%s.%s is in the manifest but not in the repo' % (entry['name'], ext))
            continue
        with open(path, 'rb') as handle:
            data = handle.read()
        if len(data) != entry['size']:
            failures.append('%s.%s: manifest size %d, file size %d; rerun manifest.py generate' %
                            (entry['name'], ext, entry['size'], len(data)))
        if hashlib.sha256(data).hexdigest() != entry['sha256']:
            failures.append('%s changed; rerun manifest.py and upload it again' % entry['name'])
        if ext == 'tgs':
            error = _prelogin_error(entry['name'], entry['remote'])
            if error:
                failures.append(error)
    listed = {(entry['name'], entry.get('ext', 'tgs')) for entry in manifest['entries']}
    for name in files:
        if (name, 'tgs') not in listed:
            failures.append('%s is not in the manifest; rerun manifest.py' % name)
    for file_name in others:
        if split(file_name) not in listed:
            failures.append('%s is not in the manifest; rerun manifest.py' % file_name)
    return failures


def check(args):
    failures = problems(load_or_fail(MANIFEST, False))
    for failure in failures:
        print(failure)
    sys.exit(1 if failures else 0)


def strip(args):
    try:
        manifest = load(args.manifest or MANIFEST)
    except ValueError as error:
        print('error: remote animations: the manifest is not valid JSON: %s' % error)
        sys.exit(1)
    schema = schema_problems(manifest)
    if schema:
        for failure in schema:
            print('error: remote animations: ' + failure)
        sys.exit(1)
    if not manifest.get('channelId') or not manifest.get('username'):
        print('remote animations: manifest not filled, keeping every animation bundled')
        return
    if not args.manifest:
        failures = problems(manifest)
        if failures:
            for failure in failures:
                print('error: remote animations: ' + failure)
            sys.exit(1)
    removed = 0
    saved = 0
    for entry in manifest['entries']:
        if not entry.get('remote') or not entry.get('messageId'):
            continue
        path = os.path.join(args.resources, entry['name'] + '.' + entry.get('ext', 'tgs'))
        if os.path.exists(path):
            saved += os.path.getsize(path)
            os.remove(path)
            removed += 1
    print('remote animations: removed %d files, %d bytes' % (removed, saved))


parser = argparse.ArgumentParser()
sub = parser.add_subparsers(dest='command', required=True)
sub.add_parser('generate').set_defaults(func=generate)
sub.add_parser('check').set_defaults(func=check)
strip_parser = sub.add_parser('strip')
strip_parser.add_argument('resources')
strip_parser.add_argument('--manifest')
strip_parser.set_defaults(func=strip)
if __name__ == '__main__':
    arguments = parser.parse_args()
    arguments.func(arguments)
