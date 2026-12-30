import hashlib
import json
import os
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

from tl_check import check_items

MODEL = os.environ.get('TL_MODEL', 'claude-opus-5-5')
EFFORT = os.environ.get('TL_EFFORT', 'medium')
FIX_ROUNDS = 2
EXIT_LIMIT = 75
LIMIT_WORDS = ('usage limit', 'rate limit', 'limit reached', 'overloaded', '529', 'too many requests')

SYSTEM = """You translate the user interface of Telegram for macOS, the native Mac app, from English into {language}.
You get a JSON job and answer with one JSON object and nothing else: no prose, no code fence.

Output: {{"<k>": "<translation>"}} for every item. When an item's "en" is an object of plural forms, its value is an
object with exactly these keys: {forms}. Values are plain text: a line break is a JSON "\\n", quotes are plain quotes.

Rules, in order of priority:
1. Placeholders (%@, %d, %1$@, %2$d, %%, {{name}}) appear exactly as in the English, the same number of times. Numbered
   ones (%1$@, %2$@) may move; unnumbered ones (%@, %d) keep the English order. Each plural form carries the
   placeholders of the English "other" form or of the "one" form.
2. Keep markup and symbols as they are: **bold**, __italic__, `code`, [text](url), URLs, @usernames, emoji, ⌘ ⌥ ⇧ keys,
   "…", leading or trailing spaces and line breaks.
3. The language's rulings ("alwaysOn" and an item's "r") are binding.
4. Terminology follows "h" (approved translations of similar strings in Telegram apps in this language) and "x"
   (approved strings of the same screen of this Mac app). Product and feature names (Telegram, Premium, Stars, TON,
   Fragment, Dictator, Loom, Business, Stories, Boosts, Gifts, ...) are written the way those approved strings write
   them. When "c" lists translations of the very same English used elsewhere, take the one that fits this item, or
   write a better one.
5. It is a Mac app: click, not tap; menus and buttons follow the language's capitalization conventions for macOS.
6. "w" is the room for the English text in en units (one en is about one average Latin lowercase letter). Stay within
   it; with "hard": true the text must fit, so prefer a shorter wording. "rejected" is a value the platform refused
   (INVALID_WIDTH: too wide for its slot); write a clearly shorter one.
7. Natural, concise, native interface language, the way Telegram speaks in {language}. Never leave English unless the
   approved strings keep that word untranslated (technical names, codes, file formats).
8. The key ("k") hints at the screen: e.g. Settings, ChatList, Wallet, StarGift, AIAssistant (an AI assistant inside
   Telegram), Dictator (a voice dictation and AI agent app paired with Telegram), Loom (the UI engine and its editor).
"""


def run_claude(system, prompt):
    command = [os.environ.get('TL_CLAUDE', 'claude'), '-p', '--tools', '', '--strict-mcp-config',
               '--disable-slash-commands', '--no-session-persistence', '--model', MODEL, '--effort', EFFORT,
               '--output-format', 'json', '--system-prompt', system]
    started = time.time()
    process = subprocess.run(command, input=prompt.encode('utf-8'), stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                             cwd=os.environ.get('TL_RUN_DIR', HERE), timeout=3600)
    raw = process.stdout.decode('utf-8', 'replace')
    try:
        reply = json.loads(raw)
    except ValueError:
        reply = {'is_error': True, 'result': raw[-2000:] + process.stderr.decode('utf-8', 'replace')[-2000:]}
    reply['seconds'] = round(time.time() - started, 1)
    return reply


def parse_object(text):
    start = text.find('{')
    end = text.rfind('}')
    if start < 0 or end <= start:
        return None
    try:
        value = json.loads(text[start:end + 1])
    except ValueError:
        return None
    return value if isinstance(value, dict) else None


def limited(reply):
    text = str(reply.get('result', '')).lower()
    return bool(reply.get('is_error')) and any(word in text for word in LIMIT_WORDS)


def job_prompt(job, items, errors=None):
    payload = {'lang': job['lang'], 'language': job['language'], 'pluralForms': job['pluralForms'],
               'rtl': job.get('rtl', False), 'alwaysOn': job.get('alwaysOn', ''), 'glossary': job.get('glossary', []),
               'items': [{key: value for key, value in item.items() if key != 'hash'} for item in items]}
    text = json.dumps(payload, ensure_ascii=False)
    if errors:
        lines = ['These items were rejected by the checker. Translate them again, fixing what it says:']
        for key, messages in errors.items():
            lines.append('- {}: {}'.format(key, '; '.join(messages)))
        return '\n'.join(lines) + '\n\n' + text
    return text


def english_hash(value):
    return hashlib.sha256(json.dumps(value, sort_keys=True, ensure_ascii=False).encode('utf-8')).hexdigest()[:16]


def translation_hashes(items):
    hashes = {}
    for item in items:
        key = item.get('k')
        source = item.get('hash')
        if not source and 'en' in item:
            source = english_hash(item['en'])
        if key and source:
            hashes[key] = source
    return hashes


def translate(job):
    forms = job['pluralForms']
    system = SYSTEM.format(language='{} ({})'.format(job['language'], job['lang']),
                           forms=', '.join('"{}"'.format(f) for f in forms))
    items = job['items']
    translations = {}
    usage = {'cost': 0.0, 'seconds': 0.0, 'calls': 0}
    pending = items
    errors = None
    for round_index in range(FIX_ROUNDS + 1):
        reply = run_claude(system, job_prompt(job, pending, errors))
        usage['calls'] += 1
        usage['cost'] += float(reply.get('total_cost_usd') or 0)
        usage['seconds'] += reply.get('seconds', 0)
        if limited(reply):
            return None, usage, 'limit: ' + str(reply.get('result'))[:300]
        answer = parse_object(str(reply.get('result', ''))) if not reply.get('is_error') else None
        if answer is None:
            if round_index == FIX_ROUNDS:
                break
            continue
        wanted = {item['k'] for item in pending}
        for key, value in answer.items():
            if key in wanted:
                translations[key] = value
        report, _ = check_items(items, translations, forms)
        failing = {key: entry['errors'] for key, entry in report.items() if entry['errors']}
        for key in failing:
            translations.pop(key, None)
        if not failing:
            break
        pending = [item for item in items if item['k'] in failing]
        errors = failing
    report, _ = check_items(items, translations, forms)
    failed = {key: entry['errors'] for key, entry in report.items() if entry['errors']}
    warnings = {key: entry['warnings'] for key, entry in report.items() if entry['warnings'] and not entry['errors']}
    return {'translations': translations, 'failed': failed, 'warnings': warnings, 'hashes': translation_hashes(items)}, usage, None


def read_job():
    try:
        job = json.loads(sys.stdin.buffer.read().decode('utf-8'))
    except UnicodeDecodeError:
        return 'the job on stdin is not UTF-8'
    except ValueError:
        return 'the job on stdin is not valid JSON'
    keys = ('id', 'lang', 'language', 'pluralForms', 'items')
    if not isinstance(job, dict) or any(key not in job for key in keys):
        return 'the job on stdin must be an object with ' + ', '.join(keys)
    return job


def main():
    job = read_job()
    if isinstance(job, str):
        sys.stderr.write('tl_worker.py: {}\n'.format(job))
        return 2
    result, usage, problem = translate(job)
    if problem:
        sys.stdout.buffer.write(json.dumps({'job': job['id'], 'problem': problem, 'usage': usage}).encode('utf-8'))
        return EXIT_LIMIT
    result['job'] = job['id']
    result['usage'] = usage
    sys.stdout.buffer.write(json.dumps(result, ensure_ascii=False).encode('utf-8'))
    return 0


if __name__ == '__main__':
    sys.exit(main())
