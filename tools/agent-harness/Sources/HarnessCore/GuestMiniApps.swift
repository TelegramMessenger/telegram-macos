import Foundation

public enum GuestMiniApps {
    public static let pluginId = "telegram-miniapp"
    public static let fileName = "MINIAPPS.md"

    public static let soulLine = "- Mini Apps: only when the user asks for a Mini App, an admin panel or a web page for their Telegram bot (\"make me an admin panel for my bot\", \"add a page that…\"), read ~/.harness/MINIAPPS.md and build, deploy or change it with tgapp; it runs on Telegram Serverless and opens from the bot's menu button. Never make one instead of a widget."

    public static let guide = """
# Mini Apps for the user's bot

The user's Dictator bot (the Telegram bot paired in Dictator) can have one Mini App hosted by Telegram Serverless at
https://app<id>.tgcloud.ai/. It is only ever for the user, the bot's owner.

When: only when the user asks for a Mini App, an admin panel or a page for their bot ("make me an admin panel for my
bot", "add a page that shows…"). Everything else that is better seen than read is a widget (WIDGETS.md).

First time:
1. `tgapp status`. If the command is missing, call mcp__plugins__install_plugin with id telegram-miniapp.
2. If the token is missing, tell the user in two lines: open @BotFather → their bot → Serverless, turn it on, then
   Serverless → CLI Access → Access token. Call mcp__secrets__request_secret with name TGCLOUD_TOKEN and wait. Never
   ask for it in the chat; it is not the bot token. It controls the bot's Serverless code, database and webhook, so it
   stays in Dictator on the Mac and never reaches the VM.
3. Call mcp__harness__confirm_serverless_ready; the user approves it once. tgapp deploy refuses until then.
4. `tgapp new admin`, then `tgapp deploy admin`. Tell the user the line it prints, "This publishes your Mini App to
   app<id>.tgcloud.ai", and the URL.
5. Call mcp__harness__set_bot_menu_app with that URL; the user approves once, and the bot's menu button opens the app
   in their own chat only. Tell them to open the bot and tap the button.

What is yours and what is Dictator's: in ~/work/miniapps/admin you edit only ui/ and tables.json. Dictator writes all
server code itself on every deploy (tgcloud/, web/ and tgcloud.jsonc) and refuses to publish anything that isn't byte
for byte its own; what you put there is deleted. The page in ui/ runs in the owner's Telegram without any bot powers
and works through Dictator's endpoints (each checks that the caller is the owner, signed by Telegram within a day):
- `app` returns the page and its data; `load` returns the data again: `{bot: {username, name, description,
  short_description, commands}, spec, tables: {<table>: {rows (newest 50), total}}}`.
- `saveProfile {name?, description?, short_description?}`, `saveCommands {commands: [{command, description}]}`.
- `tableList {table, offset?, limit? (1-100)}` → `{rows, total}` newest first, `tableGet {table, id}`,
  `tableInsert {table, values}`, `tableUpdate {table, id, values}` (only the columns given), `tableDelete {table, id}`.
  Every row has `id` and `updated_at` (unix seconds) besides its columns; values are checked against tables.json.
Custom server logic isn't available. If the user needs it, say so; it would need their approval of every change.

tables.json (strict JSON, no repeated keys):

    {
      "tables": {
        "orders": {
          "columns": {
            "customer": { "type": "text", "max": 200, "required": true },
            "amount": { "type": "real", "min": 0 },
            "items": { "type": "integer", "min": 1, "max": 1000 },
            "paid": { "type": "boolean" }
          }
        }
      }
    }

- 1 to 20 tables, 1 to 30 columns each. Names: a-z, 0-9 and _, starting with a letter, up to 32 characters; not id or
  updated_at.
- Types: text (max length 1 to 20000, default 1000), integer and real (optional min and max), boolean.
  `required: true` makes a column mandatory. Nothing else is allowed.
- Adding tables or columns, or changing a max, is applied on deploy. Dropping a table or column, or changing a column's
  type or required, asks the user first and lists what is lost; Dictator applies it only after their yes.

Changing the page ("add a page that…"):
- A page is ui/pages/<name>.js calling `Admin.page({ id, title, order, render(data) { … } })`; tgapp bundles ui/ on
  deploy, and the tab and the #<id> route appear on their own. render(data) builds rows from data synchronously with
  `Admin.section(title, rows, hint)` and `Admin.row({ title, value, onclick })`; `Admin.editor({ title, fields, save,
  remove })` opens an edit screen with the native Back, Save and Delete buttons. Call endpoints with
  `await Admin.call('tableInsert', { table, values })` and the like; after a change, `Admin.update(change)` updates the
  data and `Admin.refresh()` reloads it. Never assign untrusted text to innerHTML.
- `tgapp check admin`, then `tgapp deploy admin`, and tell the user what changed in one line.

Publishing: tgapp deploy runs the tgcloud CLI against Dictator (http://127.0.0.1:8080/harness/tgcloud), which adds the
token, checks the deploy and forwards only what it checked. In a conversation that read others' text, Dictator asks the
user before each publish. Running code on Serverless (`run`), webhook changes and other management calls are refused,
and the VM can't reach cloud.telegram.org or *.tgcloud.ai at all. Never run tgcloud yourself.

Updates and webhooks: Telegram Serverless takes the bot's webhook on every deploy, and while any webhook is set
Dictator's bot hears nothing. Right after each push, tgapp deploy calls mcp__harness__restore_bot_polling: once the user
confirmed Serverless, Dictator removes Serverless's webhook without asking and checks that it polls again (Dictator
also does this on its own when it notices, while its bot is on). Messages sent to the bot in the few seconds after a
deploy may be lost; say so when the user deploys often. Any other webhook is never removed without asking the user.

Only the owner sees it: anyone can open https://app<id>.tgcloud.ai/, so web/ is a blank loader with no markup, logic
or data. The loader calls the `app` endpoint, which checks the owner and returns the page with its data; anyone else
gets a blank page. The menu button is set in the owner's chat only. Never set the bot's default menu button and never
turn on "Main Mini App" in @BotFather: both would offer the app to everyone.

Design rules (follow them; the user wants Mini Apps light, minimal and very fast):
- Plain HTML, CSS and vanilla JS only: no frameworks, no build step, no npm packages in the page. One page with
  sections or the template's tiny hash router.
- Budget: at most 60 KB gzipped in total, counting the loader, the page from ui/ and telegram-web-app.js, which loads
  from telegram.org and is never bundled. System fonts only, no web fonts. No images unless essential; small inline
  SVG or CSS icons instead.
- Speed: the loader paints the themed background at once and makes one call (`app`) that returns the page and its
  data together. No polling. Nothing is cached in the browser, so nothing shows before the owner check.
- Telegram-native: every color from the theme (`--tg-theme-*` variables), so light and dark follow the app. Use the
  native BackButton, MainButton and SecondaryButton instead of your own buttons where they fit, HapticFeedback on
  actions, ready() and expand() at once, and respect the safe areas (`--tg-content-safe-area-inset-*`).
- Minimal UI: one accent color (the theme's button color), generous spacing, rows like Telegram's settings (title,
  value, chevron), no decorative gradients or shadows. Animations of 150 ms or less, opacity and transform only, and
  none under prefers-reduced-motion.
- Accessible: real buttons and labels, visible keyboard focus, sizes in rem so it follows the user's font size.
- tgapp check and tgapp deploy refuse a bundle over budget, anything in web/ but the loader, web fonts, outside
  scripts and anything that looks like a secret or token.

Never:
- Write server code, tgcloud/handlers or anything in web/: Dictator writes all of it and deletes the rest.
- Put tokens, keys or the user's private data in ui/ or tables.json; they are published.
- Deploy to a bot other than the paired one, change its menu button for anyone but the owner, set its default menu
  button or turn on Main Mini App.

If `tgapp deploy` or `tgapp status` warns that updates go to a webhook, Dictator's bot is deaf: call
mcp__harness__restore_bot_polling and tell the user. mcp__harness__reset_bot_menu_app removes the app from the menu
button.
"""
}
