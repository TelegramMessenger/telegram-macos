import collections
import re

ENTRY = re.compile(r'^\s*"((?:[^"\\]|\\.)+)"\s*=\s*"((?:[^"\\]|\\.)*)"\s*;')
TAG = re.compile(r'^\s*//\s*@max_en_length=(\d+)(\s+hard)?\s*$')
ESCAPE = re.compile(r'\\(.)', re.S)
CATEGORIES = ['zero', 'one', 'two', 'few', 'many', 'other']
MAC_SUFFIX = {category: '_' + category for category in CATEGORIES}
IOS_SUFFIX = {'zero': '_0', 'one': '_1', 'two': '_2', 'few': '_3_10', 'many': '_many', 'other': '_any'}
PLACEHOLDER = re.compile(r'%%|%(\d+\$)?(\.\d+)?(@|s|lld|ld|d|i|u|f)|\{[A-Za-z0-9_]*\}')
KIND = {'@': '@', 's': '@', 'd': 'd', 'i': 'd', 'u': 'd', 'ld': 'd', 'lld': 'd', 'f': 'f'}
UNESCAPED = {'n': '\n', 't': '\t', 'r': '\r'}


def unescape(text):
    return ESCAPE.sub(lambda m: UNESCAPED.get(m.group(1), m.group(1)), text)


def parse(text, suffixes):
    raw = collections.OrderedDict()
    tags = {}
    pending = None
    for line in text.splitlines():
        m = TAG.match(line)
        if m:
            pending = (int(m.group(1)), bool(m.group(2)))
            continue
        m = ENTRY.match(line)
        if m:
            key = unescape(m.group(1))
            raw[key] = unescape(m.group(2))
            if pending is not None:
                tags[key] = pending
            pending = None
        elif line.strip() and not line.strip().startswith('//'):
            pending = None
    other = suffixes['other']
    bases = {key[:-len(other)] for key in raw if key.endswith(other)}
    values = collections.OrderedDict()
    budgets = {}
    for key, value in raw.items():
        placed = False
        for category, suffix in suffixes.items():
            if key.endswith(suffix) and key[:-len(suffix)] in bases:
                base = key[:-len(suffix)]
                group = values.setdefault(base, {})
                if isinstance(group, dict):
                    group[category] = value
                if key in tags and base not in budgets:
                    budgets[base] = tags[key]
                placed = True
                break
        if not placed and key not in bases:
            values[key] = value
            if key in tags:
                budgets[key] = tags[key]
    return values, budgets


def texts(value):
    return list(value.values()) if isinstance(value, dict) else [value]


def tokens(text):
    found = []
    sequence = 0
    for m in PLACEHOLDER.finditer(text):
        token = m.group(0)
        if token == '%%' or token.startswith('{'):
            found.append((None, token, m.start(), m.end()))
            continue
        if m.group(1):
            index = int(m.group(1)[:-1])
        else:
            sequence += 1
            index = sequence
        found.append((index, token, m.start(), m.end()))
    return found


def placeholders(text):
    return collections.Counter(token for _, token, _, _ in tokens(text) if token != '%%')


def token_kind(token):
    return KIND[PLACEHOLDER.match(token).group(3)]


def normalized(text):
    parts = []
    last = 0
    for index, token, start, end in tokens(text):
        parts.append(text[last:start])
        if index is None:
            parts.append(token)
        else:
            parts.append('{%d%s}' % (index, token_kind(token)))
        last = end
    parts.append(text[last:])
    return ''.join(parts)


def english_key(value):
    if isinstance(value, dict):
        return ('plural', normalized(value.get('other', '')), normalized(value.get('one', value.get('other', ''))))
    return ('plain', normalized(value))


def allowed_sets(english):
    return [placeholders(text) for text in texts(english)]


def convert_text(text, english):
    mapping = {}
    positional = False
    sequential = False
    for form in texts(english):
        for index, token, _, _ in tokens(form):
            if index is None:
                continue
            if '$' in token:
                positional = True
            else:
                sequential = True
            if mapping.get(index, token) != token:
                return None
            mapping[index] = token
    if positional and sequential:
        return None
    parts = []
    last = 0
    order = []
    saw_positional = False
    saw_sequential = False
    for index, token, start, end in tokens(text):
        parts.append(text[last:start])
        if index is None:
            parts.append(token)
        else:
            if '$' in token:
                saw_positional = True
            else:
                saw_sequential = True
            if index not in mapping or token_kind(token) != token_kind(mapping[index]):
                return None
            parts.append(mapping[index])
            order.append(index)
        last = end
    parts.append(text[last:])
    if saw_positional and saw_sequential:
        return None
    if not positional and order != list(range(1, len(order) + 1)):
        return None
    return ''.join(parts)


def convert(value, english, forms):
    allowed = allowed_sets(english)
    if isinstance(english, dict):
        if not isinstance(value, dict):
            return None
        if any(form not in value for form in forms):
            return None
        result = {}
        for form in forms:
            text = convert_text(value[form], english)
            if text is None or not text.strip() or placeholders(text) not in allowed:
                return None
            result[form] = text
        return result
    if isinstance(value, dict):
        return None
    text = convert_text(value, english)
    if text is None or not text.strip() or placeholders(text) not in allowed:
        return None
    return text


