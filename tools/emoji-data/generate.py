#!/usr/bin/env python3
import argparse
import json
import os
import re
import sys

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), '..', '..'))
ORDERING = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'ordering.json')
SWIFT = os.path.join(ROOT, 'packages/EmojiData/Sources/EmojiData/EmojiOrderingTable.swift')
CATEGORIES = ['people', 'animals', 'food', 'activity', 'travel', 'objects', 'symbols', 'flags']
GROUPS = {
    'Smileys & Emotion': 'people',
    'People & Body': 'people',
    'Animals & Nature': 'animals',
    'Food & Drink': 'food',
    'Activities': 'activity',
    'Travel & Places': 'travel',
    'Objects': 'objects',
    'Symbols': 'symbols',
    'Flags': 'flags',
}
TONES = {chr(c) for c in range(0x1F3FB, 0x1F400)}


def key(value):
    return value.replace('️', '')


def parse_test(path):
    entries = []
    group = None
    with open(path, encoding='utf-8') as handle:
        for line in handle:
            if line.startswith('# group:'):
                group = line.split(':', 1)[1].strip()
                continue
            if not line.strip() or line.startswith('#'):
                continue
            match = re.match(r'^([0-9A-F ]+?)\s*;\s*([\w-]+)\s*#\s*\S+\s+E(\d+\.\d+)', line)
            if match:
                sequence = ''.join(chr(int(c, 16)) for c in match.group(1).split())
                entries.append((sequence, match.group(2), GROUPS.get(group), match.group(3)))
    return [entry for entry in entries if entry[1] == 'fully-qualified' and entry[2] and not any(c in TONES for c in entry[0])]


def read_list(path):
    data = open(path, 'rb').read()
    text = data.decode('utf-16') if data[:2] in (b'\xff\xfe', b'\xfe\xff') else data.decode('utf-8')
    segments = text.replace('\r\n', '\n').split('\n\n')
    seen = set()
    result = []
    for segment in segments[:len(CATEGORIES)]:
        values = []
        for item in re.split(r'\s+', segment):
            if item and key(item) not in seen:
                seen.add(key(item))
                values.append(item)
        result.append(values)
    return result


def load():
    with open(ORDERING, encoding='utf-8') as handle:
        return json.load(handle)


def save(data):
    with open(ORDERING, 'w', encoding='utf-8') as handle:
        json.dump(data, handle, ensure_ascii=False, indent=1)
        handle.write('\n')


def swift_literal(values):
    return '"' + ' '.join(values).replace('\\', '\\\\').replace('"', '\\"') + '"'


def swift(args):
    data = load()
    lines = [
        'enum EmojiOrderingTable {',
        '    static let version: Int = %d' % data['version'],
        '    static let categories: [String] = [',
    ]
    for values in data['categories']:
        lines.append('        %s,' % swift_literal(values))
    lines.append('    ]')
    lines.append('    static let excluded: String = %s' % swift_literal(data['excluded']))
    lines.append('}')
    with open(SWIFT, 'w', encoding='utf-8') as handle:
        handle.write('\n'.join(lines) + '\n')
    print('%s: version %d, %d ordered, %d excluded' % (os.path.relpath(SWIFT, ROOT), data['version'], sum(len(v) for v in data['categories']), len(data['excluded'])))


def convert(args):
    lists = read_list(args.list)
    listed = {key(value) for values in lists for value in values}
    dropped = {key(value) for path in args.previous for values in read_list(path) for value in values} - listed
    excluded = [sequence for sequence, _, _, _ in parse_test(args.test) if key(sequence) in dropped]
    save({'version': args.version, 'categories': lists, 'excluded': excluded})
    swift(args)


def add(args):
    data = load()
    known = {key(value) for values in data['categories'] for value in values} | {key(value) for value in data['excluded']}
    previous = {}
    added = 0
    for sequence, _, category, version in parse_test(args.test):
        index = CATEGORIES.index(category)
        if key(sequence) in known:
            previous[category] = key(sequence)
            continue
        values = data['categories'][index]
        position = len(values)
        if category in previous:
            for offset, value in enumerate(values):
                if key(value) == previous[category]:
                    position = offset + 1
                    break
        values.insert(position, sequence)
        known.add(key(sequence))
        previous[category] = key(sequence)
        added += 1
        print('added %s E%s to %s' % (sequence, version, category))
    if added:
        data['version'] += 1
        save(data)
        swift(args)
    else:
        print('nothing new')


def payload(args):
    data = load()
    body = json.dumps({'version': data['version'], 'categories': [' '.join(v) for v in data['categories']], 'excluded': ' '.join(data['excluded'])}, ensure_ascii=False, separators=(',', ':')).encode('utf-8')
    path = args.output or os.path.join(os.getcwd(), 'emoji-ordering-%d.json' % data['version'])
    with open(path, 'wb') as handle:
        handle.write(body)
    print(path)


parser = argparse.ArgumentParser()
sub = parser.add_subparsers(dest='command', required=True)
p = sub.add_parser('convert')
p.add_argument('--list', required=True)
p.add_argument('--test', required=True)
p.add_argument('--previous', nargs='*', default=[])
p.add_argument('--version', type=int, default=1)
p.set_defaults(func=convert)
p = sub.add_parser('add')
p.add_argument('--test', required=True)
p.set_defaults(func=add)
p = sub.add_parser('swift')
p.set_defaults(func=swift)
p = sub.add_parser('payload')
p.add_argument('--output')
p.set_defaults(func=payload)
arguments = parser.parse_args()
arguments.func(arguments)
