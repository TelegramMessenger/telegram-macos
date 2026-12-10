#!/usr/bin/env python3
import argparse
import filecmp
import json
import os
import re
import shutil
import sys

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), '..', '..'))
MAIN_CATALOG = os.path.join(ROOT, 'Telegram-Mac/Assets.xcassets')
SHARE_CATALOG = os.path.join(ROOT, 'TelegramShare/Assets.xcassets')
SHARE_THEME_FILE = os.path.join(ROOT, 'TelegramShare/ShareThemeImages.swift')
SHARE_TEST_FILE = os.path.join(ROOT, 'packages/TelegramTheme/Tests/TelegramThemeShareTests/ShareThemeAssets.swift')
HOOKS = os.path.join(ROOT, 'Telegram-Mac/packages-integration/hooks/TelegramThemeHooksInstall.swift')
THEME_IMAGES = os.path.join(ROOT, 'packages/TelegramTheme/Sources/TelegramTheme/TelegramThemeHooks.swift')
APPEARANCE = os.path.join(ROOT, 'packages/TelegramTheme/Sources/TelegramTheme/Appearance.swift')
PROJECT = os.path.join(ROOT, 'Telegram.xcodeproj/project.pbxproj')
SHARE_SOURCES_PHASE = 'C232EA8D1E1D07E700C4D38C'
SHARE_PACKAGES = [
    'AvatarUI', 'CalendarUtils', 'ColorPalette', 'Colors', 'DateUtils', 'FastBlur', 'FoundationUtils',
    'InAppSettings', 'InputView', 'KeyboardKey', 'LoomAppKit', 'LoomNative', 'Svg', 'TGUIKit',
    'TelegramContext', 'TelegramIconsTheme', 'TelegramTheme', 'TelegramUtils', 'ThemeSettings',
]
SKIP_FILES = {os.path.basename(APPEARANCE), os.path.basename(THEME_IMAGES)}


def asset_sets():
    result = {}
    for entry in sorted(os.listdir(MAIN_CATALOG)):
        name, ext = os.path.splitext(entry)
        if ext in ('.imageset', '.dataset', '.colorset'):
            result[name] = entry
    return result


def symbol(name):
    parts = [part for part in re.split(r'[^A-Za-z0-9]+', name) if part]
    if not parts:
        return name
    first = parts[0]
    head = first[0].lower() + first[1:]
    result = head + ''.join(part[0].upper() + part[1:] for part in parts[1:])
    for suffix in ('Color', 'Image'):
        if result.endswith(suffix) and len(result) > len(suffix):
            return result[:-len(suffix)]
    return result


def share_target_sources():
    with open(PROJECT) as handle:
        project = handle.read()
    phase = re.search(r'%s /\* Sources \*/ = \{.*?files = \((.*?)\);' % SHARE_SOURCES_PHASE, project, re.S)
    names = set(re.findall(r'/\* (\S+\.swift) in Sources \*/', phase.group(1)))
    result = []
    for folder in ('TelegramShare', 'Telegram-Mac'):
        for dirpath, dirnames, filenames in os.walk(os.path.join(ROOT, folder)):
            for filename in filenames:
                if filename in names:
                    result.append(os.path.join(dirpath, filename))
    return sorted(result)


def package_sources():
    result = []
    for package in SHARE_PACKAGES:
        for dirpath, dirnames, filenames in os.walk(os.path.join(ROOT, 'packages', package, 'Sources')):
            for filename in filenames:
                if filename.endswith('.swift') and filename not in SKIP_FILES:
                    result.append(os.path.join(dirpath, filename))
    return sorted(result)


def read(path):
    with open(path, encoding='utf-8', errors='ignore') as handle:
        return handle.read()


def theme_image_mapping():
    enum = re.search(r'^public enum TelegramThemeImage: [^\n]+ \{\n(.*?)^\}', read(THEME_IMAGES), re.M | re.S)
    return dict(re.findall(r'^    case (\w+) = "([^"]+)"$', enum.group(1), re.M))


def appearance_mapping():
    result = {}
    eager = set()
    for line in read(APPEARANCE).splitlines():
        match = re.match(r'\s*(\w+): \{(.*)\},?\s*$', line)
        if match:
            result[match.group(1)] = re.findall(r'\.image\(\.(\w+)\)', match.group(2))
        else:
            eager.update(re.findall(r'\.image\(\.(\w+)\)', line))
    return result, eager


def collect():
    sets = asset_sets()
    symbols = {symbol(name): name for name in sets}
    hooks = theme_image_mapping()
    for name in hooks.values():
        if name not in sets:
            sys.exit('TelegramThemeImage: no app catalog asset named %s' % name)
    appearance, eager = appearance_mapping()
    share_files = share_target_sources()
    files = share_files + package_sources()
    names = set()
    theme_cases = set(eager)
    accessors = set()
    for path in files:
        if os.path.abspath(path) == os.path.abspath(HOOKS) or os.path.abspath(path) == os.path.abspath(SHARE_THEME_FILE):
            continue
        text = read(path)
        for literal in re.findall(r'"([A-Za-z0-9_\-]+)"', text):
            if literal in sets:
                names.add(literal)
        for sym in re.findall(r'NSImage\(resource:\s*\.(\w+)\)', text) + re.findall(r'ImageResource\.(\w+)', text):
            if sym not in symbols:
                sys.exit('%s: no asset for the symbol .%s' % (os.path.relpath(path, ROOT), sym))
            names.add(symbols[sym])
        theme_cases.update(re.findall(r'\.image\(\.(\w+)\)', text))
        for icon in re.findall(r'theme\.icons\.(\w+)', text):
            if icon in appearance:
                accessors.add(icon)
            theme_cases.update(appearance.get(icon, []))
    missing_eager = sorted(case for case in eager if case not in hooks)
    if missing_eager:
        sys.exit('Appearance.swift builds images the hooks do not map: ' + ' '.join(missing_eager))
    unknown = sorted(case for case in theme_cases if case not in hooks)
    theme_cases = sorted(case for case in theme_cases if case in hooks)
    for case in theme_cases:
        names.add(hooks[case])
    return sets, hooks, sorted(names), theme_cases, unknown, sorted(accessors), sorted(eager)


def write_catalog(target, sets, names):
    if os.path.exists(target):
        shutil.rmtree(target)
    os.makedirs(target)
    shutil.copy(os.path.join(MAIN_CATALOG, 'Contents.json'), os.path.join(target, 'Contents.json'))
    for name in names:
        shutil.copytree(os.path.join(MAIN_CATALOG, sets[name]), os.path.join(target, sets[name]))


def theme_source(hooks, theme_cases):
    included = set(theme_cases)
    lines = ['import Cocoa', 'import TelegramIconsTheme', '', 'func shareThemeHookImage(_ image: TelegramThemeImage) -> NSImage {', '    switch image {']
    for case in sorted(hooks):
        if case in included:
            lines.append('    case .%s: return NSImage(resource: .%s)' % (case, symbol(hooks[case])))
        else:
            lines.append('    case .%s: return shareThemeFallbackImage("%s")' % (case, hooks[case]))
    lines += ['    }', '}', '',
              'private let containingAppBundle: Bundle? = {',
              '    let appex = Bundle.main.bundleURL',
              '    guard appex.pathExtension == "appex" else {',
              '        return nil',
              '    }',
              '    return Bundle(url: appex.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent())',
              '}()',
              '',
              'private func shareThemeFallbackImage(_ name: String) -> NSImage {',
              '    if let image = containingAppBundle?.image(forResource: name), image.cgImage(forProposedRect: nil, context: nil, hints: nil) != nil {',
              '        return image',
              '    }',
              '    let image = NSImage(size: NSMakeSize(1, 1))',
              '    if let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1, pixelsHigh: 1, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 4, bitsPerPixel: 32) {',
              '        image.addRepresentation(bitmap)',
              '    }',
              '    return image',
              '}',
              '']
    return '\n'.join(lines)


def test_source(hooks, theme_cases, accessors, eager):
    lines = ['import Foundation', 'import TelegramThemeShare', 'import TelegramIconsTheme', '',
             'let shareThemeAssets: [TelegramThemeImage: String] = [']
    for case in theme_cases:
        lines.append('    .%s: "%s",' % (case, hooks[case]))
    lines += [']', '', 'let shareEagerThemeImages: [TelegramThemeImage] = [']
    for case in eager:
        lines.append('    .%s,' % case)
    lines += [']', '', 'let shareIconAccessors: [String: PartialKeyPath<TelegramIconsTheme>] = [']
    for accessor in accessors:
        lines.append('    "%s": \\TelegramIconsTheme.%s,' % (accessor, accessor))
    lines += [']', '']
    return '\n'.join(lines)


def same_tree(a, b):
    comparison = filecmp.dircmp(a, b)
    if comparison.left_only or comparison.right_only or comparison.diff_files or comparison.funny_files:
        return False
    _, mismatch, errors = filecmp.cmpfiles(a, b, comparison.common_files, shallow=False)
    if mismatch or errors:
        return False
    for sub in comparison.common_dirs:
        if not same_tree(os.path.join(a, sub), os.path.join(b, sub)):
            return False
    return True


def catalog_matches(sets, names):
    if not os.path.isdir(SHARE_CATALOG):
        return False
    expected = {'Contents.json', *(sets[name] for name in names)}
    if set(os.listdir(SHARE_CATALOG)) != expected:
        return False
    if not filecmp.cmp(os.path.join(MAIN_CATALOG, 'Contents.json'), os.path.join(SHARE_CATALOG, 'Contents.json'), shallow=False):
        return False
    return all(same_tree(os.path.join(MAIN_CATALOG, sets[name]), os.path.join(SHARE_CATALOG, sets[name])) for name in names)


def generated(hooks, theme_cases, accessors, eager):
    return theme_source(hooks, theme_cases), test_source(hooks, theme_cases, accessors, eager)


def sync(args):
    sets, hooks, names, theme_cases, unknown, accessors, eager = collect()
    write_catalog(SHARE_CATALOG, sets, names)
    theme, test = generated(hooks, theme_cases, accessors, eager)
    with open(SHARE_THEME_FILE, 'w') as handle:
        handle.write(theme)
    os.makedirs(os.path.dirname(SHARE_TEST_FILE), exist_ok=True)
    with open(SHARE_TEST_FILE, 'w') as handle:
        handle.write(test)
    print('share catalog: %d of %d assets, %d theme images%s' % (len(names), len(sets), len(theme_cases), (', not in the hooks: ' + ' '.join(unknown)) if unknown else ''))


def check(args):
    sets, hooks, names, theme_cases, unknown, accessors, eager = collect()
    absent = sorted(case for case in eager if case not in theme_cases)
    if absent:
        print('error: theme construction needs images outside the share subset: ' + ' '.join(absent))
        sys.exit(1)
    ok = catalog_matches(sets, names)
    theme, test = generated(hooks, theme_cases, accessors, eager)
    if ok and os.path.exists(SHARE_THEME_FILE) and os.path.exists(SHARE_TEST_FILE):
        ok = read(SHARE_THEME_FILE) == theme and read(SHARE_TEST_FILE) == test
    else:
        ok = False
    if not ok:
        print('error: the share extension asset catalog is out of date; run tools/share-assets/share_assets.py sync')
        sys.exit(1)
    print('share catalog: %d assets in sync' % len(names))


parser = argparse.ArgumentParser()
sub = parser.add_subparsers(dest='command', required=True)
sub.add_parser('sync').set_defaults(func=sync)
sub.add_parser('check').set_defaults(func=check)
arguments = parser.parse_args()
arguments.func(arguments)
