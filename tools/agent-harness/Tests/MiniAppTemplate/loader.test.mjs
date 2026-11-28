import { test, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import vm from 'node:vm';
import { extract, temporaryHome } from './extract.mjs';

const home = temporaryHome('loader');
const { template } = extract(home);
const web = path.join(template, 'web');
const loader = fs.readFileSync(path.join(web, 'loader.js'), 'utf8');
after(() => fs.rmSync(home, { recursive: true, force: true }));

function page({ initData = 'query_id=1', answer }) {
  const appended = [];
  const calls = [];
  const blobs = new Map();
  const context = { executed: [], started: null, setTimeout, queueMicrotask };
  context.window = context;
  context.Blob = class {
    constructor(parts) {
      this.text = parts.join('');
    }
  };
  context.URL = {
    createObjectURL(blob) {
      const url = 'blob:' + blobs.size;
      blobs.set(url, blob.text);
      return url;
    },
    revokeObjectURL(url) {
      blobs.delete(url);
    }
  };
  context.document = {
    createElement: (tag) => ({ tag }),
    head: {
      appendChild(node) {
        appended.push(node);
        if (node.tag === 'script') {
          queueMicrotask(() => {
            vm.runInContext(blobs.get(node.src), context);
            node.onload();
          });
        }
      }
    },
    body: { children: [] }
  };
  context.Telegram = {
    WebApp: {
      initData,
      ready() {},
      expand() {},
      Serverless: {
        call(name, input, callback) {
          calls.push(name);
          queueMicrotask(() => answer(callback));
        }
      }
    }
  };
  vm.createContext(context);
  vm.runInContext(loader, context);
  return { context, appended, calls };
}

const settle = () => new Promise((resolve) => setTimeout(resolve, 20));

test('the public files are only a blank loader: no markup, page names, logic beyond loading, or data', () => {
  assert.deepEqual(fs.readdirSync(web).sort(), ['index.html', 'loader.js']);
  const html = fs.readFileSync(path.join(web, 'index.html'), 'utf8');
  assert.match(html, /<body><\/body>/);
  assert.match(html, /<title><\/title>/);
  for (const text of [html, loader]) {
    for (const word of ['Profile', 'Commands', 'Notes', 'Settings', 'Admin.page', '<nav', '<main', 'saveProfile', 'getMy']) {
      assert.ok(!text.includes(word), word + ' is public');
    }
  }
  assert.ok(Buffer.byteLength(html) + Buffer.byteLength(loader) < 3 * 1024);
});

test('a stranger or a refused call gets an empty page', async () => {
  for (const answer of [
    (callback) => callback(Object.assign(new Error('This app is private.'), { type: 'ENDPOINT_ERROR', status: 400, parameters: { code: 'NOT_OWNER' } }), null),
    (callback) => callback(Object.assign(new Error('Unauthorized'), { type: 'UNAUTHORIZED', status: 401 }), null),
    (callback) => callback(null, { css: 'body{}' }),
    (callback) => callback(null, null)
  ]) {
    const { appended, calls, context } = page({ answer });
    await settle();
    assert.deepEqual(calls, ['app']);
    assert.deepEqual(appended, [], 'nothing was added to the page');
    assert.equal(context.started, null);
  }
});

test('without initData the loader asks for nothing', async () => {
  const { appended, calls } = page({ initData: '', answer: () => assert.fail('no call') });
  await settle();
  assert.deepEqual(calls, []);
  assert.deepEqual(appended, []);
});

test('the owner gets the style, the scripts in order, then start(data)', async () => {
  const ui = {
    css: 'main{color:red}',
    scripts: ['window.executed.push("app"); window.Admin = { start(data) { window.started = data; } };', 'window.executed.push("page1");', 'window.executed.push("page2");'],
    data: { bot: { name: 'Shop' } }
  };
  const { appended, context } = page({ answer: (callback) => callback(null, ui) });
  await settle();
  assert.equal(appended[0].tag, 'style');
  assert.equal(appended[0].textContent, 'main{color:red}');
  assert.deepEqual(appended.slice(1).map((node) => node.tag), ['script', 'script', 'script']);
  assert.deepEqual([...context.executed], ['app', 'page1', 'page2']);
  assert.deepEqual(JSON.parse(JSON.stringify(context.started)), { bot: { name: 'Shop' } });
});
