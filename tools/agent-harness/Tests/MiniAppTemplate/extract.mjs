import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

export const recipe = new URL('../../plugins/telegram-miniapp.md', import.meta.url);

export function extract(home) {
  const text = fs.readFileSync(recipe, 'utf8');
  const plugin = path.join(home, '.harness', 'plugins', 'telegram-miniapp');
  const variables = { '$t': path.join(plugin, 'templates', 'admin'), '$plugin': plugin, '$HOME': home };
  const files = {};
  for (const match of text.matchAll(/^cat > "([^"]+)" <<'(TGAPP_EOF|HARNESS_PLUGIN_HELPER)'\n([\s\S]*?)\n\2$/gm)) {
    const target = match[1].replace(/^\$(t|plugin|HOME)/, (name) => variables[name]);
    fs.mkdirSync(path.dirname(target), { recursive: true });
    fs.writeFileSync(target, match[3] + '\n');
    files[path.relative(home, target)] = match[3] + '\n';
  }
  return { plugin, template: path.join(plugin, 'templates', 'admin'), files };
}

export function temporaryHome(label) {
  return fs.mkdtempSync(path.join(os.tmpdir(), 'tgapp-' + label + '-'));
}
