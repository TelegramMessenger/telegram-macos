---
id: telegram-miniapp
name: Telegram Mini Apps
summary: Builds, deploys and updates a Mini App for your Dictator bot on Telegram Serverless, such as an admin panel.
secrets:
  TGCLOUD_TOKEN: The Serverless CLI token: @BotFather → your bot → Serverless → CLI Access → Access token (app<id>:…). It controls your bot's Serverless code, database and webhook, so it stays in Dictator on the Mac.
---

# Telegram Mini Apps (Telegram Serverless)
Read ~/.harness/MINIAPPS.md first: the workflow, the tables.json format and the design rules (light, minimal, very
fast, Telegram-native). Use this only when the user asks for a Mini App, an admin panel or a page for their bot, never
instead of a widget.

    tgapp new admin        # scaffold ~/work/miniapps/admin from the admin panel template
    tgapp check admin      # no secrets, only the loader in public, size within 60 KB gzipped
    tgapp deploy admin     # Dictator writes the server code, push, safe schema changes, Dictator takes the updates back
    tgapp status [admin]   # token, the app URL, how the bot gets updates, its menu button, local changes
    tgapp list             # projects in ~/work/miniapps

You edit only two things: ui/ (app.js, style.css, pages/*.js: the page, which runs in the owner's Telegram without any
bot powers) and tables.json (the data tables). Dictator writes all server code itself: the endpoints, lib/, schema.js
from tables.json, web/ and tgcloud.jsonc. Anything else you put in tgcloud/ or web/ is deleted on deploy, and Dictator
refuses to publish server code that isn't byte for byte its own. The page works through Dictator's endpoints: app,
load, saveProfile, saveCommands, and tableList, tableGet, tableInsert, tableUpdate, tableDelete for every table in
tables.json. Custom server logic isn't available.

The Serverless token stays in Dictator on the Mac: ask for it with request_secret TGCLOUD_TOKEN, and it never reaches
the VM. tgapp deploy publishes through Dictator (http://127.0.0.1:8080/harness/tgcloud), which adds the token, checks
the deploy and forwards only what it checked. A tables.json change that drops a table or column, or changes a column's
type or required, asks the user first and lists what is lost. From a conversation that read others' text every publish
asks the user. Running code on Serverless, webhook changes and other management calls are refused, and the VM can't
reach cloud.telegram.org or *.tgcloud.ai directly; never run tgcloud yourself.

Before the first deploy the user turns Serverless on in @BotFather and mcp__harness__confirm_serverless_ready gets
their one-time OK; tgapp deploy refuses until then. Telegram Serverless takes the bot's webhook on every deploy, which
would silence Dictator's bot, so right after each push tgapp calls mcp__harness__restore_bot_polling: with that OK
Dictator removes Serverless's webhook without asking and checks it polls again. Messages sent to the bot in the few
seconds after a deploy may be lost. Tell the user the line deploy prints: "This publishes your Mini App to
app<id>.tgcloud.ai".

The app is served at https://app<id>.tgcloud.ai/, which anyone can open, so web/ holds only a blank loader. The page
reaches the browser only from the app endpoint after the owner check; anyone else gets a blank page. After the first
deploy, call mcp__harness__set_bot_menu_app with that URL: the user approves once, and the menu button opens the app in
the owner's chat only. mcp__harness__reset_bot_menu_app puts the usual button back. Never set the bot's default menu
button and never turn on "Main Mini App" in @BotFather: both would offer the app to everyone.

Rules:
- One bot has one Serverless project. Keep everything in one project (admin) and add pages to it.
- Never put tokens, keys or secrets in ui/ or tables.json: the page is published. tgapp and Dictator refuse them.
- A deploy publishes to the internet: tell the user what changes before deploying something they didn't ask for.
- If tgapp says Dictator no longer gets the bot's updates, tell the user and call mcp__harness__restore_bot_polling.
- The tgcloud CLI has no production logs; an endpoint's EndpointError message comes back to the page.

## Setup

```bash setup
export PATH="$HOME/.harness/node/bin:$PATH"
if ! command -v npm >/dev/null; then
  case "$(uname -m)" in aarch64|arm64) arch=arm64; sum=27453f7a0dd6b9e6738f1f6ea6a09b102ec7aa484de1e39d6a1c3608ad47aa6a ;; *) arch=x64; sum=4f862bab52039835efbe613b532238b6e4dde98d139a34e6923193e073438b13 ;; esac
  mkdir -p "$HOME/.harness/node"
  tarball="$(mktemp)"
  curl -fsSL -o "$tarball" "https://nodejs.org/dist/v22.11.0/node-v22.11.0-linux-$arch.tar.gz" && echo "$sum  $tarball" | sha256sum -c - >/dev/null && tar -xzf "$tarball" -C "$HOME/.harness/node" --strip-components=1
  rm -f "$tarball"
fi
plugin="$HOME/.harness/plugins/telegram-miniapp"
mkdir -p "$plugin" "$HOME/.local/bin" "$HOME/work/miniapps"
dirname "$(command -v node)" > "$plugin/node-bin"
cat > "$plugin/package.json" <<'TGAPP_EOF'
{
  "name": "tgapp-cli",
  "private": true,
  "dependencies": {
    "@tgcloud/cli": "0.2.0"
  }
}
TGAPP_EOF
cat > "$plugin/package-lock.json" <<'TGAPP_EOF'
{
  "name": "tgapp-cli",
  "lockfileVersion": 3,
  "requires": true,
  "packages": {
    "": {
      "name": "tgapp-cli",
      "dependencies": {
        "@tgcloud/cli": "0.2.0"
      }
    },
    "node_modules/@tgcloud/cli": {
      "version": "0.2.0",
      "resolved": "https://registry.npmjs.org/@tgcloud/cli/-/cli-0.2.0.tgz",
      "integrity": "sha512-YBlmOY8hh+mU0et+yoYcUG1P3aQ6qbffi19JOzn/Du8Ha0nHNGk5ScavwpB1xJ7ubcMV0UdOPGZsfPk8lDt1Ow==",
      "license": "MIT",
      "dependencies": {
        "chalk": "^5.3.0",
        "commander": "^12.0.0",
        "diff": "^9.0.0",
        "json5": "^2.2.3",
        "ora": "^8.0.0"
      },
      "bin": {
        "tgcloud": "bin/tgcloud.js"
      },
      "engines": {
        "node": ">=18.0.0"
      }
    },
    "node_modules/ansi-regex": {
      "version": "6.6.0",
      "resolved": "https://registry.npmjs.org/ansi-regex/-/ansi-regex-6.6.0.tgz",
      "integrity": "sha512-XZ5apbzreCbXSKwPjJstu8R0zOi247w3XYwWxtwBXgpZrCyc1Ka7p9/xY0A9/diMewmHbEKz+FIraWaEWjlN5g==",
      "license": "MIT",
      "engines": {
        "node": ">=12"
      },
      "funding": {
        "url": "https://github.com/chalk/ansi-regex?sponsor=1"
      }
    },
    "node_modules/chalk": {
      "version": "5.6.2",
      "resolved": "https://registry.npmjs.org/chalk/-/chalk-5.6.2.tgz",
      "integrity": "sha512-7NzBL0rN6fMUW+f7A6Io4h40qQlG+xGmtMxfbnH/K7TAtt8JQWVQK+6g0UXKMeVJoyV5EkkNsErQ8pVD3bLHbA==",
      "license": "MIT",
      "engines": {
        "node": "^12.17.0 || ^14.13 || >=16.0.0"
      },
      "funding": {
        "url": "https://github.com/chalk/chalk?sponsor=1"
      }
    },
    "node_modules/cli-cursor": {
      "version": "5.0.0",
      "resolved": "https://registry.npmjs.org/cli-cursor/-/cli-cursor-5.0.0.tgz",
      "integrity": "sha512-aCj4O5wKyszjMmDT4tZj93kxyydN/K5zPWSCe6/0AV/AA1pqe5ZBIw0a2ZfPQV7lL5/yb5HsUreJ6UFAF1tEQw==",
      "license": "MIT",
      "dependencies": {
        "restore-cursor": "^5.0.0"
      },
      "engines": {
        "node": ">=18"
      },
      "funding": {
        "url": "https://github.com/sponsors/sindresorhus"
      }
    },
    "node_modules/cli-spinners": {
      "version": "2.9.2",
      "resolved": "https://registry.npmjs.org/cli-spinners/-/cli-spinners-2.9.2.tgz",
      "integrity": "sha512-ywqV+5MmyL4E7ybXgKys4DugZbX0FC6LnwrhjuykIjnK9k8OQacQ7axGKnjDXWNhns0xot3bZI5h55H8yo9cJg==",
      "license": "MIT",
      "engines": {
        "node": ">=6"
      },
      "funding": {
        "url": "https://github.com/sponsors/sindresorhus"
      }
    },
    "node_modules/commander": {
      "version": "12.1.0",
      "resolved": "https://registry.npmjs.org/commander/-/commander-12.1.0.tgz",
      "integrity": "sha512-Vw8qHK3bZM9y/P10u3Vib8o/DdkvA2OtPtZvD871QKjy74Wj1WSKFILMPRPSdUSx5RFK1arlJzEtA4PkFgnbuA==",
      "license": "MIT",
      "engines": {
        "node": ">=18"
      }
    },
    "node_modules/diff": {
      "version": "9.0.0",
      "resolved": "https://registry.npmjs.org/diff/-/diff-9.0.0.tgz",
      "integrity": "sha512-svtcdpS8CgJyqAjEQIXdb3OjhFVVYjzGAPO8WGCmRbrml64SPw/jJD4GoE98aR7r25A0XcgrK3F02yw9R/vhQw==",
      "license": "BSD-3-Clause",
      "engines": {
        "node": ">=0.3.1"
      }
    },
    "node_modules/emoji-regex": {
      "version": "10.6.0",
      "resolved": "https://registry.npmjs.org/emoji-regex/-/emoji-regex-10.6.0.tgz",
      "integrity": "sha512-toUI84YS5YmxW219erniWD0CIVOo46xGKColeNQRgOzDorgBi1v4D71/OFzgD9GO2UGKIv1C3Sp8DAn0+j5w7A==",
      "license": "MIT"
    },
    "node_modules/get-east-asian-width": {
      "version": "1.7.0",
      "resolved": "https://registry.npmjs.org/get-east-asian-width/-/get-east-asian-width-1.7.0.tgz",
      "integrity": "sha512-XjH1AECxf0giL2V1aU8vKyRR2ppRUb5c0EvT7zuJTokQ74bNo52zOtghqdWIqrhUD79fo3x0WfKZdOqxF6LG1Q==",
      "license": "MIT",
      "engines": {
        "node": ">=18"
      },
      "funding": {
        "url": "https://github.com/sponsors/sindresorhus"
      }
    },
    "node_modules/is-interactive": {
      "version": "2.0.0",
      "resolved": "https://registry.npmjs.org/is-interactive/-/is-interactive-2.0.0.tgz",
      "integrity": "sha512-qP1vozQRI+BMOPcjFzrjXuQvdak2pHNUMZoeG2eRbiSqyvbEf/wQtEOTOX1guk6E3t36RkaqiSt8A/6YElNxLQ==",
      "license": "MIT",
      "engines": {
        "node": ">=12"
      },
      "funding": {
        "url": "https://github.com/sponsors/sindresorhus"
      }
    },
    "node_modules/is-unicode-supported": {
      "version": "2.1.0",
      "resolved": "https://registry.npmjs.org/is-unicode-supported/-/is-unicode-supported-2.1.0.tgz",
      "integrity": "sha512-mE00Gnza5EEB3Ds0HfMyllZzbBrmLOX3vfWoj9A9PEnTfratQ/BcaJOuMhnkhjXvb2+FkY3VuHqtAGpTPmglFQ==",
      "license": "MIT",
      "engines": {
        "node": ">=18"
      },
      "funding": {
        "url": "https://github.com/sponsors/sindresorhus"
      }
    },
    "node_modules/json5": {
      "version": "2.2.3",
      "resolved": "https://registry.npmjs.org/json5/-/json5-2.2.3.tgz",
      "integrity": "sha512-XmOWe7eyHYH14cLdVPoyg+GOH3rYX++KpzrylJwSW98t3Nk+U8XOl8FWKOgwtzdb8lXGf6zYwDUzeHMWfxasyg==",
      "license": "MIT",
      "bin": {
        "json5": "lib/cli.js"
      },
      "engines": {
        "node": ">=6"
      }
    },
    "node_modules/log-symbols": {
      "version": "6.0.0",
      "resolved": "https://registry.npmjs.org/log-symbols/-/log-symbols-6.0.0.tgz",
      "integrity": "sha512-i24m8rpwhmPIS4zscNzK6MSEhk0DUWa/8iYQWxhffV8jkI4Phvs3F+quL5xvS0gdQR0FyTCMMH33Y78dDTzzIw==",
      "license": "MIT",
      "dependencies": {
        "chalk": "^5.3.0",
        "is-unicode-supported": "^1.3.0"
      },
      "engines": {
        "node": ">=18"
      },
      "funding": {
        "url": "https://github.com/sponsors/sindresorhus"
      }
    },
    "node_modules/log-symbols/node_modules/is-unicode-supported": {
      "version": "1.3.0",
      "resolved": "https://registry.npmjs.org/is-unicode-supported/-/is-unicode-supported-1.3.0.tgz",
      "integrity": "sha512-43r2mRvz+8JRIKnWJ+3j8JtjRKZ6GmjzfaE/qiBJnikNnYv/6bagRJ1kUhNk8R5EX/GkobD+r+sfxCPJsiKBLQ==",
      "license": "MIT",
      "engines": {
        "node": ">=12"
      },
      "funding": {
        "url": "https://github.com/sponsors/sindresorhus"
      }
    },
    "node_modules/mimic-function": {
      "version": "5.0.1",
      "resolved": "https://registry.npmjs.org/mimic-function/-/mimic-function-5.0.1.tgz",
      "integrity": "sha512-VP79XUPxV2CigYP3jWwAUFSku2aKqBH7uTAapFWCBqutsbmDo96KY5o8uh6U+/YSIn5OxJnXp73beVkpqMIGhA==",
      "license": "MIT",
      "engines": {
        "node": ">=18"
      },
      "funding": {
        "url": "https://github.com/sponsors/sindresorhus"
      }
    },
    "node_modules/onetime": {
      "version": "7.0.0",
      "resolved": "https://registry.npmjs.org/onetime/-/onetime-7.0.0.tgz",
      "integrity": "sha512-VXJjc87FScF88uafS3JllDgvAm+c/Slfz06lorj2uAY34rlUu0Nt+v8wreiImcrgAjjIHp1rXpTDlLOGw29WwQ==",
      "license": "MIT",
      "dependencies": {
        "mimic-function": "^5.0.0"
      },
      "engines": {
        "node": ">=18"
      },
      "funding": {
        "url": "https://github.com/sponsors/sindresorhus"
      }
    },
    "node_modules/ora": {
      "version": "8.2.0",
      "resolved": "https://registry.npmjs.org/ora/-/ora-8.2.0.tgz",
      "integrity": "sha512-weP+BZ8MVNnlCm8c0Qdc1WSWq4Qn7I+9CJGm7Qali6g44e/PUzbjNqJX5NJ9ljlNMosfJvg1fKEGILklK9cwnw==",
      "license": "MIT",
      "dependencies": {
        "chalk": "^5.3.0",
        "cli-cursor": "^5.0.0",
        "cli-spinners": "^2.9.2",
        "is-interactive": "^2.0.0",
        "is-unicode-supported": "^2.0.0",
        "log-symbols": "^6.0.0",
        "stdin-discarder": "^0.2.2",
        "string-width": "^7.2.0",
        "strip-ansi": "^7.1.0"
      },
      "engines": {
        "node": ">=18"
      },
      "funding": {
        "url": "https://github.com/sponsors/sindresorhus"
      }
    },
    "node_modules/restore-cursor": {
      "version": "5.1.0",
      "resolved": "https://registry.npmjs.org/restore-cursor/-/restore-cursor-5.1.0.tgz",
      "integrity": "sha512-oMA2dcrw6u0YfxJQXm342bFKX/E4sG9rbTzO9ptUcR/e8A33cHuvStiYOwH7fszkZlZ1z/ta9AAoPk2F4qIOHA==",
      "license": "MIT",
      "dependencies": {
        "onetime": "^7.0.0",
        "signal-exit": "^4.1.0"
      },
      "engines": {
        "node": ">=18"
      },
      "funding": {
        "url": "https://github.com/sponsors/sindresorhus"
      }
    },
    "node_modules/signal-exit": {
      "version": "4.1.0",
      "resolved": "https://registry.npmjs.org/signal-exit/-/signal-exit-4.1.0.tgz",
      "integrity": "sha512-bzyZ1e88w9O1iNJbKnOlvYTrWPDl46O1bG0D3XInv+9tkPrxrN8jUUTiFlDkkmKWgn1M6CfIA13SuGqOa9Korw==",
      "license": "ISC",
      "engines": {
        "node": ">=14"
      },
      "funding": {
        "url": "https://github.com/sponsors/isaacs"
      }
    },
    "node_modules/stdin-discarder": {
      "version": "0.2.2",
      "resolved": "https://registry.npmjs.org/stdin-discarder/-/stdin-discarder-0.2.2.tgz",
      "integrity": "sha512-UhDfHmA92YAlNnCfhmq0VeNL5bDbiZGg7sZ2IvPsXubGkiNa9EC+tUTsjBRsYUAz87btI6/1wf4XoVvQ3uRnmQ==",
      "license": "MIT",
      "engines": {
        "node": ">=18"
      },
      "funding": {
        "url": "https://github.com/sponsors/sindresorhus"
      }
    },
    "node_modules/string-width": {
      "version": "7.2.0",
      "resolved": "https://registry.npmjs.org/string-width/-/string-width-7.2.0.tgz",
      "integrity": "sha512-tsaTIkKW9b4N+AEj+SVA+WhJzV7/zMhcSu78mLKWSk7cXMOSHsBKFWUs0fWwq8QyK3MgJBQRX6Gbi4kYbdvGkQ==",
      "license": "MIT",
      "dependencies": {
        "emoji-regex": "^10.3.0",
        "get-east-asian-width": "^1.0.0",
        "strip-ansi": "^7.1.0"
      },
      "engines": {
        "node": ">=18"
      },
      "funding": {
        "url": "https://github.com/sponsors/sindresorhus"
      }
    },
    "node_modules/strip-ansi": {
      "version": "7.2.0",
      "resolved": "https://registry.npmjs.org/strip-ansi/-/strip-ansi-7.2.0.tgz",
      "integrity": "sha512-yDPMNjp4WyfYBkHnjIRLfca1i6KMyGCtsVgoKe/z1+6vukgaENdgGBZt+ZmKPc4gavvEZ5OgHfHdrazhgNyG7w==",
      "license": "MIT",
      "dependencies": {
        "ansi-regex": "^6.2.2"
      },
      "engines": {
        "node": ">=12"
      },
      "funding": {
        "url": "https://github.com/chalk/strip-ansi?sponsor=1"
      }
    }
  }
}
TGAPP_EOF
npm ci --silent --no-fund --no-audit --ignore-scripts --prefix "$HOME/.harness/plugins/telegram-miniapp"
cat > "$plugin/tgapp.mjs" <<'TGAPP_EOF'
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import zlib from 'node:zlib';

const home = os.homedir();
const plugin = path.join(home, '.harness', 'plugins', 'telegram-miniapp');
const root = path.join(home, 'work', 'miniapps');
const cli = path.join(plugin, 'node_modules', '@tgcloud', 'cli', 'bin', 'tgcloud.js');
const requested = process.env.HARNESS_URL || 'http://127.0.0.1:8080/harness/';
const harness = /^http:\/\/(127\.0\.0\.1|localhost)(:\d+)?\//.test(requested) ? requested.replace(/\/*$/, '/') : 'http://127.0.0.1:8080/harness/';
const deployURL = harness + 'tgcloud';
const strippedVariables = ['TG_CLOUD_API_URL', 'TGCLOUD_BETA', 'TGCLOUD_DEBUG', 'TGCLOUD_ASSUME_TTY', 'TGCLOUD_TOKEN', 'NODE_OPTIONS', 'NODE_PATH'];
const budget = 60 * 1024;
const telegramScript = 21 * 1024;
const telegramScriptURL = /^https:\/\/telegram\.org\/js\/telegram-web-app\.js(\?[A-Za-z0-9=.&]*)?$/;
const loaderFiles = ['index.html', 'loader.js'];
const loaderLimit = 4 * 1024;
const fileLimit = 2 * 1024 * 1024;
const uiModule = path.join('tgcloud', 'lib', 'ui.js');
const specFile = 'tables.json';
const tokenShapes = [
  [/\b\d{5,16}:[A-Za-z0-9_-]{30,64}\b/, 'a Telegram bot token'],
  [/\bapp\d{1,20}:[A-Za-z0-9_-]{16,}/, 'a Serverless CLI token'],
  [/\bghp_[A-Za-z0-9]{20,}/, 'a GitHub token'],
  [/\bgithub_pat_[A-Za-z0-9_]{20,}/, 'a GitHub token'],
  [/\bsk-[A-Za-z0-9_-]{20,}/, 'an API key'],
  [/\bxox[abprs]-[A-Za-z0-9-]{10,}/, 'a Slack token'],
  [/\bAKIA[0-9A-Z]{16}\b/, 'an AWS key'],
  [/\bAIza[0-9A-Za-z_-]{35}/, 'a Google API key'],
  [/-----BEGIN [A-Z ]*PRIVATE KEY-----/, 'a private key']
];

function die(text, code = 1) {
  process.stderr.write('tgapp: ' + text + '\n');
  process.exit(code);
}

function say(text) {
  process.stdout.write(text + '\n');
}

function projectDir(name) {
  if (typeof name !== 'string' || !/^[a-z0-9][a-z0-9-]{0,39}$/.test(name)) {
    die('a project name is 1 to 40 characters: a-z, 0-9 and -, for example admin');
  }
  return path.join(root, name);
}

function readSecrets() {
  const values = {};
  let text = '';
  try {
    text = fs.readFileSync(path.join(home, '.harness', 'secrets.env'), 'utf8');
  } catch {
    return values;
  }
  for (const line of text.split('\n')) {
    const match = /^export ([A-Za-z_][A-Za-z0-9_]*)='((?:[^']|'\\'')*)'$/.exec(line);
    if (match) values[match[1]] = match[2].split("'\\''").join("'");
  }
  return values;
}

function appURL(app) {
  return 'https://' + app + '.tgcloud.ai/';
}

function cleanEnv(secrets, extra = {}) {
  const env = { ...process.env };
  for (const name of Object.keys(secrets)) delete env[name];
  for (const name of strippedVariables) delete env[name];
  env.NO_COLOR = '1';
  return { ...env, ...extra };
}

async function harnessTool(tool, soft = false, seconds = 30, body = {}) {
  let payload = {};
  try {
    const response = await fetch(harness + 'harness/' + tool, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body), signal: AbortSignal.timeout(seconds * 1000) });
    payload = await response.json();
  } catch (error) {
    payload = { ok: false, error: 'Dictator is unreachable from the VM (' + error.message + ')' };
  }
  if (!payload.ok) {
    if (soft) return null;
    die(String(payload.error || 'Dictator refused ' + tool));
  }
  return payload.result || {};
}

async function owner() {
  const info = await harnessTool('bot_mini_app');
  if (!Number.isSafeInteger(info.owner_id) || info.owner_id <= 0) {
    die('the Telegram bot in Dictator is not paired with its owner yet; ask the user to connect and pair it in Dictator.');
  }
  return info;
}

function serverlessApp(info) {
  if (info.serverless_token !== true || !/^app\d{1,20}$/.test(String(info.serverless_app || ''))) {
    die('Dictator doesn\'t hold the Serverless token yet. Ask the user to turn Serverless on in @BotFather (their bot → Serverless), then call request_secret TGCLOUD_TOKEN: the token is under Serverless → CLI Access → Access token. It stays in Dictator on the Mac; the VM never sees it.');
  }
  return info.serverless_app;
}

async function writeServer(dir) {
  let spec;
  try {
    spec = fs.readFileSync(path.join(dir, specFile), 'utf8');
  } catch {
    die('no ' + specFile + ' in ' + dir + '; it lists the data tables (see ~/.harness/MINIAPPS.md)');
  }
  if (Buffer.byteLength(spec) > 64 * 1024) die(specFile + ' is larger than 64 KB');
  const files = (await harnessTool('mini_app_files', false, 30, { spec_json: spec })).files || {};
  const keep = new Set(Object.keys(files).concat([uiModule.split(path.sep).join('/')]));
  const removed = [];
  for (const folder of ['tgcloud', 'web']) {
    walk(dir, path.join(dir, folder), (file, relative) => {
      const name = relative.split(path.sep).join('/');
      if (!keep.has(name)) {
        fs.rmSync(file);
        removed.push(name);
      }
    });
  }
  for (const [relative, content] of Object.entries(files)) {
    if (!/^(tgcloud\/[A-Za-z0-9_\/-]+\.js|web\/(index\.html|loader\.js)|tgcloud\.jsonc)$/.test(relative) || typeof content !== 'string') die('Dictator sent an unexpected file ' + relative);
    fs.mkdirSync(path.dirname(path.join(dir, relative)), { recursive: true });
    fs.writeFileSync(path.join(dir, relative), content);
  }
  fs.rmSync(path.join(dir, 'tgcloud.json'), { force: true });
  if (removed.length) say('Removed what Dictator doesn\'t write: ' + removed.join(', ') + '. Only ui/ and ' + specFile + ' are yours; Dictator writes every server file.');
}

function withoutComments(text) {
  let result = '';
  let quote = null;
  for (let index = 0; index < text.length; index++) {
    const character = text[index];
    if (quote) {
      result += character;
      if (character === '\\') result += text[++index] || '';
      else if (character === quote) quote = null;
    } else if (character === '"') {
      quote = character;
      result += character;
    } else if (character === '/' && text[index + 1] === '/') {
      while (index < text.length && text[index] !== '\n') index++;
      result += '\n';
    } else if (character === '/' && text[index + 1] === '*') {
      index = text.indexOf('*/', index + 2);
      if (index < 0) break;
      index++;
    } else {
      result += character;
    }
  }
  return result.replace(/,(\s*[}\]])/g, '$1');
}

function configFiles(dir) {
  return ['tgcloud.jsonc', 'tgcloud.json'].map((name) => path.join(dir, name)).filter((candidate) => fs.existsSync(candidate));
}

function staticFolder(dir) {
  const files = configFiles(dir);
  if (!files.length) die('no tgcloud.jsonc in ' + dir + '; create the project with tgapp new');
  if (files.length > 1) die('keep one of tgcloud.jsonc and tgcloud.json');
  let config;
  try {
    config = JSON.parse(withoutComments(fs.readFileSync(files[0], 'utf8')));
  } catch (error) {
    die(path.basename(files[0]) + ' is not valid JSON: ' + error.message);
  }
  const block = config && config.static;
  if (!block || typeof block !== 'object') die(path.basename(files[0]) + ' must keep "static": { "source": "web", "spa": false }');
  for (const key of Object.keys(block)) {
    if (key !== 'source' && key !== 'spa') die(path.basename(files[0]) + ' can\'t set static.' + key + ': the public loader takes no headers, redirects or other serving rules');
  }
  if (block.spa !== undefined && block.spa !== false) die('static.spa must stay false');
  const source = String(block.source || '');
  if (!/^[A-Za-z0-9_-]+(\/[A-Za-z0-9_-]+)*$/.test(source) || source.split('/')[0] === 'tgcloud' || source.split('/')[0] === 'node_modules') {
    die('static.source must be a folder inside the project, like web');
  }
  return source;
}

function walk(base, folder, visit) {
  let entries = [];
  try {
    entries = fs.readdirSync(folder, { withFileTypes: true });
  } catch {
    return;
  }
  for (const entry of entries) {
    const full = path.join(folder, entry.name);
    if (entry.isSymbolicLink()) die(path.relative(base, full) + ' is a symbolic link; links are never deployed, copy the file instead');
    if (entry.isDirectory()) walk(base, full, visit);
    else if (entry.isFile()) visit(full, path.relative(base, full));
  }
}





function checkProject(dir, secrets) {
  if (!fs.existsSync(path.join(dir, 'tgcloud'))) die('no tgcloud/ folder in ' + dir);
  const handlers = path.join(dir, 'tgcloud', 'handlers');
  let stat = null;
  try {
    stat = fs.lstatSync(handlers);
  } catch {}
  if (stat && (!stat.isDirectory() || fs.readdirSync(handlers).length > 0)) {
    die('refusing to deploy tgcloud/handlers/: a handler makes Telegram deliver the bot\'s updates to Serverless, and Dictator\'s bot would stop getting the owner\'s messages. Delete tgcloud/handlers/ and do the work in endpoints/ instead.');
  }
  const source = staticFolder(dir);
  const needles = Object.entries(secrets).filter(([, value]) => value.length >= 6).map(([name, value]) => [name, Buffer.from(value, 'utf8').toString('latin1')]);
  const scan = (file, relative) => {
    if (fs.statSync(file).size > fileLimit) die(relative + ' is larger than 2 MB; keep the Mini App\'s files small so they can be checked');
    const text = fs.readFileSync(file).toString('latin1');
    for (const [name, value] of needles) {
      if (text.includes(value)) die(relative + ' contains the secret ' + name + '. The page and the endpoints are published: never put secrets in them.');
    }
    for (const [shape, what] of tokenShapes) {
      if (shape.test(text)) die(relative + ' contains what looks like ' + what + '. The page and the endpoints are published: never put secrets in them.');
    }
  };
  for (const file of configFiles(dir).concat([path.join(dir, specFile)])) {
    if (fs.existsSync(file)) scan(file, path.relative(dir, file));
  }
  for (const folder of ['ui', source]) walk(dir, path.join(dir, folder), scan);
  let total = 0;
  walk(dir, path.join(dir, source), (file, relative) => {
    if (!loaderFiles.includes(path.relative(path.join(dir, source), file))) {
      die(relative + ' is in the public static folder. Anyone can open ' + source + '/, so it holds only index.html and loader.js; put the page in ui/, which endpoints/app.js serves to the owner alone.');
    }
    total += fs.statSync(file).size;
  });
  if (total > loaderLimit) die(source + '/ is ' + kilobytes(total) + '; the public loader stays under ' + kilobytes(loaderLimit) + ' with no markup, logic or data. Put the page in ui/.');
  const index = path.join(dir, source, 'index.html');
  if (fs.existsSync(index) && /<script\b(?![^>]*\bsrc\s*=)[^>]*>|\son[a-z]+\s*=/i.test(fs.readFileSync(index, 'utf8'))) {
    die(source + '/index.html has an inline script or event handler; the public page only loads telegram-web-app.js and loader.js');
  }
  return source;
}

function bundleUI(dir) {
  const folder = path.join(dir, 'ui');
  if (!fs.existsSync(path.join(folder, 'app.js'))) die('no ui/app.js in ' + dir + '; the page lives in ui/ and endpoints/app.js serves it to the owner');
  const styles = [];
  const pages = [];
  walk(dir, folder, (file, relative) => {
    if (/\.css$/.test(file)) styles.push(relative);
    else if (/\.js$/.test(file)) {
      if (relative !== path.join('ui', 'app.js')) pages.push(relative);
    } else die(relative + ': ui/ holds only .css and .js files; draw icons with CSS or inline SVG in the code');
  });
  const read = (relative) => fs.readFileSync(path.join(dir, relative), 'utf8');
  const css = styles.sort().map(read).join('\n');
  if (/@font-face|fonts\.googleapis\.com/i.test(css)) die('ui/ uses a web font; use the system font stack');
  const scripts = [read(path.join('ui', 'app.js'))].concat(pages.sort().map(read));
  fs.writeFileSync(path.join(dir, uiModule), 'export const UI = ' + JSON.stringify({ css, scripts }) + ';\n');
}

function kilobytes(bytes) {
  return (bytes / 1024).toFixed(1) + ' KB';
}

function measure(dir, source) {
  const sizes = [[uiModule, zlib.gzipSync(fs.readFileSync(path.join(dir, uiModule)), { level: 9 }).length]];
  walk(dir, path.join(dir, source), (file, relative) => {
    const data = fs.readFileSync(file);
    if (/\.(html?|css)$/i.test(file) && /@font-face|fonts\.googleapis\.com/i.test(data.toString('latin1'))) die(relative + ': no web fonts; use the system font stack');
    if (/\.html?$/i.test(file)) {
      for (const match of data.toString('utf8').matchAll(/<script\b[^>]*\bsrc\s*=\s*["']?([^"'\s>]+)/gi)) {
        if (!telegramScriptURL.test(match[1]) && match[1] !== 'loader.js') {
          die(relative + ' loads ' + match[1] + '; the loader page loads only https://telegram.org/js/telegram-web-app.js and loader.js, and the page itself comes from ui/ (no frameworks)');
        }
      }
    }
    sizes.push([relative, zlib.gzipSync(data, { level: 9 }).length]);
  });
  if (sizes.length < 2) die(source + '/ is empty; nothing to deploy');
  const total = sizes.reduce((sum, [, size]) => sum + size, telegramScript);
  if (total > budget) {
    const largest = sizes.sort((a, b) => b[1] - a[1]).slice(0, 3).map(([name, size]) => name + ' ' + kilobytes(size)).join(', ');
    die('the app is ' + kilobytes(total) + ' gzipped with telegram-web-app.js, over the ' + kilobytes(budget) + ' budget. Largest: ' + largest + '. Remove what is not essential (images, libraries, unused code).');
  }
  return total;
}

function build(dir, secrets) {
  let manifest = null;
  try {
    manifest = JSON.parse(fs.readFileSync(path.join(dir, 'package.json'), 'utf8'));
  } catch {}
  if (!manifest || !manifest.scripts || !manifest.scripts.build) return;
  say('Building with npm run build…');
  const run = spawnSync('npm', ['run', 'build'], { cwd: dir, env: cleanEnv(secrets), stdio: 'inherit' });
  if (run.status !== 0) die('the build failed; fix it and deploy again');
}

function cloud(dir, secrets, app, args) {
  if (!fs.existsSync(cli)) die('the tgcloud CLI is missing; reinstall the plugin with install_plugin telegram-miniapp');
  return spawnSync(process.execPath, [cli, ...args], { cwd: dir, env: cleanEnv(secrets, { TGCLOUD_TOKEN: app + ':vm', TG_CLOUD_API_URL: deployURL }), stdio: 'inherit' });
}

function deliveryWarning(info) {
  if (!info || info.updates !== 'webhook') return null;
  return 'WARNING: Telegram now sends this bot\'s updates to a webhook at ' + (info.webhook_host || 'another server') + ', so Dictator\'s bot gets none of the user\'s messages. Call mcp__harness__restore_bot_polling (no prompt for Telegram Serverless once the owner confirmed it; any other webhook asks the owner) and tell the user.';
}

function unconfirmed(info) {
  if (info && info.serverless_confirmed === true) return false;
  const bot = (info && info.bot) || 'the bot';
  say('Not deployed. Before the first deploy, the owner confirms Telegram Serverless once:');
  say('1. The owner opens @BotFather → ' + bot + ' → Serverless and turns it on.');
  say('2. Call mcp__harness__confirm_serverless_ready; the owner approves it once on the Mac or in the bot. Then deploy again.');
  say('Why: Telegram Serverless takes the bot\'s webhook on every deploy, and while any webhook is set Dictator\'s bot gets none of the owner\'s messages. With this OK, Dictator removes Serverless\'s webhook right after each deploy and polls again; messages sent in the few seconds after a deploy may be lost.');
  say('If the bot ever goes quiet: tgapp status, then mcp__harness__restore_bot_polling, or the owner turns Serverless off in @BotFather.');
  return true;
}

async function create(name, template) {
  if (template !== 'admin') die('the only template is admin');
  const dir = projectDir(name);
  if (fs.existsSync(dir)) die(dir + ' already exists; change it and run tgapp deploy ' + name);
  const source = path.join(plugin, 'templates', template);
  if (!fs.existsSync(path.join(source, 'ui', 'app.js'))) die('the ' + template + ' template is missing; reinstall the plugin with install_plugin telegram-miniapp');
  const info = await owner();
  fs.mkdirSync(root, { recursive: true });
  fs.cpSync(source, dir, { recursive: true });
  await writeServer(dir);
  bundleUI(dir);
  say('Created ' + dir + ' for ' + (info.bot || 'the bot') + ', open only to its owner.');
  say('Yours: ui/app.js, ui/style.css and ui/pages/*.js (the page, served only to the owner) and ' + specFile + ' (the data tables). Dictator writes everything else on every deploy: tgcloud/, web/ and tgcloud.jsonc.');
  say('Deploy it with: tgapp deploy ' + name);
}

async function deploy(name) {
  const dir = projectDir(name);
  if (!fs.existsSync(dir)) die('no project ' + name + ' in ~/work/miniapps; create it with tgapp new ' + name);
  const secrets = readSecrets();
  const info = await owner();
  const app = serverlessApp(info);
  if (unconfirmed(info)) process.exit(4);
  build(dir, secrets);
  await writeServer(dir);
  bundleUI(dir);
  const size = measure(dir, checkProject(dir, secrets));
  say('Size: ' + kilobytes(size) + ' gzipped with telegram-web-app.js (budget ' + kilobytes(budget) + ').');
  const url = appURL(app);
  say('This publishes your Mini App to ' + url.slice('https://'.length, -1));
  const push = cloud(dir, secrets, app, ['push']);
  if (push.status !== 0) {
    die('the publish failed (see above). Dictator checks every deploy and says what it refused; if it says the bot already has deployed modules, another project was deployed to this bot: a bot has one Serverless project, so keep working in that one.');
  }
  cloud(dir, secrets, app, ['migrate', '--safe']);
  say('');
  say('Deployed: ' + url);
  const restored = await harnessTool('restore_bot_polling', true, 90);
  if (!restored || restored.updates !== 'polling' || restored.verified !== true) {
    say('WARNING: Telegram Serverless takes the bot\'s webhook on every deploy, and Dictator could not confirm it took the updates back' + (restored && restored.message ? ': ' + restored.message : '.') + ' Tell the user, run tgapp status, and call mcp__harness__restore_bot_polling again.');
    process.exit(3);
  }
  say(restored.changed ? 'Dictator took the bot\'s updates back from Serverless and polls again. Messages sent to the bot in the last few seconds may be lost.' : 'Dictator polls the bot.');
  const after = await harnessTool('bot_mini_app', true);
  if (after && after.menu_button && after.menu_button.url === url) {
    say('The bot\'s menu button already opens it in the owner\'s chat.');
  } else {
    say('To open it from the bot\'s menu button, call mcp__harness__set_bot_menu_app with url ' + url + ' (the user approves once; it changes only the owner\'s chat).');
  }
}

function check(name) {
  const dir = projectDir(name);
  if (!fs.existsSync(dir)) die('no project ' + name + ' in ~/work/miniapps');
  const secrets = readSecrets();
  try {
    const spec = JSON.parse(fs.readFileSync(path.join(dir, specFile), 'utf8'));
    if (!spec || typeof spec.tables !== 'object') throw new Error('it needs a "tables" object');
  } catch (error) {
    die(specFile + ' isn\'t usable: ' + error.message + ' (see ~/.harness/MINIAPPS.md; Dictator checks it strictly when you deploy)');
  }
  bundleUI(dir);
  const size = measure(dir, checkProject(dir, secrets));
  say('OK: no secrets in ui/ or ' + specFile + ', only the loader in public, no web fonts or outside scripts; ' + kilobytes(size) + ' gzipped with telegram-web-app.js (budget ' + kilobytes(budget) + '). Dictator writes the server code and checks the tables when you deploy.');
}

function projects() {
  let names = [];
  try {
    names = fs.readdirSync(root).filter((name) => fs.existsSync(path.join(root, name, 'tgcloud')));
  } catch {}
  return names.sort();
}

async function status(name) {
  const info = await harnessTool('bot_mini_app', true);
  if (!info) {
    say('Bot: Dictator did not answer, or the bot is not connected and paired');
  } else {
    say('Serverless token: ' + (info.serverless_token ? 'in Dictator on the Mac, for ' + info.serverless_app : 'missing; request_secret TGCLOUD_TOKEN (it stays on the Mac)'));
    if (info.serverless_token) say('App URL: ' + appURL(info.serverless_app));
    say('Bot: ' + (info.bot || 'unknown') + (info.owner_id ? ', paired with its owner' : ', not paired'));
    say('Updates: ' + (info.updates === 'polling' ? 'Dictator gets them by polling' : info.updates === 'webhook' ? 'sent to a webhook at ' + info.webhook_host : 'unknown'));
    say('Serverless confirmed by the owner: ' + (info.serverless_confirmed ? 'yes' : 'no; after they turn it on in @BotFather, call mcp__harness__confirm_serverless_ready'));
    const button = info.menu_button || {};
    say('Menu button in the owner\'s chat: ' + (button.type === 'web_app' ? button.text + ' → ' + button.url : button.type || 'unknown'));
    const warning = deliveryWarning(info);
    if (warning) say(warning);
  }
  const list = projects();
  say('Projects: ' + (list.length ? list.join(', ') : 'none yet; tgapp new admin'));
  if (name) {
    const dir = projectDir(name);
    if (!fs.existsSync(dir)) die('no project ' + name);
    if (info && info.serverless_token) cloud(dir, readSecrets(), info.serverless_app, ['status']);
  }
}

const [command, ...rest] = process.argv.slice(2);
const flag = rest.indexOf('--template');
const words = rest.filter((item, index) => !item.startsWith('--') && (flag < 0 || index !== flag + 1));
const usage = 'usage: tgapp new <name> [--template admin] | check <name> | deploy <name> | status [<name>] | list';
switch (command) {
  case 'new':
    await create(words[0], flag >= 0 ? rest[flag + 1] : 'admin');
    break;
  case 'check':
    check(words[0]);
    break;
  case 'deploy':
    await deploy(words[0]);
    break;
  case 'status':
    await status(words[0]);
    break;
  case 'list':
    say(projects().join('\n') || 'no projects yet; tgapp new admin');
    break;
  case 'logs':
    die('the tgcloud CLI has no production logs. Errors an endpoint throws as EndpointError come back to the page as error.message; check the page in Telegram.', 2);
    break;
  default:
    say(usage);
    process.exit(command && command !== 'help' ? 1 : 0);
}
TGAPP_EOF
cat > "$HOME/.local/bin/tgapp" <<'HARNESS_PLUGIN_HELPER'
#!/bin/sh
export PATH="$(cat "$HOME/.harness/plugins/telegram-miniapp/node-bin" 2>/dev/null || echo "$HOME/.harness/node/bin"):$PATH"
exec node "$HOME/.harness/plugins/telegram-miniapp/tgapp.mjs" "$@"
HARNESS_PLUGIN_HELPER
chmod +x "$HOME/.local/bin/tgapp"
t="$plugin/templates/admin"
rm -rf "$t"
mkdir -p "$t/tgcloud/lib" "$t/tgcloud/endpoints" "$t/web" "$t/ui/pages"
cat > "$t/tables.json" <<'TGAPP_EOF'
{
  "tables": {
    "notes": {
      "columns": {
        "title": { "type": "text", "max": 200, "required": true },
        "body": { "type": "text", "max": 20000 }
      }
    },
    "settings": {
      "columns": {
        "key": { "type": "text", "max": 64, "required": true },
        "value": { "type": "text", "max": 4000 }
      }
    }
  }
}
TGAPP_EOF
cat > "$t/tgcloud.jsonc" <<'TGAPP_EOF'
{
  "static": { "source": "web", "spa": false }
}
TGAPP_EOF
cat > "$t/.gitignore" <<'TGAPP_EOF'
.tgcloud/
node_modules/
TGAPP_EOF
cat > "$t/tgcloud/schema.js" <<'TGAPP_EOF'
import { table, integer, text, real, boolean } from 'sdk/db';

export const t_notes = table('notes', {
  id: integer('id').primaryKey({ autoIncrement: true }),
  body: text('body'),
  title: text('title').notNull().default(''),
  updated_at: integer('updated_at').notNull().default(0)
});

export const t_settings = table('settings', {
  id: integer('id').primaryKey({ autoIncrement: true }),
  key: text('key').notNull().default(''),
  value: text('value'),
  updated_at: integer('updated_at').notNull().default(0)
});
TGAPP_EOF
cat > "$t/tgcloud/lib/spec.js" <<'TGAPP_EOF'
export const SPEC = {"tables":{"notes":{"columns":{"body":{"max":20000,"required":false,"type":"text"},"title":{"max":200,"required":true,"type":"text"}}},"settings":{"columns":{"key":{"max":64,"required":true,"type":"text"},"value":{"max":4000,"required":false,"type":"text"}}}}};
TGAPP_EOF
cat > "$t/tgcloud/lib/guard.js" <<'TGAPP_EOF'
import { EndpointError } from 'sdk';
import { OWNER_ID } from './owner.js';

const MAX_AGE = 60 * 60;
const SKEW = 60;

export function callerId(ctx) {
  const user = ctx && ctx.initData && ctx.initData.user;
  const id = user ? user.id : undefined;
  if (typeof id === 'number' && Number.isSafeInteger(id)) return id;
  if (typeof id === 'string' && /^[1-9][0-9]{0,15}$/.test(id)) return Number(id);
  return null;
}

export function signedRecently(ctx, now = Math.floor(Date.now() / 1000)) {
  const raw = ctx && ctx.initData ? ctx.initData.auth_date : undefined;
  const date = typeof raw === 'number' ? raw : typeof raw === 'string' && /^[0-9]{1,12}$/.test(raw) ? Number(raw) : NaN;
  return Number.isSafeInteger(date) && date <= now + SKEW && now - date <= MAX_AGE;
}

export function requireOwner(ctx) {
  const id = callerId(ctx);
  if (!Number.isSafeInteger(OWNER_ID) || OWNER_ID <= 0 || id !== OWNER_ID || !signedRecently(ctx)) {
    throw new EndpointError('This app is private.', { code: 'NOT_OWNER' });
  }
  return id;
}

export function field(input, name, max, optional = false) {
  const value = input ? input[name] : undefined;
  if (value === undefined && optional) return undefined;
  if (typeof value !== 'string') throw new EndpointError(name + ' must be text', { code: 'BAD_INPUT', field: name });
  const trimmed = value.trim();
  if (trimmed.length > max) throw new EndpointError(name + ' is longer than ' + max + ' characters', { code: 'TOO_LONG', field: name, max });
  return trimmed;
}
TGAPP_EOF
cat > "$t/tgcloud/lib/data.js" <<'TGAPP_EOF'
import { api } from 'sdk';
import { SPEC } from './spec.js';
import { tableOf, list } from './tables.js';

export async function loadData() {
  const names = Object.keys(SPEC.tables);
  const [me, name, description, short, commands, ...tables] = await Promise.all([
    api.getMe(),
    api.getMyName({}),
    api.getMyDescription({}),
    api.getMyShortDescription({}),
    api.getMyCommands({}),
    ...names.map((table) => list(tableOf(table), { offset: 0, limit: 50 }))
  ]);
  return {
    bot: {
      username: me.username || '',
      name: (name && name.name) || me.first_name || '',
      description: (description && description.description) || '',
      short_description: (short && short.short_description) || '',
      commands: Array.isArray(commands) ? commands.map((item) => ({ command: item.command, description: item.description })) : []
    },
    spec: SPEC,
    tables: Object.fromEntries(tables.map((result) => [result.table, result]))
  };
}
TGAPP_EOF
cat > "$t/tgcloud/lib/tables.js" <<'TGAPP_EOF'
import { db, EndpointError } from 'sdk';
import { desc, eq } from 'sdk/db';
import * as schema from '../schema.js';
import { SPEC } from './spec.js';

const PAGE = 50;
const LIMIT = 100;

export function tableOf(name) {
  if (typeof name !== 'string' || !Object.hasOwn(SPEC.tables, name)) throw new EndpointError('Unknown table', { code: 'BAD_TABLE' });
  return { name, spec: SPEC.tables[name], table: schema['t_' + name] };
}

function bad(name, what) {
  return new EndpointError(name + ' must be ' + what, { code: 'BAD_VALUE', column: name });
}

function check(name, column, value) {
  if (column.type === 'text') {
    if (typeof value !== 'string') throw bad(name, 'text');
    if (value.length > column.max) throw new EndpointError(name + ' is longer than ' + column.max + ' characters', { code: 'TOO_LONG', column: name, max: column.max });
    return value;
  }
  if (column.type === 'boolean') {
    if (typeof value !== 'boolean') throw bad(name, 'true or false');
    return value;
  }
  const whole = column.type === 'integer';
  if (typeof value !== 'number' || !Number.isFinite(value) || (whole && !Number.isSafeInteger(value))) throw bad(name, whole ? 'a whole number' : 'a number');
  if (column.min !== undefined && value < column.min) throw bad(name, 'at least ' + column.min);
  if (column.max !== undefined && value > column.max) throw bad(name, 'at most ' + column.max);
  return value;
}

export function values(target, input, partial) {
  if (!input || typeof input !== 'object' || Array.isArray(input)) throw new EndpointError('values must be an object', { code: 'BAD_INPUT' });
  for (const key of Object.keys(input)) {
    if (!Object.hasOwn(target.spec.columns, key)) throw new EndpointError('Unknown column ' + key, { code: 'BAD_COLUMN', column: key });
  }
  const result = {};
  for (const [name, column] of Object.entries(target.spec.columns)) {
    const value = input[name];
    if (value === undefined || value === null) {
      if (column.required && (!partial || value === null)) throw new EndpointError(name + ' is required', { code: 'REQUIRED', column: name });
      if (value === null) result[name] = null;
      continue;
    }
    result[name] = check(name, column, value);
  }
  result.updated_at = Math.floor(Date.now() / 1000);
  return result;
}

export function rowId(input) {
  const id = input ? input.id : undefined;
  if (!Number.isSafeInteger(id) || id <= 0) throw new EndpointError('id must be a row id', { code: 'BAD_INPUT', field: 'id' });
  return id;
}

export function page(input) {
  const offset = input && input.offset !== undefined ? input.offset : 0;
  const limit = input && input.limit !== undefined ? input.limit : PAGE;
  if (!Number.isSafeInteger(offset) || offset < 0 || !Number.isSafeInteger(limit) || limit < 1 || limit > LIMIT) {
    throw new EndpointError('offset and limit must be whole numbers, limit 1 to ' + LIMIT, { code: 'BAD_INPUT' });
  }
  return { offset, limit };
}

export async function list(target, { offset, limit }) {
  const [rows, total] = await Promise.all([
    db.select().from(target.table).orderBy(desc(target.table.id)).limit(limit).offset(offset).all(),
    db.$count(target.table)
  ]);
  return { table: target.name, rows, total, offset, limit };
}

export async function get(target, id) {
  const row = await db.select().from(target.table).where(eq(target.table.id, id)).get();
  if (!row) throw new EndpointError('No such row', { code: 'NOT_FOUND' });
  return row;
}
TGAPP_EOF
cat > "$t/tgcloud/endpoints/tableList.js" <<'TGAPP_EOF'
import { requireOwner } from '../lib/guard.js';
import { tableOf, page, list } from '../lib/tables.js';

export default async function (input, ctx) {
  requireOwner(ctx);
  return await list(tableOf(input.table), page(input));
}
TGAPP_EOF
cat > "$t/tgcloud/endpoints/tableGet.js" <<'TGAPP_EOF'
import { requireOwner } from '../lib/guard.js';
import { tableOf, rowId, get } from '../lib/tables.js';

export default async function (input, ctx) {
  requireOwner(ctx);
  return await get(tableOf(input.table), rowId(input));
}
TGAPP_EOF
cat > "$t/tgcloud/endpoints/tableInsert.js" <<'TGAPP_EOF'
import { db } from 'sdk';
import { requireOwner } from '../lib/guard.js';
import { tableOf, values } from '../lib/tables.js';

export default async function (input, ctx) {
  requireOwner(ctx);
  const target = tableOf(input.table);
  const rows = await db.insert(target.table).values(values(target, input.values, false)).returning().run();
  return rows[0];
}
TGAPP_EOF
cat > "$t/tgcloud/endpoints/tableUpdate.js" <<'TGAPP_EOF'
import { db } from 'sdk';
import { eq } from 'sdk/db';
import { requireOwner } from '../lib/guard.js';
import { tableOf, values, rowId, get } from '../lib/tables.js';

export default async function (input, ctx) {
  requireOwner(ctx);
  const target = tableOf(input.table);
  const id = rowId(input);
  await get(target, id);
  await db.update(target.table).set(values(target, input.values, true)).where(eq(target.table.id, id)).run();
  return await get(target, id);
}
TGAPP_EOF
cat > "$t/tgcloud/endpoints/tableDelete.js" <<'TGAPP_EOF'
import { db } from 'sdk';
import { eq } from 'sdk/db';
import { requireOwner } from '../lib/guard.js';
import { tableOf, rowId } from '../lib/tables.js';

export default async function (input, ctx) {
  requireOwner(ctx);
  const target = tableOf(input.table);
  const id = rowId(input);
  await db.delete(target.table).where(eq(target.table.id, id)).run();
  return { table: target.name, deleted: id };
}
TGAPP_EOF
cat > "$t/tgcloud/endpoints/app.js" <<'TGAPP_EOF'
import { requireOwner } from '../lib/guard.js';
import { loadData } from '../lib/data.js';
import { UI } from '../lib/ui.js';

export default async function (input, ctx) {
  requireOwner(ctx);
  return { css: UI.css, scripts: UI.scripts, data: await loadData() };
}
TGAPP_EOF
cat > "$t/tgcloud/endpoints/load.js" <<'TGAPP_EOF'
import { requireOwner } from '../lib/guard.js';
import { loadData } from '../lib/data.js';

export default async function (input, ctx) {
  requireOwner(ctx);
  return await loadData();
}
TGAPP_EOF
cat > "$t/tgcloud/endpoints/saveProfile.js" <<'TGAPP_EOF'
import { api } from 'sdk';
import { requireOwner, field } from '../lib/guard.js';

export default async function (input, ctx) {
  requireOwner(ctx);
  const name = field(input, 'name', 64, true);
  const description = field(input, 'description', 512, true);
  const short = field(input, 'short_description', 120, true);
  const saved = {};
  if (name !== undefined) {
    await api.setMyName({ name });
    saved.name = name;
  }
  if (description !== undefined) {
    await api.setMyDescription({ description });
    saved.description = description;
  }
  if (short !== undefined) {
    await api.setMyShortDescription({ short_description: short });
    saved.short_description = short;
  }
  return saved;
}
TGAPP_EOF
cat > "$t/tgcloud/endpoints/saveCommands.js" <<'TGAPP_EOF'
import { api, EndpointError } from 'sdk';
import { requireOwner } from '../lib/guard.js';

export default async function (input, ctx) {
  requireOwner(ctx);
  const list = input && input.commands;
  if (!Array.isArray(list) || list.length > 100) throw new EndpointError('commands must be a list of up to 100', { code: 'BAD_INPUT' });
  const commands = list.map((item, index) => {
    const command = String((item && item.command) || '').trim().replace(/^\//, '').toLowerCase();
    const description = String((item && item.description) || '').trim();
    if (!/^[a-z0-9_]{1,32}$/.test(command)) throw new EndpointError('A command is 1 to 32 letters, digits or _', { code: 'BAD_COMMAND', index });
    if (!description || description.length > 256) throw new EndpointError('/' + command + ' needs a description of up to 256 characters', { code: 'BAD_DESCRIPTION', index });
    return { command, description };
  });
  if (commands.length) await api.setMyCommands({ commands });
  else await api.deleteMyCommands({});
  return { commands };
}
TGAPP_EOF
cat > "$t/web/index.html" <<'TGAPP_EOF'
<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<meta name="color-scheme" content="light dark">
<meta http-equiv="Content-Security-Policy" content="default-src 'self'; script-src 'self' https://telegram.org blob:; style-src 'self' 'unsafe-inline'; img-src 'self' data:; connect-src 'self'; object-src 'none'; base-uri 'none'; form-action 'none'">
<meta name="referrer" content="no-referrer">
<title></title>
<style>html,body{margin:0;min-height:100%;background:var(--tg-theme-secondary-bg-color,Canvas)}</style>
<script src="https://telegram.org/js/telegram-web-app.js" defer></script>
<script src="loader.js" defer></script>
</head>
<body></body>
</html>
TGAPP_EOF
cat > "$t/web/loader.js" <<'TGAPP_EOF'
(function () {
  'use strict';
  var tg = window.Telegram && window.Telegram.WebApp;
  if (!tg || !tg.Serverless || !tg.initData) return;
  tg.ready();
  tg.expand();
  function run(ui) {
    var style = document.createElement('style');
    style.textContent = ui.css;
    document.head.appendChild(style);
    var index = 0;
    (function next() {
      if (index >= ui.scripts.length) {
        if (window.Admin && typeof window.Admin.start === 'function') window.Admin.start(ui.data);
        return;
      }
      var url = URL.createObjectURL(new Blob([ui.scripts[index++]], { type: 'text/javascript' }));
      var script = document.createElement('script');
      script.src = url;
      script.onload = function () { URL.revokeObjectURL(url); next(); };
      document.head.appendChild(script);
    })();
  }
  try {
    tg.Serverless.call('app', {}, function (error, ui) {
      if (!error && ui && typeof ui.css === 'string' && Array.isArray(ui.scripts)) run(ui);
    });
  } catch (error) {}
})();
TGAPP_EOF
cat > "$t/ui/style.css" <<'TGAPP_EOF'
:root {
  color-scheme: light dark;
  --fallback-bg: #efeff4;
  --fallback-card: #ffffff;
  --fallback-text: #000000;
  --bg: var(--tg-theme-secondary-bg-color, var(--fallback-bg));
  --card: var(--tg-theme-section-bg-color, var(--tg-theme-bg-color, var(--fallback-card)));
  --text: var(--tg-theme-text-color, var(--fallback-text));
  --hint: var(--tg-theme-hint-color, #8e8e93);
  --accent: var(--tg-theme-button-color, #2481cc);
  --accent-text: var(--tg-theme-button-text-color, #ffffff);
  --header: var(--tg-theme-section-header-text-color, var(--hint));
  --danger: var(--tg-theme-destructive-text-color, #e53935);
  --separator: var(--tg-theme-section-separator-color, rgba(128, 128, 128, 0.25));
}
@media (prefers-color-scheme: dark) {
  :root { --fallback-bg: #000000; --fallback-card: #1c1c1d; --fallback-text: #ffffff; }
}
* { box-sizing: border-box; -webkit-tap-highlight-color: transparent; }
html { background: var(--bg); }
body {
  margin: 0;
  color: var(--text);
  font: 1rem/1.35 system-ui, -apple-system, "Segoe UI", Roboto, sans-serif;
  -webkit-font-smoothing: antialiased;
  padding: var(--tg-content-safe-area-inset-top, 0px) var(--tg-content-safe-area-inset-right, 0px) calc(1.5rem + var(--tg-content-safe-area-inset-bottom, 0px) + var(--tg-safe-area-inset-bottom, 0px)) var(--tg-content-safe-area-inset-left, 0px);
}
[hidden] { display: none !important; }
:focus-visible { outline: 2px solid var(--accent); outline-offset: 2px; }
.tabs { position: sticky; top: 0; z-index: 2; display: flex; gap: 0.25rem; padding: 0.625rem 1rem; background: var(--bg); overflow-x: auto; scrollbar-width: none; }
.tabs:empty { display: none; }
.tab { flex: 0 0 auto; border-radius: 1rem; padding: 0.375rem 0.875rem; color: var(--hint); font-size: 0.9375rem; font-weight: 500; text-decoration: none; }
.tab[aria-current="page"] { background: var(--card); color: var(--text); }
main { max-width: 40rem; margin: 0 auto; padding: 0.5rem 1rem; animation: enter 120ms ease-out; }
.hero { display: flex; flex-direction: column; align-items: center; gap: 0.25rem; padding: 1rem 0 0.5rem; text-align: center; }
.avatar { width: 4.5rem; height: 4.5rem; border-radius: 50%; display: grid; place-items: center; background: var(--accent); color: var(--accent-text); font-size: 1.875rem; font-weight: 600; }
.hero-name { margin: 0.375rem 0 0; font-size: 1.25rem; font-weight: 600; }
.hero-sub { margin: 0; color: var(--hint); font-size: 0.875rem; }
.section { margin: 1.25rem 0; }
.section-title { margin: 0 1rem 0.375rem; color: var(--header); font-size: 0.8125rem; font-weight: 500; text-transform: uppercase; letter-spacing: 0.02em; }
.card { background: var(--card); border-radius: 0.75rem; overflow: hidden; }
.row { position: relative; display: flex; align-items: center; gap: 0.75rem; width: 100%; min-height: 2.875rem; padding: 0.6875rem 1rem; border: 0; background: none; color: inherit; font: inherit; text-align: left; }
.row + .row::before { content: ""; position: absolute; top: 0; left: 1rem; right: 0; border-top: 1px solid var(--separator); }
button.row { cursor: pointer; }
button.row:active { background: var(--separator); }
.row-title { flex: 1 1 auto; min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.row-title.accent { color: var(--accent); }
.row-value { flex: 0 1 50%; min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; color: var(--hint); text-align: right; }
.chevron { flex: none; width: 0.5rem; height: 0.5rem; border: solid var(--hint); border-width: 2px 2px 0 0; transform: rotate(45deg); opacity: 0.6; }
.field { flex-direction: column; align-items: stretch; gap: 0.25rem; }
.field-label { color: var(--hint); font-size: 0.8125rem; }
.input { width: 100%; border: 0; outline: 0; background: transparent; color: var(--text); font: inherit; padding: 0; resize: vertical; }
.input::placeholder { color: var(--hint); }
.hint { margin: 0.375rem 1rem 0; color: var(--hint); font-size: 0.8125rem; }
.empty { color: var(--hint); text-align: center; padding: 2rem 1rem; }
.retry { border: 0; background: none; color: var(--accent); font: inherit; cursor: pointer; padding: 0.5rem; }
.skeleton .row::after { content: ""; display: block; height: 0.75rem; width: 60%; border-radius: 0.375rem; background: var(--separator); }
.toast { position: fixed; left: 50%; bottom: calc(1.25rem + var(--tg-safe-area-inset-bottom, 0px)); transform: translateX(-50%); max-width: calc(100% - 2rem); background: var(--text); color: var(--bg); padding: 0.625rem 1rem; border-radius: 0.75rem; font-size: 0.875rem; z-index: 5; animation: enter 120ms ease-out; }
.toast.bad { background: var(--danger); color: #ffffff; }
@keyframes enter { from { opacity: 0; transform: translateY(0.25rem); } }
@media (prefers-reduced-motion: reduce) { main, .toast { animation: none; } }
TGAPP_EOF
cat > "$t/ui/app.js" <<'TGAPP_EOF'
(function () {
  'use strict';
  const tg = window.Telegram && window.Telegram.WebApp;
  const pages = [];
  const handlers = {};
  let editing = false;
  let toastTimer = 0;
  let tabs = null;
  let root = null;
  let toastNode = null;

  function el(tag, props, ...children) {
    const node = document.createElement(tag);
    for (const [key, value] of Object.entries(props || {})) {
      if (value === undefined || value === null || value === false) continue;
      if (key === 'class') node.className = value;
      else if (key === 'text') node.textContent = value;
      else if (key === 'value') node.value = value;
      else if (key.startsWith('on')) node.addEventListener(key.slice(2), value);
      else node.setAttribute(key, value === true ? '' : String(value));
    }
    for (const child of children.flat()) {
      if (child !== null && child !== undefined && child !== false) node.append(child.nodeType ? child : String(child));
    }
    return node;
  }

  function call(name, input) {
    return new Promise((resolve, reject) => {
      try {
        tg.Serverless.call(name, input || {}, (error, result) => (error ? reject(error) : resolve(result)));
      } catch (error) {
        reject(error);
      }
    });
  }

  function haptic(kind) {
    try {
      if (kind === 'select') tg.HapticFeedback.selectionChanged();
      else tg.HapticFeedback.notificationOccurred(kind);
    } catch {}
  }

  function toast(text, bad) {
    toastNode.textContent = text;
    toastNode.classList.toggle('bad', Boolean(bad));
    toastNode.hidden = false;
    clearTimeout(toastTimer);
    toastTimer = setTimeout(() => { toastNode.hidden = true; }, 2400);
  }

  function failed(error) {
    toast((error && error.message) || String(error), true);
    haptic('error');
  }

  function bind(name, text, handler, extra) {
    const button = tg && tg[name];
    if (!button) return;
    if (handlers[name]) button.offClick(handlers[name]);
    handlers[name] = null;
    if (!text) {
      button.hide();
      return;
    }
    handlers[name] = async () => {
      if (button.showProgress) button.showProgress(false);
      try {
        await handler();
      } catch (error) {
        failed(error);
      } finally {
        if (button.hideProgress) button.hideProgress();
      }
    };
    button.setParams({ text, is_visible: true, is_active: true, ...extra });
    button.onClick(handlers[name]);
  }

  function backButton(handler) {
    if (!tg || !tg.BackButton) return;
    if (handlers.back) tg.BackButton.offClick(handlers.back);
    handlers.back = handler || null;
    if (handler) {
      tg.BackButton.onClick(handler);
      tg.BackButton.show();
    } else {
      tg.BackButton.hide();
    }
  }

  function confirm(text) {
    return new Promise((resolve) => {
      try {
        tg.showConfirm(text, resolve);
      } catch {
        resolve(window.confirm(text));
      }
    });
  }

  function update(change) {
    if (change) change(Admin.data);
  }

  function section(title, rows, hint) {
    return el('section', { class: 'section' },
      title ? el('h2', { class: 'section-title', text: title }) : null,
      el('div', { class: 'card' }, rows),
      hint ? el('p', { class: 'hint', text: hint }) : null);
  }

  function row({ title, value, onclick, accent }) {
    const parts = [el('span', { class: accent ? 'row-title accent' : 'row-title', text: title })];
    if (value !== undefined) parts.push(el('span', { class: 'row-value', text: value }));
    if (!onclick) return el('div', { class: 'row' }, parts);
    if (!accent) parts.push(el('span', { class: 'chevron', 'aria-hidden': 'true' }));
    return el('button', { class: 'row', type: 'button', onclick: () => { haptic('select'); onclick(); } }, parts);
  }

  function leave() {
    editing = false;
    bind('MainButton', null);
    bind('SecondaryButton', null);
    backButton(null);
  }

  function editor({ title, fields, save, remove }) {
    editing = true;
    const inputs = fields.map((field) => {
      const props = { id: 'field-' + field.name, class: 'input', maxlength: field.max, placeholder: field.placeholder, value: field.value || '', autocapitalize: field.autocapitalize, spellcheck: field.spellcheck };
      return { field, input: field.multiline ? el('textarea', { ...props, rows: field.rows || 4 }) : el('input', props) };
    });
    const close = () => {
      leave();
      render();
    };
    root.replaceChildren(section(title, inputs.map(({ field, input }) => el('div', { class: 'row field' }, el('label', { class: 'field-label', for: input.id, text: field.label }), input)), fields.map((field) => field.hint).filter(Boolean).join(' ')));
    backButton(close);
    bind('MainButton', 'Save', async () => {
      await save(Object.fromEntries(inputs.map(({ field, input }) => [field.name, input.value])));
      haptic('success');
      close();
    });
    if (remove) {
      const color = tg && tg.themeParams && tg.themeParams.destructive_text_color;
      bind('SecondaryButton', 'Delete', async () => {
        if (!(await confirm('Delete it?'))) return;
        await remove();
        haptic('success');
        close();
      }, color ? { text_color: color, position: 'left' } : { position: 'left' });
    }
  }

  function current() {
    const id = location.hash.slice(1);
    return pages.find((page) => page.id === id) || pages[0];
  }

  function render() {
    if (editing || !Admin.data || !pages.length || !root) return;
    const page = current();
    for (const tab of tabs.children) tab.setAttribute('aria-current', tab.dataset.id === page.id ? 'page' : 'false');
    let nodes;
    try {
      nodes = [].concat(page.render(Admin.data));
    } catch (error) {
      nodes = [el('p', { class: 'empty', text: (error && error.message) || String(error) })];
    }
    root.replaceChildren(...nodes);
  }

  function refresh() {
    return call('load', {}).then((data) => {
      Admin.data = data;
      render();
    }, failed);
  }

  function page(definition) {
    if (!definition || !/^[a-z0-9-]{1,32}$/.test(definition.id || '') || typeof definition.render !== 'function') {
      throw new Error('Admin.page needs an id (a-z, 0-9, -) and a render(data) function');
    }
    pages.push({ order: 100, title: definition.id, ...definition });
  }

  function start(data) {
    if (tg) {
      try {
        tg.setHeaderColor('secondary_bg_color');
        tg.setBackgroundColor('secondary_bg_color');
        if (tg.setBottomBarColor) tg.setBottomBarColor('secondary_bg_color');
      } catch {}
    }
    Admin.data = data;
    pages.sort((a, b) => a.order - b.order);
    tabs = el('nav', { class: 'tabs', 'aria-label': 'Sections' }, pages.map((item) => el('a', { class: 'tab', href: '#' + item.id, 'data-id': item.id, text: item.title })));
    root = el('main', { id: 'page' });
    toastNode = el('div', { class: 'toast', role: 'status', 'aria-live': 'polite', hidden: true });
    document.body.replaceChildren(tabs, root, toastNode);
    window.addEventListener('hashchange', () => {
      leave();
      haptic('select');
      render();
    });
    render();
  }

  window.Admin = { page, call, el, section, row, editor, update, refresh, toast, failed, haptic, confirm, render, start, data: null };
})();
TGAPP_EOF
cat > "$t/ui/pages/profile.js" <<'TGAPP_EOF'
Admin.page({
  id: 'profile',
  title: 'Profile',
  order: 10,
  render(data) {
    const { el, section, row, editor, call, update } = Admin;
    const bot = data.bot;
    const edit = (name, label, max, multiline, hint) => () => editor({
      title: label,
      fields: [{ name, label, value: bot[name], max, multiline, hint }],
      save: async (values) => {
        const saved = await call('saveProfile', { [name]: values[name] });
        update((current) => Object.assign(current.bot, saved));
      }
    });
    return [
      el('div', { class: 'hero' },
        el('div', { class: 'avatar', 'aria-hidden': 'true', text: (bot.name || bot.username || '?').slice(0, 1).toUpperCase() }),
        el('h1', { class: 'hero-name', text: bot.name }),
        el('p', { class: 'hero-sub', text: bot.username ? '@' + bot.username : '' })),
      section(null, [
        row({ title: 'Name', value: bot.name, onclick: edit('name', 'Name', 64) }),
        row({ title: 'About', value: bot.short_description || 'Not set', onclick: edit('short_description', 'About', 120, true, 'Shown on the bot\'s profile, up to 120 characters.') }),
        row({ title: 'Description', value: bot.description ? 'Set' : 'Not set', onclick: edit('description', 'Description', 512, true, 'Shown in an empty chat with the bot, up to 512 characters.') })
      ])
    ];
  }
});
TGAPP_EOF
cat > "$t/ui/pages/commands.js" <<'TGAPP_EOF'
Admin.page({
  id: 'commands',
  title: 'Commands',
  order: 20,
  render(data) {
    const { section, row, editor, call, update } = Admin;
    const commands = data.bot.commands;
    const store = async (list) => {
      const result = await call('saveCommands', { commands: list });
      update((current) => { current.bot.commands = result.commands; });
    };
    const open = (index) => {
      const item = commands[index] || { command: '', description: '' };
      editor({
        title: index === undefined ? 'New command' : '/' + item.command,
        fields: [
          { name: 'command', label: 'Command', value: item.command, max: 33, placeholder: 'start', autocapitalize: 'off', spellcheck: 'false' },
          { name: 'description', label: 'Description', value: item.description, max: 256 }
        ],
        save: (values) => {
          const list = commands.slice();
          const next = { command: values.command.trim().replace(/^\//, '').toLowerCase(), description: values.description.trim() };
          if (index === undefined) list.push(next);
          else list[index] = next;
          return store(list);
        },
        remove: index === undefined ? null : () => store(commands.filter((_, other) => other !== index))
      });
    };
    return section('Commands', [
      ...commands.map((item, index) => row({ title: '/' + item.command, value: item.description, onclick: () => open(index) })),
      row({ title: 'Add command', accent: true, onclick: () => open() })
    ], 'The menu people see in a private chat with the bot. Dictator\'s group commands are separate.');
  }
});
TGAPP_EOF
cat > "$t/ui/pages/data.js" <<'TGAPP_EOF'
Admin.page({
  id: 'data',
  title: 'Data',
  order: 30,
  render(data) {
    const { section, row, editor, call, update } = Admin;
    const label = (name) => name.replace(/_/g, ' ');
    const titleColumn = (spec) => ['title', 'name', 'key'].find((name) => spec.columns[name]) || Object.keys(spec.columns).find((name) => spec.columns[name].type === 'text') || Object.keys(spec.columns)[0];
    const titleOf = (spec, item) => {
      const value = item[titleColumn(spec)];
      return value === null || value === undefined || value === '' ? '#' + item.id : String(value);
    };
    const shown = (value) => (value === null || value === undefined ? '' : String(value));
    const fields = (spec, item) => Object.entries(spec.columns).map(([name, column]) => ({
      name,
      label: label(name) + (column.required ? '' : ' (optional)'),
      value: item ? shown(item[name]) : '',
      max: column.type === 'text' ? column.max : 32,
      multiline: column.type === 'text' && column.max > 200,
      placeholder: column.type === 'boolean' ? 'yes or no' : column.type === 'text' ? '' : '0'
    }));
    const parse = (spec, values) => {
      const result = {};
      for (const [name, column] of Object.entries(spec.columns)) {
        const raw = values[name].trim();
        if (column.type === 'text') result[name] = raw === '' && !column.required ? null : values[name];
        else if (raw === '') result[name] = null;
        else if (column.type === 'boolean') result[name] = ['yes', 'true', '1'].includes(raw.toLowerCase());
        else result[name] = Number(raw);
      }
      return result;
    };
    const open = (name, item) => {
      const spec = data.spec.tables[name];
      editor({
        title: item ? titleOf(spec, item) : 'New in ' + label(name),
        fields: fields(spec, item),
        save: async (values) => {
          const saved = await call(item ? 'tableUpdate' : 'tableInsert', { table: name, id: item ? item.id : undefined, values: parse(spec, values) });
          update((current) => {
            const table = current.tables[name];
            table.rows = [saved, ...table.rows.filter((other) => other.id !== saved.id)];
            if (!item) table.total += 1;
          });
        },
        remove: item ? async () => {
          await call('tableDelete', { table: name, id: item.id });
          update((current) => {
            const table = current.tables[name];
            table.rows = table.rows.filter((other) => other.id !== item.id);
            table.total -= 1;
          });
        } : null
      });
    };
    return Object.keys(data.spec.tables).sort().map((name) => {
      const table = data.tables[name] || { rows: [], total: 0 };
      const spec = data.spec.tables[name];
      return section(label(name), [
        row({ title: 'Add', accent: true, onclick: () => open(name, null) }),
        ...table.rows.map((item) => row({ title: titleOf(spec, item), value: item.updated_at ? new Date(item.updated_at * 1000).toLocaleDateString() : '', onclick: () => open(name, item) }))
      ], table.total > table.rows.length ? table.total + ' rows; the newest ' + table.rows.length + ' are shown.' : null);
    });
  }
});
TGAPP_EOF
```
