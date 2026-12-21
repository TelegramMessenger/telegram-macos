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
VECTOR_ICONS = os.path.join(ROOT, 'packages/TelegramTheme/Sources/TelegramTheme/Icons')
SHARE_TEST_FILE = os.path.join(ROOT, 'packages/TelegramTheme/Tests/TelegramThemeShareTests/ShareThemeAssets.swift')
HOOKS = os.path.join(ROOT, 'Telegram-Mac/packages-integration/hooks/TelegramThemeHooksInstall.swift')
THEME_IMAGES = os.path.join(ROOT, 'packages/TelegramTheme/Sources/TelegramTheme/TelegramThemeHooks.swift')
APPEARANCE = os.path.join(ROOT, 'packages/TelegramTheme/Sources/TelegramTheme/Appearance.swift')
ICONS_THEME = os.path.join(ROOT, 'packages/TelegramIconsTheme/Sources/TelegramIconsTheme.swift')
PROJECT = os.path.join(ROOT, 'Telegram.xcodeproj/project.pbxproj')
MENU_ANIMATIONS = ('Resources/tgs/menu', 'Resources/tgs/menu/folders', 'Resources/tgs')
SHARE_SOURCES_PHASE = 'C232EA8D1E1D07E700C4D38C'
SHARE_PACKAGES = [
    'CalendarUtils', 'ColorPalette', 'Colors', 'DateUtils', 'FastBlur', 'FoundationUtils',
    'InAppSettings', 'InputView', 'KeyboardKey', 'LoomAppKit', 'Svg', 'TGUIKit',
    'TelegramContext', 'TelegramIconsTheme', 'TelegramTheme', 'TelegramUtils', 'ThemeSettings',
]
SKIP_FILES = {os.path.basename(APPEARANCE), os.path.basename(THEME_IMAGES)}
VECTOR_LOOKUPS = ('TelegramVectorIcons.named(', 'TelegramVectorIcons.image(named: ', 'LoomImageNames.named(', 'shareNamedImage(')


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
        base = os.path.join(ROOT, 'packages', package, 'Sources')
        share_targets = [os.path.join(base, d) for d in sorted(os.listdir(base)) if d.endswith('Share') and os.path.isdir(os.path.join(base, d))] if os.path.isdir(base) else []
        for root in share_targets or [base]:
            for dirpath, dirnames, filenames in os.walk(root):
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


def _scan_balanced_tuples(text):
    tuples = []
    depth = 0
    start = None
    for index, ch in enumerate(text):
        if ch == '(':
            if depth == 0:
                start = index + 1
            depth += 1
        elif ch == ')':
            depth -= 1
            if depth == 0 and start is not None:
                tuples.append(text[start:index])
                start = None
    return tuples


def appearance_mapping(hooks):
    enum = re.search(r'public enum Key: Int, CaseIterable \{\n(.*?)\n    \}', read(ICONS_THEME), re.S)
    icon_keys = set(re.findall(r'\w+', ' '.join(re.findall(r'^\s*case (.*)$', enum.group(1), re.M))))
    result = {key: [] for key in icon_keys}
    eager = set()
    source = read(APPEARANCE)
    table = re.search(r'^private let themeIconRecipes: \[IconRecipe\] = \{\n(.*?)^\}\(\)', source, re.M | re.S)
    if table:
        body = table.group(1)
        outside = source[:table.start()] + source[table.end():]
        eager.update(re.findall(r'\.image\(\.(\w+)\)', outside))
        custom_split = body.find('let custom:')
        tables_part = body[:custom_split] if custom_split != -1 else body
        custom_part = body[custom_split:] if custom_split != -1 else ''
        for chunk in _scan_balanced_tuples(tables_part):
            sub_chunks = _scan_balanced_tuples(chunk)
            for tup in (sub_chunks if any(t in icon_keys for t in re.findall(r'\.(\w+)', ' '.join(sub_chunks))) else [chunk]):
                tokens = re.findall(r'(?<!\\)\.(\w+)', tup)
                keys = [t for t in tokens if t in icon_keys]
                imgs = [t for t in tokens if t in hooks]
                for key in keys:
                    result[key].extend(imgs)
        current_key = None
        for line in custom_part.splitlines():
            match = re.match(r'\s*\.(\w+)\s*:', line)
            if match and match.group(1) in icon_keys:
                current_key = match.group(1)
            if current_key is not None:
                result[current_key].extend(re.findall(r'\.image\(\.(\w+)\)', line))
    else:
        for line in source.splitlines():
            match = re.match(r'\s*(\w+): \{(.*)\},?\s*$', line)
            if match:
                result[match.group(1)] = re.findall(r'\.image\(\.(\w+)\)', match.group(2))
            else:
                eager.update(re.findall(r'\.image\(\.(\w+)\)', line))
    return result, eager


def menu_frames():
    names = set()
    for folder in MENU_ANIMATIONS:
        path = os.path.join(ROOT, folder)
        if os.path.isdir(path):
            names.update(f[:-4] for f in os.listdir(path) if f.startswith('menu_') and f.endswith('.tgs'))
    return names


def collect():
    sets = asset_sets()
    symbols = {symbol(name): name for name in sets}
    hooks = theme_image_mapping()
    vectors = {os.path.splitext(f)[0] for f in os.listdir(VECTOR_ICONS) if f.endswith('.svg')} if os.path.isdir(VECTOR_ICONS) else set()
    vectors |= menu_frames()
    for name in hooks.values():
        if name not in sets and name not in vectors:
            sys.exit('TelegramThemeImage: no app catalog asset or vector icon named %s' % name)
    appearance, eager = appearance_mapping(hooks)
    share_files = share_target_sources()
    files = share_files + package_sources()
    names = set()
    by_name = set()
    theme_cases = set(eager)
    accessors = set()
    for path in files:
        if os.path.abspath(path) == os.path.abspath(HOOKS) or os.path.abspath(path) == os.path.abspath(SHARE_THEME_FILE):
            continue
        text = read(path)
        for m in re.finditer(r'"([A-Za-z0-9_\-]+)"', text):
            literal = m.group(1)
            if literal in sets:
                names.add(literal)
                by_name.add(literal)
            elif literal in vectors and not text[max(0, m.start() - 40):m.start()].endswith(VECTOR_LOOKUPS):
                by_name.add(literal)
        for sym in re.findall(r'NSImage\(resource:\s*\.(\w+)\)', text) + re.findall(r'ImageResource\.(\w+)', text):
            if sym not in symbols:
                sys.exit('%s: no asset for the symbol .%s' % (os.path.relpath(path, ROOT), sym))
            names.add(symbols[sym])
            by_name.add(symbols[sym])
        theme_cases.update(re.findall(r'\.image\(\.(\w+)\)', text))
        for icon in re.findall(r'theme\.icons\[\.(\w+)\]', text):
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
    loaded_by_name = sorted(name for name in by_name if name not in sets)
    if loaded_by_name:
        sys.exit('the share extension loads these images by name from its catalog, but they are vector icons only; keep their PNGs: ' + ' '.join(loaded_by_name))
    missing = sorted(name for name in names if name not in sets and name not in vectors)
    if missing:
        sys.exit('the share extension needs these images, which are neither in the catalog nor vector icons: ' + ' '.join(missing))
    return sets, hooks, sorted(names), theme_cases, unknown, sorted(accessors), sorted(eager)


def write_catalog(target, sets, names):
    if os.path.exists(target):
        shutil.rmtree(target)
    os.makedirs(target)
    shutil.copy(os.path.join(MAIN_CATALOG, 'Contents.json'), os.path.join(target, 'Contents.json'))
    for name in names:
        if name not in sets:
            continue
        shutil.copytree(os.path.join(MAIN_CATALOG, sets[name]), os.path.join(target, sets[name]))


def theme_source(hooks, theme_cases, sets):
    included = set(theme_cases)
    lines = ['import Cocoa', 'import LoomCore', 'import LoomUI', 'import TelegramIconsTheme', '', 'func shareThemeHookImage(_ image: TelegramThemeImage) -> NSImage {', '    switch image {']
    for case in sorted(hooks):
        if case in included and hooks[case] not in sets:
            lines.append('    case .%s: return shareThemeVectorImage("%s")' % (case, hooks[case]))
        elif case in included:
            lines.append('    case .%s: return NSImage(resource: .%s)' % (case, symbol(hooks[case])))
        else:
            lines.append('    case .%s: return shareThemeVectorImage("%s")' % (case, hooks[case]))
    lines += ['    }', '}', '',
              'private let containingAppBundle: Bundle? = {',
              '    let appex = Bundle.main.bundleURL',
              '    guard appex.pathExtension == "appex" else {',
              '        return nil',
              '    }',
              '    return Bundle(url: appex.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent())',
              '}()',
              '',
              'private let shareVectorIcons: LoomVectorTable? = {',
              '    guard let resources = containingAppBundle?.resourceURL, let bundle = Bundle(url: resources.appendingPathComponent("TelegramTheme_TelegramTheme.bundle")), let url = bundle.url(forResource: "icons", withExtension: "lvt", subdirectory: "Icons"), let data = try? Data(contentsOf: url) else {',
              '        return nil',
              '    }',
              '    return try? LoomVectorTable(bytes: [UInt8](data))',
              '}()',
              '',
              'private let shareVectorImagesLock = NSLock()',
              'private var shareVectorImages: [String: NSImage] = [:]',
              '',
              'private func shareVectorTableImage(_ name: String) -> NSImage? {',
              '    shareVectorImagesLock.lock()',
              '    defer { shareVectorImagesLock.unlock() }',
              '    if let image = shareVectorImages[name] {',
              '        return image',
              '    }',
              '    guard let table = shareVectorIcons, let vector = table.vector(named: name), let image = LoomIconRaster.shared.nsImage(vector, scaling: table.scaling(named: name) ?? .vector) else {',
              '        return nil',
              '    }',
              '    shareVectorImages[name] = image',
              '    return image',
              '}',
              '',
              'private func shareThemeVectorImage(_ name: String) -> NSImage {',
              '    shareVectorTableImage(name) ?? shareThemeFallbackImage(name)',
              '}',
              '',
              'func shareNamedImage(_ name: String) -> NSImage? {',
              '    shareVectorTableImage(name) ?? NSImage(named: name)',
              '}',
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


def test_source(hooks, theme_cases, accessors, eager, sets):
    lines = ['import Foundation', 'import TelegramThemeShare', 'import TelegramIconsTheme', '',
             'let shareThemeAssets: [TelegramThemeImage: String] = [']
    for case in theme_cases:
        lines.append('    .%s: "%s",' % (case, hooks[case]))
    lines += [']', '', 'let shareThemeVectors: Set<String> = [']
    for case in theme_cases:
        if hooks[case] not in sets:
            lines.append('    "%s",' % hooks[case])
    lines += [']', '', 'let shareEagerThemeImages: [TelegramThemeImage] = [']
    for case in eager:
        lines.append('    .%s,' % case)
    lines += [']', '', 'let shareIconKeys: [TelegramIconsTheme.Key] = [']
    for accessor in accessors:
        lines.append('    .%s,' % accessor)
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
    names = [name for name in names if name in sets]
    expected = {'Contents.json', *(sets[name] for name in names)}
    if set(os.listdir(SHARE_CATALOG)) != expected:
        return False
    if not filecmp.cmp(os.path.join(MAIN_CATALOG, 'Contents.json'), os.path.join(SHARE_CATALOG, 'Contents.json'), shallow=False):
        return False
    return all(same_tree(os.path.join(MAIN_CATALOG, sets[name]), os.path.join(SHARE_CATALOG, sets[name])) for name in names)


def generated(hooks, theme_cases, accessors, eager, sets):
    return theme_source(hooks, theme_cases, sets), test_source(hooks, theme_cases, accessors, eager, sets)


def sync(args):
    sets, hooks, names, theme_cases, unknown, accessors, eager = collect()
    write_catalog(SHARE_CATALOG, sets, names)
    theme, test = generated(hooks, theme_cases, accessors, eager, sets)
    with open(SHARE_THEME_FILE, 'w') as handle:
        handle.write(theme)
    os.makedirs(os.path.dirname(SHARE_TEST_FILE), exist_ok=True)
    with open(SHARE_TEST_FILE, 'w') as handle:
        handle.write(test)
    print('share catalog: %d of %d assets, %d vector theme images, %d theme images%s' % (len([n for n in names if n in sets]), len(sets), len([n for n in names if n not in sets]), len(theme_cases), (', not in the hooks: ' + ' '.join(unknown)) if unknown else ''))


def check(args):
    sets, hooks, names, theme_cases, unknown, accessors, eager = collect()
    absent = sorted(case for case in eager if case not in theme_cases)
    if absent:
        print('error: theme construction needs images outside the share subset: ' + ' '.join(absent))
        sys.exit(1)
    ok = catalog_matches(sets, names)
    theme, test = generated(hooks, theme_cases, accessors, eager, sets)
    if ok and os.path.exists(SHARE_THEME_FILE) and os.path.exists(SHARE_TEST_FILE):
        ok = read(SHARE_THEME_FILE) == theme and read(SHARE_TEST_FILE) == test
    else:
        ok = False
    if not ok:
        print('error: the share extension asset catalog is out of date; run tools/share-assets/share_assets.py sync')
        sys.exit(1)
    print('share catalog: %d assets and %d vector theme images in sync' % (len([n for n in names if n in sets]), len([n for n in names if n not in sets])))


parser = argparse.ArgumentParser()
sub = parser.add_subparsers(dest='command', required=True)
sub.add_parser('sync').set_defaults(func=sync)
sub.add_parser('check').set_defaults(func=check)
arguments = parser.parse_args()
arguments.func(arguments)
