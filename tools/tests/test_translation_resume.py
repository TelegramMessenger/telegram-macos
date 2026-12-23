import contextlib
import io
import runpy
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch


TL = runpy.run_path(str(Path(__file__).resolve().parents[1] / 'translations' / 'tl'))
G = TL['merged'].__globals__


class TranslationResumeTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.context = patch.dict(G, WORK=self.tmp.name, selected=lambda options: {'ru': {}})
        self.context.start()
        self.addCleanup(self.context.stop)
        self.code = 'ru'
        self.old = 'Turn off notifications'
        self.new = 'Turn on notifications'
        self.write('jobs/ru/old.json', {'id': 'old', 'items': [{'k': 'Alerts.Toggle', 'en': self.old}, {'k': 'Alerts.Close', 'en': 'Close'}]})
        self.write('out/ru/old.json', {'job': 'old', 'translations': {'Alerts.Toggle': 'Выключить уведомления', 'Alerts.Close': 'Закрыть'}})
        self.write('lang/ru/items.json', {'lang': 'ru', 'language': 'Russian', 'pluralForms': ['other'], 'rtl': False, 'alwaysOn': '', 'items': [self.item('Alerts.Toggle', self.new), self.item('Alerts.Close', 'Close')]})

    def item(self, key, english):
        return {'k': key, 'en': english, 'hash': G['tl_plan'].english_hash(english)}

    def write(self, name, value):
        G['write_json'](str(Path(self.tmp.name) / name), value)

    def test_merge_ignores_old_english_but_keeps_unchanged_translation(self):
        values, _ = TL['merged'](self.code)
        self.assertNotIn('Alerts.Toggle', values)
        self.assertEqual(values['Alerts.Close']['value'], 'Закрыть')

    def test_jobs_regenerates_only_changed_english(self):
        with contextlib.redirect_stdout(io.StringIO()):
            TL['command_jobs'](SimpleNamespace(size=100))
        folder = Path(self.tmp.name) / 'jobs/ru'
        new = [G['read_json'](str(p)) for p in folder.glob('*.json') if p.name != 'old.json']
        self.assertEqual(len(new), 1)
        self.assertEqual([x['k'] for x in new[0]['items']], ['Alerts.Toggle'])
        self.assertEqual(new[0]['sourceHashes'], {'Alerts.Toggle': self.item('Alerts.Toggle', self.new)['hash']})

    def test_current_source_hash_wins_even_with_an_old_job_file(self):
        self.write('out/ru/old.json', {'job': 'old', 'translations': {'Alerts.Toggle': 'Включить уведомления'}, 'sourceHashes': {'Alerts.Toggle': self.item('Alerts.Toggle', self.new)['hash']}})
        values, _ = TL['merged'](self.code)
        self.assertEqual(values['Alerts.Toggle']['value'], 'Включить уведомления')

    def test_unmatched_output_is_ignored(self):
        self.write('out/ru/orphan.json', {'job': 'orphan', 'translations': {'Alerts.Toggle': 'Выключить уведомления'}})
        values, _ = TL['merged'](self.code)
        self.assertNotIn('Alerts.Toggle', values)

    def test_explicit_stale_hash_is_not_relabelled(self):
        self.write('out/ru/old.json', {'job': 'old', 'translations': {'Alerts.Toggle': 'Выключить уведомления'}, 'sourceHashes': {'Alerts.Toggle': self.item('Alerts.Toggle', self.old)['hash']}})
        self.assertNotIn('Alerts.Toggle', TL['merged'](self.code)[0])

    def test_dry_run_never_offers_translation_of_previous_english(self):
        client = SimpleNamespace(export=lambda code: '"Alerts.Toggle" = "Turn on notifications";\n"Alerts.Close" = "Close";' if code == 'en' else '')
        with patch.dict(G, api=lambda: client), contextlib.redirect_stdout(io.StringIO()) as output:
            TL['command_merge'](SimpleNamespace())
            TL['command_submit'](SimpleNamespace(lang='ru', sources=None, limit=None, dry_run=True))
        self.assertNotIn('Alerts.Toggle [model]', output.getvalue())
        self.assertIn('Alerts.Close [model]', output.getvalue())

    def test_full_plural_source_hash_survives_reduced_job_payload(self):
        english = {'one': '%d file', 'other': '%d files', 'zero': 'No files'}
        item = self.item('Files.Count', english)
        plan = {'items': [item]}
        self.write('lang/ru/items.json', plan)
        reduced = {'id': 'plural', 'items': [{'k': 'Files.Count', 'en': {'one': english['one'], 'other': english['other']}}], 'sourceHashes': {'Files.Count': item['hash']}}
        self.write('jobs/ru/plural.json', reduced)
        self.write('out/ru/plural.json', {'job': 'plural', 'translations': {'Files.Count': {'other': '%d файлов'}}, 'sourceHashes': reduced['sourceHashes']})
        self.assertEqual(TL['merged'](self.code)[0]['Files.Count']['en'], item['hash'])


if __name__ == '__main__':
    unittest.main()
