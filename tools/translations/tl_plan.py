import collections
import hashlib
import json
import math
import re

from tl_strings import IOS_SUFFIX, MAC_SUFFIX, convert, english_key, parse, texts

WORD = re.compile(r"[a-z][a-z']{2,}")
STOP = set('the and for you your are this that with can not will from has have all was were its into any been more '
           'than they them their our out who what when how which there here then also only just may one'.split())
SIMILAR = 10
HINTS = 3
EXAMPLES = 3
SNIPPET = 240
ALWAYS_ON = re.compile(r'^##\s*ALWAYS-ON', re.I)
TRIGGER_LINE = re.compile(r'^- \[([^\]]+)\]\s*(.*)$')
GLOSSARY_LINE = re.compile(r'^- \*\*(.+?)\*\*\s*[—-]\s*(.*)$')


def words(value):
    return {w for text in texts(value) for w in WORD.findall(text.lower()) if w not in STOP}


def english_hash(value):
    return hashlib.sha256(json.dumps(value, sort_keys=True, ensure_ascii=False).encode('utf-8')).hexdigest()[:16]


def snippet(value):
    if isinstance(value, dict):
        value = value.get('other') or next(iter(value.values()))
    return value if len(value) <= SNIPPET else value[:SNIPPET] + '…'


def load_pack(path, suffixes):
    with open(path, encoding='utf-8') as f:
        return parse(f.read(), suffixes)


def similar_index(en_mac, en_ios, wanted):
    corpus = [('ios', key, value) for key, value in en_ios.items()] + [('mac', key, value) for key, value in en_mac.items()]
    postings = collections.defaultdict(list)
    bags = []
    for position, (_, _, value) in enumerate(corpus):
        bag = words(value)
        bags.append(bag)
        for w in bag:
            postings[w].append(position)
    total = len(corpus)
    idf = {w: math.log(total / len(p)) for w, p in postings.items()}
    result = {}
    for key in wanted:
        bag = words(en_mac[key])
        if not bag:
            result[key] = []
            continue
        weight = sum(idf.get(w, 0) for w in bag) or 1.0
        scores = collections.Counter()
        for w in bag:
            plist = postings.get(w, ())
            if len(plist) > 1500:
                continue
            for position in plist:
                scores[position] += idf[w]
        ranked = []
        for position, score in scores.most_common(SIMILAR * 3):
            pack, other, _ = corpus[position]
            if pack == 'mac' and other == key:
                continue
            ranked.append([pack, other, round(score / (weight + 0.5 * sum(idf.get(w, 0) for w in bags[position] - bag)), 3)])
        ranked.sort(key=lambda r: -r[2])
        result[key] = [r[:2] for r in ranked[:SIMILAR]]
    return result


def parse_rulings(text):
    always = []
    rules = []
    in_always = False
    current = None
    for line in (text or '').splitlines():
        if line.startswith('#'):
            in_always = bool(ALWAYS_ON.match(line))
            current = None
            continue
        if in_always:
            always.append(line)
            continue
        m = TRIGGER_LINE.match(line)
        if m:
            current = {'triggers': [t.strip().lower() for t in m.group(1).split(',') if t.strip()],
                       'rule': m.group(2).strip()}
            rules.append(current)
        elif current is not None and line.startswith(' ') and line.strip():
            current['rule'] = (current['rule'] + ' ' + line.strip()).strip()
        else:
            current = None
    return {'alwaysOn': '\n'.join(always).strip('\n'), 'rules': rules}


def matching_rules(rules, english):
    text = '\n'.join(texts(english))
    found = []
    for rule in rules:
        for trigger in rule['triggers']:
            if re.search(r'(?<!\w)' + re.escape(trigger) + r'(?!\w)', text, re.I):
                found.append(rule['rule'])
                break
    return found


def parse_glossary(text):
    entries = []
    for line in (text or '').splitlines():
        m = GLOSSARY_LINE.match(line)
        if not m:
            continue
        names = [n.strip().rstrip('…').strip() for n in re.split(r'\s*/\s*', m.group(1)) if n.strip()]
        patterns = [re.compile(r'(?<!\w)' + re.escape(n) + r'(?!\w)', re.I) for n in names if len(n) >= 3]
        if patterns:
            entries.append((patterns, line[2:] if len(line) < 400 else line[2:400] + '…'))
    return entries


def glossary_for(entries, english_texts, limit=30):
    text = '\n'.join(english_texts)
    found = []
    for patterns, line in entries:
        if any(p.search(text) for p in patterns):
            found.append(line)
            if len(found) >= limit:
                break
    return found


def prefixes(key):
    parts = key.split('.')
    return ['.'.join(parts[:n]) + '.' for n in range(len(parts) - 1, 0, -1)]


class Language:
    def __init__(self, code, info, en_mac, en_ios, mac, ios, budgets, similar, rulings):
        self.code = code
        self.info = info
        self.forms = list(info.get('plural_forms') or ['other'])
        self.en_mac = en_mac
        self.en_ios = en_ios
        self.mac = mac
        self.ios = ios
        self.budgets = budgets
        self.similar = similar
        self.rulings = rulings
        self.prefix_index = collections.defaultdict(list)
        for key in mac:
            if key in en_mac:
                for prefix in prefixes(key):
                    self.prefix_index[prefix].append(key)

    def candidates(self, key, ios_by_en, mac_by_en):
        english = self.en_mac[key]
        found = []
        for other in ios_by_en.get(english_key(english), ()):
            if other in self.ios:
                converted = convert(self.ios[other], english, self.forms)
                if converted is not None:
                    found.append(('ios', other, converted))
        for other in mac_by_en.get(english_key(english), ()):
            if other != key and other in self.mac:
                converted = convert(self.mac[other], english, self.forms)
                if converted is not None:
                    found.append(('mac', other, converted))
        return found

    def examples(self, key):
        wanted = words(self.en_mac[key])
        for prefix in prefixes(key):
            found = self.prefix_index.get(prefix)
            if found:
                ranked = sorted(found, key=lambda k: (-len(wanted & words(self.en_mac[k])), k))[:EXAMPLES]
                return [[k, snippet(self.en_mac[k]), snippet(self.mac[k])] for k in ranked]
        return []

    def hints(self, key):
        found = []
        for pack, other in self.similar.get(key, ()):
            pair = None
            if pack == 'ios' and other in self.ios and other in self.en_ios:
                pair = [snippet(self.en_ios[other]), snippet(self.ios[other])]
            elif pack == 'mac' and other in self.mac and other in self.en_mac:
                pair = [snippet(self.en_mac[other]), snippet(self.mac[other])]
            if pair and pair not in found:
                found.append(pair)
            if len(found) >= HINTS:
                break
        return found

    def plan(self, ios_by_en, mac_by_en, rejected=None):
        rejected = rejected or {}
        reuse = {}
        items = []
        for key, english in self.en_mac.items():
            if key in self.mac:
                continue
            if all(not text.strip() for text in texts(english)):
                copied = english if not isinstance(english, dict) else {form: english.get(form, english.get('other', ' ')) for form in self.forms}
                reuse[key] = {'value': copied, 'source': 'copy', 'en': english_hash(english)}
                continue
            if key not in rejected and key in self.ios and key in self.en_ios and english_key(self.en_ios[key]) == english_key(english):
                converted = convert(self.ios[key], english, self.forms)
                if converted is not None:
                    reuse[key] = {'value': converted, 'source': 'ios-key', 'en': english_hash(english)}
                    continue
            found = self.candidates(key, ios_by_en, mac_by_en)
            distinct = []
            for _, _, value in found:
                if value not in distinct:
                    distinct.append(value)
            if len(distinct) == 1 and key not in rejected:
                reuse[key] = {'value': distinct[0], 'source': found[0][0] + '-same', 'en': english_hash(english)}
                continue
            item = {'k': key, 'en': english if not isinstance(english, dict) else
                    {c: english[c] for c in ('one', 'other') if c in english}, 'hash': english_hash(english)}
            if key in self.budgets:
                item['w'] = self.budgets[key][0]
                if self.budgets[key][1]:
                    item['hard'] = True
            if distinct:
                item['c'] = distinct[:5]
            if key in rejected:
                item['rejected'] = rejected[key]
                item.pop('c', None)
            hints = self.hints(key)
            if hints:
                item['h'] = hints
            examples = self.examples(key)
            if examples:
                item['x'] = examples
            rules = matching_rules(self.rulings['rules'], english)
            if rules:
                item['r'] = rules[:6]
            items.append(item)
        return reuse, items


def by_english(values):
    index = collections.defaultdict(list)
    for key, value in values.items():
        index[english_key(value)].append(key)
    return index


def load_language(paths, code, info, en_mac, en_ios, budgets, similar, rulings_text, posted=None):
    mac, _ = load_pack(paths(code, 'macos'), MAC_SUFFIX)
    for key, value in (posted or {}).items():
        if key in en_mac:
            mac.setdefault(key, value)
    ios, _ = load_pack(paths(code, 'ios'), IOS_SUFFIX)
    return Language(code, info, en_mac, en_ios, mac, ios, budgets, similar, parse_rulings(rulings_text))
