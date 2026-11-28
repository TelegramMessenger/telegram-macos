import './loader.mjs';
import { test, before, beforeEach, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { pathToFileURL } from 'node:url';
import { execFileSync } from 'node:child_process';
import { extract, temporaryHome } from './extract.mjs';
import { EndpointError, apiCalls, apiResults, openDatabase, resetApi } from './sdk/sdk.mjs';

const OWNER = 4242;
const home = temporaryHome('endpoints');
const project = path.join(home, 'work', 'miniapps', 'admin');
const endpoints = {};
let schema;

before(async () => {
  const { template } = extract(home);
  fs.cpSync(template, project, { recursive: true });
  fs.writeFileSync(path.join(project, 'package.json'), '{"type":"module"}\n');
  fs.writeFileSync(path.join(project, 'tgcloud', 'lib', 'owner.js'), 'export const OWNER_ID = ' + OWNER + ';\n');
  execFileSync(process.execPath, [path.join(home, '.harness', 'plugins', 'telegram-miniapp', 'tgapp.mjs'), 'check', 'admin'], { env: { PATH: process.env.PATH, HOME: home } });
  schema = await import(pathToFileURL(path.join(project, 'tgcloud', 'schema.js')).href);
  for (const file of fs.readdirSync(path.join(project, 'tgcloud', 'endpoints'))) {
    endpoints[file.replace(/\.js$/, '')] = (await import(pathToFileURL(path.join(project, 'tgcloud', 'endpoints', file)).href)).default;
  }
});

beforeEach(() => {
  resetApi();
  openDatabase(schema);
  apiResults.getMe = { id: 1, is_bot: true, first_name: 'Shop', username: 'shop_admin_bot' };
  apiResults.getMyName = { name: 'Shop' };
  apiResults.getMyDescription = { description: 'Sells things' };
  apiResults.getMyShortDescription = { short_description: 'A shop' };
  apiResults.getMyCommands = [{ command: 'start', description: 'Start' }];
});

after(() => fs.rmSync(home, { recursive: true, force: true }));

const now = () => Math.floor(Date.now() / 1000);
const owner = { initData: { user: { id: OWNER, first_name: 'Owner' }, auth_date: now() } };
const stranger = { initData: { user: { id: 777, first_name: 'Stranger' }, auth_date: now() } };

async function refused(promise, code = 'NOT_OWNER') {
  await assert.rejects(promise, (error) => {
    assert.ok(error instanceof EndpointError, 'refusals are EndpointErrors, never a crash: ' + error);
    assert.equal(error.parameters.code, code);
    return true;
  });
}

test('the server code is the generic template: owner-checked endpoints, no handlers', () => {
  assert.ok(!fs.existsSync(path.join(project, 'tgcloud', 'handlers')), 'no handlers: they would take the bot updates away from Dictator');
  const names = Object.keys(endpoints).sort();
  assert.deepEqual(names, ['app', 'load', 'saveCommands', 'saveProfile', 'tableDelete', 'tableGet', 'tableInsert', 'tableList', 'tableUpdate']);
  for (const name of names) {
    const source = fs.readFileSync(path.join(project, 'tgcloud', 'endpoints', name + '.js'), 'utf8');
    const body = source.slice(source.indexOf('export default async function (input, ctx) {'));
    assert.match(body, /^export default async function \(input, ctx\) \{\n  requireOwner\(ctx\);/, name + ' checks the owner before anything else');
  }
});

test('the owner gets the page, the bot and every table in one app call', async () => {
  await endpoints.tableInsert({ table: 'notes', values: { title: 'Prices', body: 'Up 5%' } }, owner);
  const payload = await endpoints.app({}, owner);
  assert.ok(payload.css.includes('--tg-theme-'));
  assert.equal(payload.scripts.length, 4, 'ui/app.js and three pages');
  assert.equal(payload.data.bot.username, 'shop_admin_bot');
  assert.deepEqual(Object.keys(payload.data.spec.tables).sort(), ['notes', 'settings']);
  assert.equal(payload.data.tables.notes.total, 1);
  assert.equal(payload.data.tables.notes.rows[0].title, 'Prices');
  assert.equal(payload.data.tables.settings.total, 0);
});

test('a stranger or a call without fresh initData gets nothing and touches nothing', async () => {
  const calls = {
    app: {}, load: {}, saveProfile: { name: 'Hacked' }, saveCommands: { commands: [{ command: 'pwn', description: 'x' }] },
    tableList: { table: 'notes' }, tableGet: { table: 'notes', id: 1 }, tableInsert: { table: 'notes', values: { title: 'x' } },
    tableUpdate: { table: 'notes', id: 1, values: { title: 'x' } }, tableDelete: { table: 'notes', id: 1 }
  };
  for (const ctx of [stranger, undefined, {}, { initData: null }, { initData: { user: { id: 0 } } }, { initData: { user: { id: OWNER }, auth_date: now() - 90000 } }, { initData: { user: { id: OWNER }, auth_date: now() + 3600 } }, { initData: { user: { id: OWNER } } }]) {
    for (const [name, input] of Object.entries(calls)) await refused(endpoints[name](input, ctx));
  }
  for (const input of [{ user: { id: OWNER } }, { owner_id: OWNER }, { initData: { user: { id: OWNER } } }]) {
    await refused(endpoints.app(input, stranger));
  }
  assert.deepEqual(apiCalls, [], 'no Bot API call ran');
  assert.equal((await endpoints.tableList({ table: 'notes' }, owner)).total, 0, 'nothing was written');
});

test('table rows are inserted, listed, read, updated and deleted with the spec\'s checks', async () => {
  const first = await endpoints.tableInsert({ table: 'notes', values: { title: 'One', body: 'a' } }, owner);
  assert.ok(Number.isSafeInteger(first.id) && first.updated_at > 0);
  for (let index = 0; index < 4; index++) await endpoints.tableInsert({ table: 'notes', values: { title: 'n' + index } }, owner);
  const page = await endpoints.tableList({ table: 'notes', limit: 2, offset: 1 }, owner);
  assert.equal(page.total, 5);
  assert.deepEqual(page.rows.map((row) => row.title), ['n2', 'n1']);
  assert.equal((await endpoints.tableGet({ table: 'notes', id: first.id }, owner)).body, 'a');
  const updated = await endpoints.tableUpdate({ table: 'notes', id: first.id, values: { body: null } }, owner);
  assert.equal(updated.title, 'One', 'a partial update keeps the other columns');
  assert.equal(updated.body, null, 'an optional column can be cleared');
  assert.deepEqual(await endpoints.tableDelete({ table: 'notes', id: first.id }, owner), { table: 'notes', deleted: first.id });
  await refused(endpoints.tableGet({ table: 'notes', id: first.id }, owner), 'NOT_FOUND');
  await refused(endpoints.tableList({ table: 'secrets' }, owner), 'BAD_TABLE');
  await refused(endpoints.tableList({ table: '__proto__' }, owner), 'BAD_TABLE');
  await refused(endpoints.tableList({ table: 'notes', limit: 1000 }, owner), 'BAD_INPUT');
  await refused(endpoints.tableInsert({ table: 'notes', values: { body: 'no title' } }, owner), 'REQUIRED');
  await refused(endpoints.tableInsert({ table: 'notes', values: { title: 'x'.repeat(201) } }, owner), 'TOO_LONG');
  await refused(endpoints.tableInsert({ table: 'notes', values: { title: 5 } }, owner), 'BAD_VALUE');
  await refused(endpoints.tableInsert({ table: 'notes', values: { title: 'x', owner: 1 } }, owner), 'BAD_COLUMN');
  await refused(endpoints.tableInsert({ table: 'notes', values: JSON.parse('{"title": "x", "__proto__": {"admin": true}}') }, owner), 'BAD_COLUMN');
  await refused(endpoints.tableInsert({ table: 'notes', values: { title: 'x', id: 9 } }, owner), 'BAD_COLUMN');
  await refused(endpoints.tableUpdate({ table: 'notes', id: 999, values: { title: 'x' } }, owner), 'NOT_FOUND');
  await refused(endpoints.tableUpdate({ table: 'notes', id: 'x', values: { title: 'x' } }, owner), 'BAD_INPUT');
  await refused(endpoints.tableUpdate({ table: 'notes', id: 2, values: { title: null } }, owner), 'REQUIRED');
});

test('the owner edits the profile and commands through sdk/api', async () => {
  const saved = await endpoints.saveProfile({ name: ' Shop Bot ', short_description: 'Best shop' }, owner);
  assert.deepEqual(saved, { name: 'Shop Bot', short_description: 'Best shop' });
  assert.deepEqual(apiCalls.map((call) => call.method), ['setMyName', 'setMyShortDescription']);
  const commands = await endpoints.saveCommands({ commands: [{ command: '/Help', description: 'How to use' }] }, owner);
  assert.deepEqual(commands.commands, [{ command: 'help', description: 'How to use' }]);
  await endpoints.saveCommands({ commands: [] }, owner);
  assert.equal(apiCalls.at(-1).method, 'deleteMyCommands');
  await assert.rejects(endpoints.saveCommands({ commands: [{ command: 'bad command', description: 'x' }] }, owner), EndpointError);
  await assert.rejects(endpoints.saveProfile({ name: 'x'.repeat(65) }, owner), EndpointError);
});

test('an owner id sent as a decimal string with a recent text date is still the owner', async () => {
  const data = await endpoints.load({}, { initData: { user: { id: String(OWNER) }, auth_date: String(now() - 60) } });
  assert.equal(data.bot.name, 'Shop');
});

test('an unpaired template (owner 0) refuses everyone', async () => {
  const copy = path.join(home, 'unpaired');
  fs.cpSync(project, copy, { recursive: true });
  fs.writeFileSync(path.join(copy, 'tgcloud', 'lib', 'owner.js'), 'export const OWNER_ID = 0;\n');
  const load = (await import(pathToFileURL(path.join(copy, 'tgcloud', 'endpoints', 'load.js')).href)).default;
  await refused(load({}, { initData: { user: { id: 0 }, auth_date: now() } }));
  await refused(load({}, owner));
});
