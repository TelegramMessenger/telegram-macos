import importlib.machinery
import importlib.util
import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch

HERE = Path(__file__).resolve().parent
loader = importlib.machinery.SourceFileLoader('tl_command', str(HERE / 'tl'))
spec = importlib.util.spec_from_loader('tl_command', loader)
tl = importlib.util.module_from_spec(spec)
loader.exec_module(tl)

import tl_worker


class TranslationJobTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.old_work = tl.WORK
        tl.WORK = str(self.root)
        self.addCleanup(setattr, tl, 'WORK', self.old_work)
        self.write('pull/langs-ios.json', [{'code': 'ru', 'name': 'Russian', 'plural_forms': ['other']}])
        self.write('pull/langs-macos.json', [{'code': 'ru', 'name': 'Russian', 'plural_forms': ['other']}])

    def write(self, relative, value):
        target = self.root / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(json.dumps(value, ensure_ascii=False), encoding='utf-8')

    def read(self, relative):
        return json.loads((self.root / relative).read_text(encoding='utf-8'))

    def plan(self, items):
        self.write('lang/ru/items.json', {'lang': 'ru', 'language': 'Russian', 'pluralForms': ['other'], 'rtl': False,
                                          'alwaysOn': '', 'items': items})
        self.write('lang/ru/reuse.json', {})

    def run_jobs(self):
        self.assertEqual(tl.command_jobs(SimpleNamespace(size=100, langs='ru')), 0)

    def job_files(self):
        folder = self.root / 'jobs/ru'
        return sorted(path.name for path in folder.glob('*.json')) if folder.exists() else []

    def test_job_items_keep_their_source_hash(self):
        self.plan([{'k': 'Alerts.Toggle', 'en': 'Turn off notifications', 'hash': 'sourcehash'}])
        self.run_jobs()
        names = self.job_files()
        self.assertEqual(len(names), 1)
        job = self.read('jobs/ru/' + names[0])
        self.assertEqual(job['items'][0]['hash'], 'sourcehash')

    def test_only_results_with_the_current_source_hash_stop_requeueing(self):
        self.plan([{'k': 'Alerts.Toggle', 'en': 'Turn on notifications', 'hash': 'new'},
                   {'k': 'Chat.Done', 'en': 'Done', 'hash': 'same'}])
        self.write('out/ru/result.json', {'translations': {'Alerts.Toggle': 'Включить уведомления', 'Chat.Done': 'Готово'},
                                          'hashes': {'Alerts.Toggle': 'old', 'Chat.Done': 'same'}})
        self.run_jobs()
        names = self.job_files()
        self.assertEqual(len(names), 1)
        job = self.read('jobs/ru/' + names[0])
        self.assertEqual([item['k'] for item in job['items']], ['Alerts.Toggle'])

    def test_legacy_result_uses_the_matching_saved_job_source(self):
        english = 'Turn off notifications'
        source = tl.tl_plan.english_hash(english)
        self.assertEqual(tl.translated_keys('ru', {'Alerts.Toggle': source}), set())
        self.write('jobs/ru/legacy.json', {'items': [{'k': 'Alerts.Toggle', 'en': english}]})
        self.write('out/ru/legacy.json', {'translations': {'Alerts.Toggle': 'Выключить уведомления'}})
        self.assertEqual(tl.translated_keys('ru', {'Alerts.Toggle': source}), {'Alerts.Toggle'})
        self.assertEqual(tl.translated_keys('ru', {'Alerts.Toggle': 'changed'}), set())

    def test_legacy_result_without_a_matching_source_is_excluded(self):
        self.write('out/ru/orphan.json', {'translations': {'Alerts.Toggle': 'Выключить уведомления'}})
        self.assertEqual(tl.translated_keys('ru', {'Alerts.Toggle': tl.tl_plan.english_hash('Turn off notifications')}), set())
        self.write('out/ru/unverifiable.json', {'translations': {'Alerts.Toggle': 'Выключить уведомления'}, 'hashes': {}})
        self.assertEqual(tl.translated_keys('ru', {'Alerts.Toggle': tl.tl_plan.english_hash('Turn off notifications')}), set())

    def test_merge_ignores_model_output_for_a_changed_source(self):
        english = 'Done'
        same = tl.tl_plan.english_hash(english)
        self.plan([{'k': 'Alerts.Toggle', 'en': 'Turn on notifications', 'hash': 'new'},
                   {'k': 'Chat.Done', 'en': english, 'hash': same}])
        self.write('jobs/ru/legacy.json', {'items': [{'k': 'Alerts.Toggle', 'en': 'Turn off notifications'},
                                                      {'k': 'Chat.Done', 'en': english}]})
        self.write('out/ru/legacy.json', {'translations': {'Alerts.Toggle': 'Включить уведомления', 'Chat.Done': 'Готово'}})
        values, _ = tl.merged('ru')
        self.assertNotIn('Alerts.Toggle', values)
        self.assertEqual(values['Chat.Done'], {'value': 'Готово', 'source': 'model', 'en': same})

    def test_job_generation_does_not_reuse_an_existing_same_minute_name(self):
        self.plan([{'k': 'Alerts.Toggle', 'en': 'Turn off notifications', 'hash': 'sourcehash'}])
        with patch.object(tl.time, 'strftime', return_value='01010203'):
            self.write('jobs/ru/ru-01010203-001.json', {'id': 'ru-01010203-001', 'items': []})
            self.write('out/ru/ru-01010203-001.json', {'translations': {}})
            self.run_jobs()
        self.assertEqual(self.job_files(), ['ru-01010203-001.json', 'ru-01010203-002.json'])
        self.assertEqual(self.read('jobs/ru/ru-01010203-001.json')['items'], [])
        self.assertEqual(self.read('jobs/ru/ru-01010203-002.json')['items'][0]['k'], 'Alerts.Toggle')

    def test_worker_result_hashes_preserve_or_reconstruct_item_sources(self):
        items = [{'k': 'one', 'en': 'One', 'hash': 'stored'}, {'k': 'two', 'en': 'Two'}]
        self.assertEqual(tl_worker.translation_hashes(items), {'one': 'stored', 'two': tl_worker.english_hash('Two')})
        self.assertEqual(tl_worker.translation_hashes([{'k': 'missing'}]), {})
        job = {'lang': 'ru', 'language': 'Russian', 'pluralForms': ['other'], 'items': items}
        self.assertNotIn('"hash"', tl_worker.job_prompt(job, items))

    def test_local_worker_is_started_with_this_python_and_no_shell(self):
        host = tl.Host('local', 1)
        self.assertEqual(host.command(), [sys.executable, os.path.join(tl.HERE, 'tl_worker.py')])
        self.assertEqual(host.environment()['TL_RUN_DIR'], tl.path('run'))

    def test_worker_pipes_are_utf8_when_the_system_encoding_is_not(self):
        job = {'id': 'ru-1', 'lang': 'ru', 'language': 'Russian', 'pluralForms': ['other'],
               'items': [{'k': 'Alerts.OK', 'en': 'Fine \u201cquoted\u201d'}]}
        script = ('import sys, tl_worker\n'
                  'def reply(system, prompt):\n'
                  '    assert "\\u201cquoted\\u201d" in prompt, ascii(prompt)\n'
                  '    return {"result": \'{"Alerts.OK": "\\u0425\\u043e\\u0440\\u043e\\u0448\\u043e"}\'}\n'
                  'tl_worker.run_claude = reply\n'
                  'sys.exit(tl_worker.main())\n')
        process = subprocess.run([sys.executable, '-B', '-c', script], cwd=HERE, stdout=subprocess.PIPE,
                                 stderr=subprocess.PIPE, timeout=60,
                                 input=json.dumps(job, ensure_ascii=False).encode('utf-8'),
                                 env=dict(os.environ, PYTHONIOENCODING='cp1252', PYTHONUTF8='0'))
        self.assertEqual(process.returncode, 0, process.stderr.decode('utf-8', 'replace'))
        self.assertEqual(json.loads(process.stdout.decode('utf-8'))['translations'],
                         {'Alerts.OK': '\u0425\u043e\u0440\u043e\u0448\u043e'})

    def test_commands_before_pull_say_to_pull_first(self):
        tl.WORK = str(self.root / 'empty')
        for command in ('plan', 'jobs', 'farm', 'merge', 'status'):
            with self.subTest(command=command), self.assertRaisesRegex(SystemExit, 'run tl pull first'):
                tl.main([command])


class TranslationPlanningTests(unittest.TestCase):
    def setUp(self):
        self.folder = tempfile.TemporaryDirectory()
        self.addCleanup(self.folder.cleanup)
        self.root = Path(self.folder.name)

    def test_fresh_export_wins_over_posted_value_and_missing_key_uses_posted(self):
        def paths(code, platform):
            return str(self.root / f'{code}-{platform}.strings')

        (self.root / 'ru-macos.strings').write_text('"a" = "Новый";\n', encoding='utf-8')
        (self.root / 'ru-ios.strings').write_text('', encoding='utf-8')
        en_mac = {'a': 'Open', 'b': 'Close'}
        language = tl.tl_plan.load_language(
            paths, 'ru', {'name': 'Russian'}, en_mac, {}, {}, {}, '',
            posted={'a': 'Старый', 'b': 'Закрыть'})
        self.assertEqual(language.mac['a'], 'Новый')
        self.assertEqual(language.mac['b'], 'Закрыть')

    def test_similarity_cache_invalidates_when_english_values_change(self):
        old_work = tl.WORK
        tl.WORK = str(self.root)
        self.addCleanup(setattr, tl, 'WORK', old_work)
        ios = {'i': 'orange'}
        self.assertEqual(tl.similar_for({'a': 'orange'}, ios), {'a': [['ios', 'i']]})
        self.assertEqual(tl.similar_for({'a': 'blue'}, ios), {'a': []})


class SubmissionBatchTests(unittest.TestCase):
    def test_oversized_single_entry_is_rejected(self):
        entry = tl.payload('too.big', 'я' * 30720)
        with self.assertRaisesRegex(ValueError, 'too.big'):
            tl.batches([entry])

    def test_batch_sizing_matches_json_limit_and_serializes_linearly(self):
        entries = [tl.payload(f'k{i}', 'привет "' + str(i) + '"') for i in range(200)]
        dumps = tl.json.dumps
        seen = 0

        def count(value, *args, **kwargs):
            nonlocal seen
            if isinstance(value, dict) and 'strings' in value:
                seen += len(value['strings'])
            else:
                seen += 1
            return dumps(value, *args, **kwargs)

        with unittest.mock.patch.object(tl.json, 'dumps', side_effect=count):
            result = tl.batches(entries)
        self.assertEqual(seen, len(entries))
        for batch in result:
            encoded = json.dumps({'strings': batch}, ensure_ascii=False).encode('utf-8')
            self.assertLessEqual(len(encoded), tl.SUBMIT_BYTES)
        self.assertEqual(sum(len(batch) for batch in result), len(entries))


class TranslationResultTests(unittest.TestCase):
    def setUp(self):
        self.folder = tempfile.TemporaryDirectory()
        self.addCleanup(self.folder.cleanup)
        self.root = Path(self.folder.name)
        self.old_work = tl.WORK
        tl.WORK = str(self.root)
        self.addCleanup(setattr, tl, 'WORK', self.old_work)

    def write(self, relative, value):
        target = self.root / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(json.dumps(value, ensure_ascii=False), encoding='utf-8')

    def test_rejected_value_is_requeued_and_corrected_value_is_merged(self):
        source = tl.tl_plan.english_hash('Open')
        self.write('lang/ru/items.json', {
            'items': [{'k': 'a', 'en': 'Open', 'rejected': {'value': 'Откр.'}}],
            'pluralForms': ['other'],
        })
        self.write('out/ru/a.json', {'hashes': {'a': source}, 'translations': {'a': 'Откр.'}})
        self.assertEqual(tl.translated_keys('ru', {'a': source}, {'a': 'Откр.'}), set())
        self.assertNotIn('a', tl.merged('ru')[0])
        self.write('out/ru/b.json', {'hashes': {'a': source}, 'translations': {'a': 'Открыть'}})
        self.assertEqual(tl.translated_keys('ru', {'a': source}, {'a': 'Откр.'}), {'a'})
        self.assertEqual(tl.merged('ru')[0]['a']['value'], 'Открыть')

    def test_translated_keys_and_merge_decode_each_result_once(self):
        source = tl.tl_plan.english_hash('Open')
        self.write('lang/ru/items.json', {'items': [{'k': 'a', 'en': 'Open'}], 'pluralForms': ['other']})
        self.write('out/ru/a.json', {'hashes': {'a': source}, 'translations': {'a': 'Открыть'}})
        read_json = tl.read_json
        reads = []

        def record(file_path, default=None):
            if str(file_path).endswith('out/ru/a.json'):
                reads.append(file_path)
            return read_json(file_path, default)

        with unittest.mock.patch.object(tl, 'read_json', side_effect=record):
            self.assertEqual(tl.translated_keys('ru', {'a': source}), {'a'})
            self.assertEqual(len(reads), 1)
            reads.clear()
            self.assertEqual(tl.merged('ru')[0]['a']['value'], 'Открыть')
            self.assertEqual(len(reads), 1)


class UnreadableStateTests(unittest.TestCase):
    def test_a_broken_state_file_is_named_in_one_line(self):
        cases = ((b'[1,2', 'is not valid JSON; delete it or run tl pull again'), (b'\xff\xfe', 'is not UTF-8'))
        for data, reason in cases:
            with self.subTest(data=data), tempfile.TemporaryDirectory() as folder:
                file = os.path.join(folder, 'pull', 'langs-ios.json')
                os.makedirs(os.path.dirname(file))
                with open(file, 'wb') as handle:
                    handle.write(data)
                result = subprocess.run([sys.executable, '-B', str(HERE / 'tl'), 'status'], env=dict(os.environ, TL_WORK=folder),
                                        stdout=subprocess.PIPE, stderr=subprocess.PIPE)
                self.assertEqual(result.returncode, 2)
                self.assertEqual(result.stderr.decode('utf-8'), 'tl: {} {}\n'.format(file, reason))

class WorkerInputTests(unittest.TestCase):
    def test_an_unusable_job_is_named_in_one_line(self):
        cases = ((b'[1,2', 'the job on stdin is not valid JSON'), (b'\xff\xfe', 'the job on stdin is not UTF-8'),
                 (b'[]', 'the job on stdin must be an object with id, lang, language, pluralForms, items'),
                 (b'{"id": "1"}', 'the job on stdin must be an object with id, lang, language, pluralForms, items'))
        for data, reason in cases:
            with self.subTest(data=data):
                result = subprocess.run([sys.executable, '-B', str(HERE / 'tl_worker.py')], input=data,
                                        stdout=subprocess.PIPE, stderr=subprocess.PIPE)
                self.assertEqual(result.returncode, 2)
                self.assertEqual(result.stdout, b'')
                self.assertEqual(result.stderr.decode('utf-8'), 'tl_worker.py: {}\n'.format(reason))


class PlaceholderConversionTests(unittest.TestCase):
    def test_convert_rejects_mismatched_placeholder_kinds(self):
        cases = (
            ('swapped unnumbered into positional', 'Пригласите в %@ до %d человек.', 'Choose up to %1$d people to invite to %2$@.'),
            ('swapped positional types', '%2$@ (%1$d)', '%1$@ (%2$d)'),
            ('swapped unnumbered types', '%d и %@', '%@ and %d'),
        )
        for name, candidate, english in cases:
            with self.subTest(case=name):
                self.assertIsNone(tl.tl_plan.convert(candidate, english, ['other']))

    def test_convert_rejects_nonconsecutive_duplicate_and_mixed_placeholders(self):
        plain_cases = (
            ('duplicate positional into unnumbered', '%1$@ — %1$@', '%@ — %@'),
            ('mixed sequential and positional into unnumbered', '%@ и %2$@', '%@ and %@'),
            ('mixed sequential and positional into positional', '%@ и %2$@', '%1$@ and %2$@'),
            ('mixed english placeholders', '%1$@ %2$d', '%@ and %2$d'),
        )
        for name, candidate, english in plain_cases:
            with self.subTest(case=name):
                self.assertIsNone(tl.tl_plan.convert(candidate, english, ['other']))
        english_plural = {'one': '%@ joined', 'other': '%@ and %@ joined'}
        with self.subTest(case='skipped leading positional index in plural'):
            self.assertIsNone(tl.tl_plan.convert({'one': 'Присоединился %2$@', 'other': '%1$@ и %2$@ присоединились'}, english_plural, ['one', 'other']))

    def test_convert_preserves_valid_equivalent_and_reordered_placeholders(self):
        self.assertEqual(tl.tl_plan.convert('%2$@ (%1$d)', '%1$d: %2$@', ['other']), '%2$@ (%1$d)')
        self.assertEqual(tl.tl_plan.convert('%d: %@', '%1$d: %2$@', ['other']), '%1$d: %2$@')
        self.assertEqual(tl.tl_plan.convert('%1$s / %1$s', '%1$@ / %1$@', ['other']), '%1$@ / %1$@')
        self.assertEqual(tl.tl_plan.convert('%2$s', '%2$@', ['other']), '%2$@')
        self.assertEqual(tl.tl_plan.convert('%1$@ — %2$d', '%@ — %d', ['other']), '%@ — %d')
        self.assertEqual(tl.tl_plan.convert('%1$lld из %2$s (100%%)', '%1$d of %2$@ (100%%)', ['other']), '%1$d из %2$@ (100%%)')
        english_plural = {'one': '%@ sent 1', 'other': '%@ sent %d'}
        self.assertEqual(
            tl.tl_plan.convert({'one': '%1$@ отправил 1', 'other': '%1$@ отправил %2$lld'}, english_plural, ['one', 'other']),
            {'one': '%@ отправил 1', 'other': '%@ отправил %d'},
        )

    def test_plan_does_not_reuse_ios_translation_with_swapped_or_duplicate_placeholders(self):
        limit = {
            'one': 'Choose up to %1$d person to invite to %2$@.',
            'other': 'Choose up to %1$d people to invite to %2$@.',
        }
        en_mac = {
            'Bot.InvitePicker.RecipientLimit': limit,
            'Chat.Service.SecretChat.SetTimer1': '%@ set messages to auto-delete after %@',
            'Valid.Pair': '%@ sent %d files',
        }
        en_ios = {
            'Bot.InvitePicker.RecipientLimit': limit,
            'Chat.Service.SecretChat.SetTimer1': '%1$@ set messages to auto-delete after %2$@',
            'Valid.Pair': '%1$@ sent %2$lld files',
        }
        ios = {
            'Bot.InvitePicker.RecipientLimit': {
                'one': 'В %2$@ до %1$d.',
                'few': 'В %2$@ до %1$d.',
                'many': 'В %2$@ до %1$d.',
                'other': 'Пригласите в %@ до %d человек.',
            },
            'Chat.Service.SecretChat.SetTimer1': '%1$@ установил таймер для %1$@',
            'Valid.Pair': '%1$@ отправил %2$lld файлов',
        }
        info = {'name': 'Russian', 'plural_forms': ['one', 'few', 'many', 'other']}
        language = tl.tl_plan.Language('ru', info, en_mac, en_ios, {}, ios, {}, {}, {'alwaysOn': '', 'rules': []})
        reuse, items = language.plan(tl.tl_plan.by_english(en_ios), tl.tl_plan.by_english(en_mac))
        self.assertEqual(list(reuse), ['Valid.Pair'])
        self.assertEqual(reuse['Valid.Pair']['value'], '%@ отправил %d файлов')
        self.assertEqual([item['k'] for item in items], ['Bot.InvitePicker.RecipientLimit', 'Chat.Service.SecretChat.SetTimer1'])


if __name__ == '__main__':
    unittest.main()
