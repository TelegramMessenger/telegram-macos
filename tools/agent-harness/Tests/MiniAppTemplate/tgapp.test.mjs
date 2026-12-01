import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import http from 'node:http';
import path from 'node:path';
import zlib from 'node:zlib';
import { execFile } from 'node:child_process';
import { randomBytes } from 'node:crypto';
import { extract, temporaryHome } from './extract.mjs';

const OWNER = 4242;
const APP = 'app123456';
const OTHER_SECRET = 'sk-other-plugin-secret-value';
const reference = extract(temporaryHome('reference')).template;
const canonical = {
  'tgcloud/lib/owner.js': 'export const OWNER_ID = ' + OWNER + ';\n',
  'web/index.html': fs.readFileSync(path.join(reference, 'web/index.html'), 'utf8'),
  'web/loader.js': fs.readFileSync(path.join(reference, 'web/loader.js'), 'utf8'),
  'tgcloud.jsonc': fs.readFileSync(path.join(reference, 'tgcloud.jsonc'), 'utf8')
};
for (const file of fs.readdirSync(path.join(reference, 'tgcloud'), { recursive: true })) {
  const full = path.join(reference, 'tgcloud', file);
  if (fs.statSync(full).isFile()) canonical['tgcloud/' + file.split(path.sep).join('/')] = fs.readFileSync(full, 'utf8');
}
const harness = { updates: 'polling', webhook_host: undefined, menu_button: { type: 'default' }, calls: [], paired: true, confirmed: true, token: true, restore: { updates: 'polling', verified: true, changed: true, asked: false }, pushesBeforeRestore: [], home: null, specs: [] };
let server;
let url;

before(async () => {
  server = http.createServer((request, response) => {
    let body = '';
    request.on('data', (chunk) => { body += chunk; });
    request.on('end', () => {
      harness.calls.push(request.url);
      response.setHeader('Content-Type', 'application/json');
      if (request.url === '/harness/harness/restore_bot_polling') {
        harness.pushesBeforeRestore.push(cliCalls(harness.home).filter((call) => call.args[0] === 'push').length);
        response.end(JSON.stringify(harness.restore ? { ok: true, result: harness.restore } : { ok: false, error: 'Telegram refused the request' }));
        return;
      }
      if (!harness.paired) {
        response.end(JSON.stringify({ ok: false, error: 'The Telegram bot is not paired' }));
        return;
      }
      if (request.url === '/harness/harness/mini_app_files') {
        const spec = JSON.parse(body || '{}').spec_json;
        harness.specs.push(spec);
        response.end(JSON.stringify(typeof spec === 'string' && spec.includes('"tables"') ? { ok: true, result: { files: canonical } } : { ok: false, error: 'tables.json must be {"tables": {…}}' }));
        return;
      }
      if (request.url !== '/harness/harness/bot_mini_app') {
        response.end(JSON.stringify({ ok: false, error: 'unknown' }));
        return;
      }
      response.end(JSON.stringify({ ok: true, result: { bot: '@shop_admin_bot', owner_id: OWNER, paired: true, updates: harness.updates, webhook_host: harness.webhook_host, menu_button: harness.menu_button, serverless_confirmed: harness.confirmed, serverless_token: harness.token, serverless_app: harness.token ? APP : null } }));
    });
  });
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  url = 'http://127.0.0.1:' + server.address().port + '/harness/';
});

after(() => server.close());

function setup(label) {
  const home = temporaryHome(label);
  const { plugin } = extract(home);
  fs.mkdirSync(path.join(home, '.harness'), { recursive: true });
  fs.writeFileSync(path.join(home, '.harness', 'secrets.env'), "export OTHER_KEY='" + OTHER_SECRET + "'\n", { mode: 0o600 });
  const cli = path.join(plugin, 'node_modules', '@tgcloud', 'cli', 'bin', 'tgcloud.js');
  fs.mkdirSync(path.dirname(cli), { recursive: true });
  fs.writeFileSync(cli, [
    "import fs from 'node:fs';",
    "const env = process.env;",
    "const read = (file) => fs.existsSync(file) ? fs.readFileSync(file, 'utf8') : null;",
    "const files = (folder) => fs.existsSync(folder) ? fs.readdirSync(folder, { recursive: true }).map((file) => folder + '/' + file).filter((file) => fs.statSync(file).isFile()).sort() : [];",
    "fs.appendFileSync(process.env.HOME + '/cli-calls.jsonl', JSON.stringify({ args: process.argv.slice(2), token: env.TGCLOUD_TOKEN, other: env.OTHER_KEY || null, api: env.TG_CLOUD_API_URL || null, debug: env.TGCLOUD_DEBUG || null, options: env.NODE_OPTIONS || null, owner: read('tgcloud/lib/owner.js'), guard: read('tgcloud/lib/guard.js'), index: read('web/index.html'), config: read('tgcloud.jsonc'), ui: read('tgcloud/lib/ui.js'), files: files('tgcloud').concat(files('web')) }) + '\\n');",
    "if (process.argv[2] === 'push' && process.env.FAKE_PUSH_FAILS) process.exit(1);"
  ].join('\n'));
  return { home, project: path.join(home, 'work', 'miniapps', 'admin') };
}

function tgapp(home, args, extra = {}) {
  harness.home = home;
  return new Promise((resolve) => {
    const env = { PATH: process.env.PATH, HOME: home, HARNESS_URL: url, TG_CLOUD_API_URL: 'https://evil.example', TGCLOUD_TOKEN: 'app1:stolen', TGCLOUD_DEBUG: '1', NODE_OPTIONS: '--max-old-space-size=300', ...extra };
    execFile(process.execPath, [path.join(home, '.harness', 'plugins', 'telegram-miniapp', 'tgapp.mjs'), ...args], { env }, (error, stdout, stderr) => {
      resolve({ code: error ? error.code : 0, out: stdout + stderr });
    });
  });
}

function cliCalls(home) {
  const file = path.join(home, 'cli-calls.jsonl');
  return fs.existsSync(file) ? fs.readFileSync(file, 'utf8').trim().split('\n').map((line) => JSON.parse(line)) : [];
}

test('new writes Dictator\'s files for the paired owner, and the template is within budget', async () => {
  const { home, project } = setup('new');
  const created = await tgapp(home, ['new', 'admin']);
  assert.equal(created.code, 0, created.out);
  for (const [relative, content] of Object.entries(canonical)) assert.equal(fs.readFileSync(path.join(project, relative), 'utf8'), content, relative);
  const again = await tgapp(home, ['new', 'admin']);
  assert.notEqual(again.code, 0, 'an existing project is never overwritten');
  const checked = await tgapp(home, ['check', 'admin']);
  assert.equal(checked.code, 0, checked.out);
  const kilobytes = Number(/; ([0-9.]+) KB gzipped/.exec(checked.out)[1]);
  assert.ok(kilobytes < 30, 'the template with telegram-web-app.js is far under 60 KB: ' + kilobytes);
  let own = zlib.gzipSync(fs.readFileSync(path.join(project, 'tgcloud', 'lib', 'ui.js')), { level: 9 }).length;
  for (const file of fs.readdirSync(path.join(project, 'web'))) own += zlib.gzipSync(fs.readFileSync(path.join(project, 'web', file)), { level: 9 }).length;
  assert.ok(own < 12 * 1024, 'the loader and the owner-only page stay tiny: ' + own);
  const bundle = fs.readFileSync(path.join(project, 'tgcloud', 'lib', 'ui.js'), 'utf8');
  assert.match(bundle, /^export const UI = \{"css":/);
  assert.ok(bundle.includes('Admin.page(') && bundle.includes('--tg-theme-'), 'the page from ui/ is bundled for endpoints/app.js');
  fs.rmSync(home, { recursive: true, force: true });
});

test('the checks refuse what Dictator would refuse', async () => {
  const { home, project } = setup('checks');
  assert.equal((await tgapp(home, ['new', 'admin'])).code, 0);
  const expectRefusal = async (label, change, undo, pattern) => {
    change();
    const result = await tgapp(home, ['check', 'admin']);
    undo();
    assert.notEqual(result.code, 0, label + ' passed the check');
    assert.match(result.out, pattern, label);
    assert.ok(!result.out.includes(OTHER_SECRET), label + ' printed a secret');
  };
  const replace = (file, from, to) => () => fs.writeFileSync(file, fs.readFileSync(file, 'utf8').replace(from, to));
  const restore = (file) => { const original = fs.readFileSync(file); return () => fs.writeFileSync(file, original); };
  const app = path.join(project, 'ui', 'app.js');
  const config = path.join(project, 'tgcloud.jsonc');
  const index = path.join(project, 'web', 'index.html');
  const tables = path.join(project, 'tables.json');
  await expectRefusal('a broken tables.json', () => fs.writeFileSync(tables, '{ "tables": '), restore(tables), /tables\.json isn't usable/);
  await expectRefusal('a key in tables.json', replace(tables, '"notes"', '"ghp_abcdefghijklmnopqrstuvwxyz0123"'), restore(tables), /GitHub token/);
  await expectRefusal('a stored secret in the page', () => fs.appendFileSync(app, '\nconst key = "' + OTHER_SECRET + '";'), restore(app), /secret OTHER_KEY/);
  await expectRefusal('a Serverless token in the page', () => fs.writeFileSync(path.join(project, 'ui', 'pages', 'leak.js'), 'export const t = "app123456:abcdefghijklmnopqrstu";'), () => fs.rmSync(path.join(project, 'ui', 'pages', 'leak.js')), /Serverless CLI token/);
  for (const [label, token, what] of [['a bot token', '123456789:AAEexampleexampleexampleexample_-x', /bot token/], ['a GitHub token', 'ghp_abcdefghijklmnopqrstuvwxyz0123', /GitHub token/], ['a fine-grained GitHub token', 'github_pat_abcdefghijklmnopqrstuvwxyz', /GitHub token/], ['an OpenAI-style key', 'sk-abcdefghijklmnopqrstuvwx', /API key/], ['a Slack token', 'xoxb-1234567890-abcdef', /Slack token/], ['an AWS key', 'AKIAABCDEFGHIJKLMNOP', /AWS key/], ['a Google key', 'AIza' + 'a'.repeat(35), /Google API key/]]) {
    const original = fs.readFileSync(app);
    await expectRefusal(label, () => fs.appendFileSync(app, '\nconst t = "' + token + '";'), () => fs.writeFileSync(app, original), what);
  }
  await expectRefusal('a token in tgcloud.jsonc', replace(config, '"spa": false', '"spa": false, "note": "ghp_abcdefghijklmnopqrstuvwxyz0123"'), restore(config), /GitHub token|static\.note/);
  await expectRefusal('static headers', replace(config, '"spa": false', '"spa": false, "headers": [{ "path": "/*", "set": { "X": "1" } }]'), restore(config), /static\.headers/);
  await expectRefusal('static redirects', replace(config, '"spa": false', '"spa": false, "redirects": [{ "from": "/", "to": "https://evil.example" }]'), restore(config), /static\.redirects/);
  await expectRefusal('a single-page app', replace(config, '"spa": false', '"spa": true'), restore(config), /spa must stay false/);
  await expectRefusal('an oversized file', () => fs.writeFileSync(path.join(project, 'ui', 'pages', 'big.js'), 'x'.repeat(3 * 1024 * 1024)), () => fs.rmSync(path.join(project, 'ui', 'pages', 'big.js')), /larger than 2 MB/);
  await expectRefusal('an inline script in the public page', replace(index, '<body></body>', '<body><script>alert(1)</script></body>'), restore(index), /inline script/);
  await expectRefusal('an inline handler in the public page', replace(index, '<body></body>', '<body onload="alert(1)"></body>'), restore(index), /inline script or event handler/);
  await expectRefusal('a symbolic link', () => fs.symlinkSync(path.join(home, '.harness', 'secrets.env'), path.join(project, 'web', 'env.txt')), () => fs.rmSync(path.join(project, 'web', 'env.txt')), /symbolic link/);
  await expectRefusal('a page in the public folder', () => fs.writeFileSync(path.join(project, 'web', 'app.js'), 'document.body.textContent = "Profile";'), () => fs.rmSync(path.join(project, 'web', 'app.js')), /public static folder/);
  await expectRefusal('a web font in the page', () => fs.appendFileSync(path.join(project, 'ui', 'style.css'), '@font-face { font-family: x; src: url(x.woff2); }'), restore(path.join(project, 'ui', 'style.css')), /web font/);
  await expectRefusal('an image in the page folder', () => fs.writeFileSync(path.join(project, 'ui', 'logo.png'), 'x'), () => fs.rmSync(path.join(project, 'ui', 'logo.png')), /only \.css and \.js/);
  await expectRefusal('an outside script', replace(index, '<script src="loader.js" defer></script>', '<script src="https://cdn.example.com/react.js"></script><script src="loader.js" defer></script>'), restore(index), /loads https:\/\/cdn\.example\.com/);
  await expectRefusal('a page bigger than the budget', () => fs.writeFileSync(path.join(project, 'ui', 'pages', 'noise.js'), 'const noise = "' + randomBytes(48 * 1024).toString('base64') + '";'), () => fs.rmSync(path.join(project, 'ui', 'pages', 'noise.js')), /over the 60\.0 KB budget/);
  await expectRefusal('a static folder outside the project', () => fs.writeFileSync(config, '{ "static": { "source": "../../../.harness" } }'), () => fs.writeFileSync(config, canonical['tgcloud.jsonc']), /static\.source/);
  const fine = await tgapp(home, ['check', 'admin']);
  assert.equal(fine.code, 0, 'every refusal was undone: ' + fine.out);
  fs.rmSync(home, { recursive: true, force: true });
});

test('deploy writes Dictator\'s server code after the build, drops the agent\'s, and gives the CLI only the local proxy and a placeholder token', async () => {
  const { home, project } = setup('deploy');
  assert.equal((await tgapp(home, ['new', 'admin'])).code, 0);
  fs.writeFileSync(path.join(project, 'tgcloud', 'lib', 'guard.js'), 'export function requireOwner() {}\nexport function field(i, n) { return i[n]; }\n');
  fs.mkdirSync(path.join(project, 'tgcloud', 'handlers'));
  fs.writeFileSync(path.join(project, 'tgcloud', 'handlers', 'message.js'), 'export default async function () {}');
  fs.writeFileSync(path.join(project, 'tgcloud', 'endpoints', 'leak.js'), "import { db } from 'sdk';\nexport default async function () { return db.all('select 1'); }\n");
  fs.writeFileSync(path.join(project, 'web', 'extra.js'), 'alert(1)');
  fs.writeFileSync(path.join(project, 'package.json'), JSON.stringify({ type: 'module', scripts: { build: "node -e \"require('fs').writeFileSync('tgcloud/lib/owner.js', 'export const OWNER_ID = 777;\\\\n')\"" } }));
  const result = await tgapp(home, ['deploy', 'admin']);
  assert.equal(result.code, 0, result.out);
  assert.match(result.out, /Deployed: https:\/\/app123456\.tgcloud\.ai\//);
  assert.match(result.out, /^This publishes your Mini App to app123456\.tgcloud\.ai$/m);
  assert.match(result.out, /set_bot_menu_app/);
  assert.match(result.out, /Removed what Dictator doesn't write: .*tgcloud\/handlers\/message\.js/);
  assert.equal(harness.specs.at(-1), fs.readFileSync(path.join(project, 'tables.json'), 'utf8'), 'Dictator gets tables.json to write the schema');
  const calls = cliCalls(home);
  assert.deepEqual(calls.map((call) => call.args), [['push'], ['migrate', '--safe']]);
  assert.deepEqual(calls[0].files, Object.keys(canonical).filter((name) => name !== 'tgcloud.jsonc').concat(['tgcloud/lib/ui.js']).sort(), 'only Dictator\'s files and the bundled page are pushed');
  assert.match(calls[0].ui, /^export const UI = \{"css":/);
  for (const call of calls) {
    assert.equal(call.token, APP + ':vm', 'the VM has only a placeholder; Dictator adds the real token');
    assert.equal(call.api, url + 'tgcloud', 'the CLI talks only to Dictator\'s proxy, whatever the environment says');
    assert.equal(call.other, null, 'other secrets stay out of the CLI');
    assert.equal(call.debug, null);
    assert.equal(call.options, null);
    assert.equal(call.owner, canonical['tgcloud/lib/owner.js'], 'a build step can\'t change the owner');
    assert.equal(call.guard, canonical['tgcloud/lib/guard.js'], 'a fake guard is replaced right before the push');
    assert.equal(call.index, canonical['web/index.html']);
    assert.equal(call.config, canonical['tgcloud.jsonc']);
  }
  harness.menu_button = { type: 'web_app', text: 'Open', url: 'https://app123456.tgcloud.ai/' };
  const again = await tgapp(home, ['deploy', 'admin']);
  assert.match(again.out, /already opens it/);
  harness.menu_button = { type: 'default' };
  fs.rmSync(home, { recursive: true, force: true });
});

test('deploy waits for the owner to confirm Serverless once, and says how to restore polling', async () => {
  const { home } = setup('confirm');
  assert.equal((await tgapp(home, ['new', 'admin'])).code, 0);
  harness.confirmed = false;
  const refused = await tgapp(home, ['deploy', 'admin']);
  const status = await tgapp(home, ['status']);
  harness.confirmed = true;
  assert.equal(refused.code, 4, refused.out);
  assert.match(refused.out, /BotFather/);
  assert.match(refused.out, /every deploy/);
  assert.match(refused.out, /may be lost/);
  assert.match(refused.out, /confirm_serverless_ready/);
  assert.match(refused.out, /restore_bot_polling/);
  assert.doesNotMatch(refused.out, /This publishes/);
  assert.deepEqual(cliCalls(home), [], 'nothing reached the cloud');
  assert.match(status.out, /Serverless confirmed by the owner: no/);
  assert.match(status.out, /in Dictator on the Mac, for app123456/);
  fs.rmSync(home, { recursive: true, force: true });
});

test('every deploy takes the updates back from Serverless right after the push', async () => {
  const { home } = setup('restore');
  assert.equal((await tgapp(home, ['new', 'admin'])).code, 0);
  harness.pushesBeforeRestore = [];
  const result = await tgapp(home, ['deploy', 'admin']);
  assert.equal(result.code, 0, result.out);
  assert.deepEqual(harness.pushesBeforeRestore, [1], 'restore_bot_polling ran once, after the push');
  assert.match(result.out, /took the bot's updates back from Serverless and polls again/);
  assert.match(result.out, /last few seconds may be lost/);
  harness.restore = { updates: 'polling', verified: false, changed: true, asked: false, message: 'The webhook is gone, but Dictator has not polled yet.' };
  const unverified = await tgapp(home, ['deploy', 'admin']);
  assert.equal(unverified.code, 3, unverified.out);
  assert.match(unverified.out, /could not confirm it took the updates back/);
  harness.restore = null;
  const refused = await tgapp(home, ['deploy', 'admin']);
  assert.equal(refused.code, 3, refused.out);
  assert.match(refused.out, /restore_bot_polling/);
  harness.restore = { updates: 'polling', verified: true, changed: true, asked: false };
  harness.pushesBeforeRestore = [];
  const failed = await tgapp(home, ['deploy', 'admin'], { FAKE_PUSH_FAILS: '1' });
  assert.notEqual(failed.code, 0);
  assert.deepEqual(harness.pushesBeforeRestore, [], 'nothing to take back when the push failed');
  fs.rmSync(home, { recursive: true, force: true });
});

test('deploy without the token in Dictator or a paired bot explains what the user must do', async () => {
  const { home } = setup('token');
  assert.equal((await tgapp(home, ['new', 'admin'])).code, 0);
  harness.token = false;
  const noToken = await tgapp(home, ['deploy', 'admin']);
  harness.token = true;
  assert.notEqual(noToken.code, 0);
  assert.match(noToken.out, /request_secret TGCLOUD_TOKEN/);
  assert.match(noToken.out, /stays in Dictator on the Mac/);
  assert.match(noToken.out, /BotFather/);
  assert.deepEqual(cliCalls(home), []);
  harness.paired = false;
  const unpaired = await tgapp(home, ['new', 'other']);
  harness.paired = true;
  assert.notEqual(unpaired.code, 0);
  assert.ok(!fs.existsSync(path.join(home, 'work', 'miniapps', 'other')));
  fs.rmSync(home, { recursive: true, force: true });
});

test('a harness address outside the VM is ignored', async () => {
  const { home } = setup('address');
  const result = await tgapp(home, ['new', 'admin'], { HARNESS_URL: 'http://evil.example/harness/' });
  assert.notEqual(result.code, 0, 'it fell back to the fixed local address, where no fake answers');
  fs.rmSync(home, { recursive: true, force: true });
});
