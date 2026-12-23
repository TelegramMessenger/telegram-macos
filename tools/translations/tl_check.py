import re
import unicodedata

from tl_strings import allowed_sets, placeholders, texts, tokens

SCRIPTS = {
    'ar': ('ARABIC',), 'fa': ('ARABIC',), 'ur': ('ARABIC',), 'he': ('HEBREW',), 'el': ('GREEK',),
    'ru': ('CYRILLIC',), 'uk': ('CYRILLIC',), 'be': ('CYRILLIC',), 'bg': ('CYRILLIC',), 'kk': ('CYRILLIC',),
    'mn': ('CYRILLIC',), 'sr': ('CYRILLIC',), 'tg': ('CYRILLIC',), 'hy': ('ARMENIAN',), 'ka': ('GEORGIAN',),
    'am': ('ETHIOPIC',), 'hi': ('DEVANAGARI',), 'bn': ('BENGALI',), 'gu': ('GUJARATI',), 'kn': ('KANNADA',),
    'ta': ('TAMIL',), 'th': ('THAI',), 'km': ('KHMER',), 'my': ('MYANMAR',), 'ko': ('HANGUL',),
    'ja': ('CJK', 'HIRAGANA', 'KATAKANA'), 'zh-hans': ('CJK',), 'zh-hant': ('CJK',),
}
STRIPPED = re.compile(r'%%|%(\d+\$)?(\.\d+)?(@|s|lld|ld|d|i|u|f)|\{[^}]*\}|`[^`]*`|\[[^\]]*\]\([^)]*\)|https?://\S+|@\w+')
ENGLISH_WORD = re.compile(r'[A-Za-z]{3,}')
LATIN_WORD = re.compile(r'[A-Za-z][A-Za-z0-9]*')
KEPT_NAMES = {'telegram', 'premium', 'stars', 'star', 'gif', 'gifs', 'api', 'bot', 'bots', 'instant', 'view', 'mini',
              'app', 'apps', 'litehtml', 'gpu', 'key', 'ton', 'fragment', 'dictator', 'loom', 'socks5', 'mtproto',
              'business', 'json', 'url', 'html', 'macos', 'mac', 'id', 'ok', 'pdf', 'qr', 'nft', 'usdt', 'gpt'}


def wrong_script(lang, english, value):
    scripts = SCRIPTS.get(lang)
    if not scripts:
        return False
    source = ' '.join(STRIPPED.sub(' ', text) for text in texts(english))
    if len(ENGLISH_WORD.findall(source)) < 2:
        return False
    for text in texts(value):
        for char in text:
            if char.isalpha() and unicodedata.name(char, '').startswith(scripts):
                return False
    kept = {w.lower() for text in texts(value) for w in LATIN_WORD.findall(STRIPPED.sub(' ', text))}
    return not kept.issubset(KEPT_NAMES)


def approximate_width(text):
    width = 0.0
    for char in text:
        if unicodedata.east_asian_width(char) in ('W', 'F'):
            width += 2.0
        elif unicodedata.combining(char):
            continue
        elif char.isupper():
            width += 1.3
        elif char in ' .,:;!|il\'"':
            width += 0.6
        else:
            width += 1.0
    return width


def sequence_of_kinds(text):
    return [token[-1] for index, token, _, _ in tokens(text) if index is not None and '$' not in token]


def value_errors(english, value, forms):
    if isinstance(english, dict):
        if not isinstance(value, dict):
            return ['expected an object with the plural forms ' + ', '.join(forms)]
        if set(value) != set(forms):
            return ['plural forms must be exactly ' + ', '.join(forms) + ', got ' + ', '.join(sorted(value))]
        if not all(isinstance(text, str) for text in value.values()):
            return ['every plural form must be a string']
    elif not isinstance(value, str):
        return ['expected a string, not plural forms']
    errors = []
    allowed = allowed_sets(english)
    english_orders = [sequence_of_kinds(text) for text in texts(english)]
    for text in texts(value):
        if not text.strip():
            errors.append('empty value')
            continue
        found = placeholders(text)
        if found not in allowed:
            wanted = ' or '.join(sorted(' '.join(sorted(s.elements())) or '(none)' for s in allowed))
            errors.append('placeholders {} do not match the English {}'.format(
                ' '.join(sorted(found.elements())) or '(none)', wanted))
            continue
        order = sequence_of_kinds(text)
        if len(set(order)) > 1 and order not in english_orders:
            errors.append('non-numbered placeholders must keep the English order; use the numbered form only if English has it')
    return errors


def check_items(items, translations, forms):
    report = {}
    for item in items:
        key = item['k']
        if key not in translations:
            report[key] = {'errors': ['missing translation'], 'warnings': []}
            continue
        value = translations[key]
        errors = value_errors(item['en'], value, forms)
        warnings = []
        if not errors and item.get('hard') and item.get('w'):
            widest = max(approximate_width(text) for text in texts(value))
            if widest > item['w'] * 1.1:
                warnings.append('about {:.0f} en wide, hard budget {}'.format(widest, item['w']))
        if errors or warnings:
            report[key] = {'errors': errors, 'warnings': warnings}
    unknown = sorted(set(translations) - {item['k'] for item in items})
    return report, unknown
