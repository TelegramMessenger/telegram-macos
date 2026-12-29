# Plugin permissions

The install review explains each requested grant and shows the developer’s stated reason. Required switches start on and installation requires every required grant. Optional switches start off. An installed plugin can call `await plugin.request("messages.read")` from a foreground action to ask for a grant in its manifest. Revoking a grant ends the plugin's open sessions. The next opening uses the new grants. Disabling ends its sessions and background work while retaining its data. Removing deletes the data.

| Grant | What it allows |
| --- | --- |
| Telegram `*.read` | Read the corresponding Telegram data category through the [Telegram API](../engine/telegram-api.md). Categories are derived from the build's read and event bindings (`chats.read`, `messages.read`, `contacts.read`, `profile.read`, `stickers.read`, `stories.read`, `stars.read`, `gifts.read`, `calls.read`, `stats.read`, `themes.read`, `bots.read`, `localization.read`). |
| `messages.write` | Propose message mutations (`sendText`, `reply`, `forward`, `react`, `markRead`, `saveDraft`, `pin`, `unpin`, `scheduleMessage`, `createPoll`, `undo`). Each admitted proposal opens an app-rendered confirmation sheet showing the target and content before execution. |
| `drafts.write` | Narrow scoped grant to propose `telegram.write.saveDraft` only (never sends or deletes messages; app-confirmed). |
| `messages.markRead` | Narrow scoped grant to propose `telegram.write.markRead` only (foreground-only, app-confirmed). |
| `messages.compose` | Show Telegram's own composer under the plugin's `page` or `tab` for a chat the user picks there (`plugin.composeTo`). Telegram sends what the user types in it without a confirmation sheet, and marks that chat read while the page is in front. The plugin never sees, sets or sends the text. See [The composer](#the-composer). |
| `chats.write` | Propose chat mutations (`addToFolder`, `mute`, `unmute`, `undo`). Each admitted proposal opens an app-rendered confirmation sheet before execution. |
| `chats.mute` | Narrow scoped grant to propose foreground app-confirmed `telegram.write.mute` / `unmute`. |
| `chats.mute.scheduled` | Narrow scoped grant allowing `plugin.authorizeMuteSchedule(peerIds, startMinute, endMinute)` (host-confirmed policy sheet) that saves the chosen chats and local hours. The policy scopes foreground proposals. Each mute or unmute still needs its own approval. Revocation clears the policy. |
| `store` | Read the plugin’s account-scoped local namespace. With **Autosave local data** enabled for this plugin, a foreground batch containing only `store.set` writes skips review. The app asks for approval of the entire batch if it includes `store.remove`, `store.clear` or any other operation that requires review. Background sessions cannot write local data. Cloud sync remains a [design](cloud-store-design.md). |
| `network:<host>` | Use `await network.get(url)` for one declared HTTPS host. |
| `socket:<host>` | Keep a WebSocket (`wss`, port 443) to one declared host open while a foreground view is open, and send and receive messages on it (`socket.connect`, `socket.send`, `socket.close`). At most 4 hosts and 2 open sockets per plugin. Engine 1.9.0. See [Real-time plugins](realtime.md). |
| `links:<destination>` | Ask to open a URL at a declared destination. Each host, `telegram`, or `*` has its own switch. |
| `ui.page` | Push the plugin's own `page` into the main navigation after a user action, open `chatListMenu` entries from the Chats header compose menu (the entries are listed without it, and choosing one asks for it), and show an `emptyChat` entry while no chat is open when the user chose the plugin for it. The app draws an orange provenance badge above the page (or as a floating control on a [full-height](extension-points.md#full-height) page). |
| `ui.modal` | Present one plugin `modal` window after a user action. Only one plugin window can be open at a time. |
| `clipboard` | Write text to the clipboard on a direct foreground click or key activation. |
| `share` | Render the plugin's own view into a picture Telegram keeps (`plugin.snapshot`) and, after a click or key press, open Telegram's share sheet with that picture and a message (`plugin.share`). The user picks the chats, sees the picture, can edit the message and sends it. The plugin never gets the pixels or the chats. Engine 1.8.0. See [Sharing](#sharing). |
| `payments` | After a click or key press, open Telegram's own Stars payment sheet for an invoice link the plugin's own `bot` created (`plugin.pay`). Telegram refuses invoices of any other bot, card invoices and subscriptions; the user confirms or cancels in the sheet, and the plugin learns only `paid`, `cancelled` or `failed`. Needs a `bot`. Engine 1.9.0. See [Payments (Stars)](#payments-stars). |
| `assets.3d` | Display integrity-checked 3D models bundled with the plugin in foreground views. The installer lists this grant and its publisher reason in the risk review. |
| `audio` | Play sound effects and music (`import audio`, `.sound`, `.audio`) and bundle `.wav`, `.caf`, `.m4a` and `.aac` files under `assets/`. Bundled files are decoded in the sandboxed AudioDecodeService; revoking the grant silences the plugin. |
| `notifications` | Use `plugin.notify(text)` (action or async returning `bool`) for non-modal attributed notices and `plugin.scheduleNotification` / `cancelNotification` / `scheduledNotifications()` for up to 32 host-managed local reminders. |

`plugin.openChat` requires `chats.read` or `messages.read` and checks current chat visibility. `plugin.openURL` shows the full URL and host in an app-owned confirmation sheet. It accepts public HTTP and HTTPS URLs and Telegram links: any `tg://` link and `t.me`, `telegram.me` and `telegram.dog` links (`links:telegram`). Telegram opens them in the app the same way as a link tapped in a chat, so joining, sticker packs, invoices and bot start links show their usual screens. Links that touch sign-in or account security are refused before the sheet appears: login and OAuth codes, Passport, phone confirmation, proxies, language packs, wallet transfers, links that open a chat by numeric id (use `plugin.openChat`) and the password, two-step verification, passcode, email, phone number, sessions and log settings. A link that opens a chat also checks chat visibility before opening. `plugin.copyText` accepts up to 16 KiB of text on a direct foreground mouse or keyboard activation, at most once per second. The plugin API exposes clipboard writes only.

Telegram confirms persistent plugin data changes, chat badges, and scheduling or cancelling local reminders. It shows the requested changes in one sheet when a foreground action proposes several together. For plugin data, the sheet is skipped only when the plugin’s **Autosave local data** switch is on and every write in the batch is `store.set`; otherwise the sheet covers the whole batch. `store.set`, `store.remove` and `store.clear` accept an optional last-argument review record: `title` (up to 120 bytes), `action` (up to 80 bytes), `preview` (up to 4,000 bytes) and `confirmDelaySeconds` (1 to 10 whole seconds). When the reviews in the batch have the same `title` and `action`, Telegram uses them and joins their possibly different `preview` values with newlines, keeping the longest requested delay; when titles or actions differ, it falls back to its standard title and action while keeping the delay. During the delay the action button is disabled and counts down (“Available in Ns”), then becomes an enabled destructive button. Cancel and close remain available at all times. Immediate and scheduled notices share a per-account rate limit of one per second and a per-plugin limit of one per 30 seconds. Telegram supplies the notification heading, which starts with “Plugin ·” followed by the plugin’s name.

`chats.read` or `messages.read` allows the host to expose `peerId` in a context. `messages.read` is required for `messageId` and for `newMessage`, `messageEdit`, `messageDelete`, and `reaction` handlers; `chats.read` is required for `readState`, `typing`, and `chatListChange`; `calls.read` for `call`; `stories.read` for `storyPosted`. The app supplies active Hidden Chats visibility to the Telegram read, event, and write brokers and keeps Secret Chats outside plugin contexts. Links and command arguments come from the user's activation.

Network requests use HTTPS GET, the default HTTPS port, no redirects or cookies, and a 128 KiB UTF-8 response limit. WebSockets use `wss` on the default port, no redirects or cookies, and 64 KiB per incoming and 16 KiB per outgoing message ([limits](realtime.md#limits-and-safety)). Background handlers cannot request new permissions, open panels, use the network capability, or execute writes. Treat each host grant as permission for a plugin to send information to that host.

## The composer

A plugin with `messages.compose` can put Telegram's composer under its `page` or `tab`. It is the one way a plugin lets the user write to a chat without a confirmation sheet, because the user types the text in a field Telegram owns:

- **Telegram draws it.** By default the composer is a strip below the plugin's clipped view, like the page header above it: a circle with the first letter of the target chat's name, a rounded field with the send arrow, and a locked caption with the chat's name and "Telegram composer · <plugin> can't read it". The plugin can't draw over it, hide it, restyle it or move it, and every plugin's overlays are masked out of its area and never take clicks there.
- **Or the plugin places it.** A page or tab can put `Composer(style:, font:, size:, color:, placeholder:, accent:, height:)` anywhere in its layout (an add-on prelude component). Telegram then draws the composer in that frame instead of the strip, in its own view above the plugin's view, so no plugin view, `aboveNatives()` subtree or overlay can cover it or take its clicks. While the document has a `Composer`, shown or hidden, the strip stays hidden. The plugin controls only position, size and style:
  - `style: "glass"`: Telegram's glass capsule with a chip naming the chat and the send arrow. It needs at least 200 × 36 pt.
  - `style: "plain"`: no bezel or background, in `font: "monospaced"` or `"default"` at `size` 11–18 pt (clamped), with `color`, `placeholder` and `accent` as `#RRGGBB` (anything else, including a colour with alpha, is ignored). The chat's name is drawn by Telegram as a prompt prefix (`Avery Chen ›`) in the accent colour. Hovering the chip or the prefix shows "Telegram composer · <plugin> can't read it". Return sends or runs the command and clears the field. The prefix and the typed text share one baseline at every size. It needs at least 160 pt of width and a height of the font size plus 8 pt; the default height is the size plus 10 pt.
  - **Contrast.** Telegram samples what the plugin draws behind the frame. Text needs a 4.5:1 contrast against every sample and the placeholder and prefix 3:1; otherwise Telegram uses its own light or dark colours, and if neither is readable it draws a backdrop.
  - **Fully visible or disabled.** The composer is disabled, with Telegram's hint "Telegram's composer must be fully visible to type here", while it or an ancestor is hidden, has opacity below 1, is offset, scaled, rotated or transformed, sits in a `ScrollView`, `List` or other lazy container, is clipped by an ancestor or by the page, or is smaller than its minimum size. A send re-checks this first.
- **The plugin only picks the chat.** `plugin.composeTo(peerId, focus?)` points the composer at a chat, and `plugin.composeTo("")` hides it. It works only while the plugin handles a direct click or key press in a foreground `page` or `tab` (Return in the plugin's own text field counts), never from `on invoke`, a timer, an `await` continuation, a background handler or a panel. Secret chats, chats hidden by Hidden Chats and anything while the private space is unlocked are refused, and a chat that becomes hidden drops out of the composer. With `focus` true the composer also takes the keyboard, but only while the plugin handles a click or the user's Control+J (Telegram checks the event itself); on Return, any other key or anything else the target changes and the keyboard stays where it is, so keys the user types for the plugin never land in the composer.
- **A command line (optional).** `Composer(commandPrefix: "/")` (1–2 of `/ ! > : $ # . \`) turns the placed composer into one input for both chatting and the plugin's commands:
  - On Return, text that starts with the prefix is not sent: the page's `on composerCommand(text)` runs instead, as the user's action (so it may call `plugin.composeTo`), and the access journal records `composer.command`, not a write. Everything else is a message to the chat Telegram shows, under all the rules here. The prefix twice sends a message starting with it: `//start` sends `/start` and the plugin never sees it.
  - With no chat open the composer still shows, with `$` as its prefix; only commands are accepted.
  - While the field is empty or holds a command, `on composerInput(text)` runs on each edit and ↑, ↓ and Tab go to `on composerKey(name, text)` (call `plugin.passKey()` to leave a key to the field). Once the text is a message, the plugin gets nothing, not even a notice.
  - `plugin.setComposerText(text)` fills the field for history and completion, only with a command (never with the prefix twice or with line breaks) and only while the field is empty or holds a command, so a message being typed is never replaced. Return sends such text back to the plugin. If the user deletes the prefix and sends what they see, the 300 ms wait starts again from the moment the plugin set the text.
- **Opened from a chat.** A page or menu page opened from a chat's menu starts with the composer pointed at that chat, because the user chose it there.
- **The text stays with Telegram.** Keystrokes go to Telegram's field. The plugin has no function that reads, sets, prefills or submits it, and its own `emit` and key handlers can't reach it; keys typed in the composer never reach the plugin. Escape or Control+J in a placed composer gives the keyboard back to the plugin's first text field and runs the page's `on composerLeave()`. Each chat keeps its own draft for the page's lifetime, so text typed for one chat never follows a switch to another. After a message is sent the page's `on composerSent(peerId)` runs with the chat only.
- **The label comes first.** A send needs the target's title to have been on screen for at least 300 ms, so a plugin can't switch the chat just before the user presses Return; the composer shows "The chat just changed" and keeps the text. A placed composer also needs its frame and style to have stayed the same for 300 ms, so moving or restyling it just before Return refuses the send the same way. Sending also needs the composer's window to be key in the active app, the grant, a chat the account can write to, and 1 to 4,096 characters after trimming.
- **Rate.** At most one message every 300 ms and 10 in 10 seconds per page: a person typing never reaches it, a loop would.
- **Plain text.** The text is sent as typed, without formatting entities; Telegram's servers detect links, mentions and hashtags as for any plain message. Attachments are not supported.
- **Journal.** Every decision (sent, refused, rate-limited, failed) is recorded in the write journal as `telegram.write.sendText` under `messages.compose` with the target chat, and mirrored into the access journal. The text is never recorded.
- **Read state.** While the composer targets a chat and the page is on screen in the key window of the active app, Telegram marks that chat read up to its newest message whenever it has unread messages, as opening the chat at the bottom does (at most once a second, journaled as `composer.markRead`). The grant covers this; the plugin can't mark any other chat read without `messages.markRead` and a confirmation.

## Sharing

A plugin with `share` can let the user send a picture of its own view, with a message, to chats the user picks. It is built for game invites: a screenshot of the farm and a referral link.

```loom
import plugin
state context = [:]
state status = ""
VStack(spacing: 8) {
    Scene3D { Mesh(.plane).size([20, 1, 20]).color("#4f8a6a") }.frame(height: 320).id("field")
    Button("Invite a friend") {
        let picture = await plugin.snapshot("field")
        let sent = await plugin.share(["image": picture, "text": "Come build a farm next to mine!", "url": "https://t.me/farm_bot?start=ref_42"])
        status = sent ? "Invite sent" : ""
    }
    Text(status)
}
```

- **`await plugin.snapshot(viewId?, scale?)`** draws the plugin's own view, or only the element with `.id(viewId)`, including its `Scene3D` (ASCII scenes too), into a PNG that Telegram keeps. It returns an opaque handle such as `"snapshot-…"`, or `nil` when refused. The plugin never gets the pixels, the size or the file. Telegram's composer, text fields, switches and other native controls are left out. State set just before the call is drawn first. `scale` is 1 to 3 (the screen's by default), the long side is at most 2048 px, one snapshot a second per plugin, the 2 newest are kept per plugin (8 in all), and each expires after 5 minutes or when the plugin is updated, disabled or removed. Pages, tabs, panels, windows and other foreground views can take one; overlays and background handlers can't.
- **`await plugin.share(["image": handle, "text": …, "url": …, "peer": peerId])`** opens Telegram's share sheet with the picture shown above the caption field and the caption (`text`, then `url` on its own line) filled in. Every key is optional, but at least one of `image`, `text` and `url` is needed, and other keys are refused. `text` is at most 700 bytes without control characters except line breaks. `url` is an `https` link of at most 300 bytes. `image` must be a live handle of this plugin; `nil` or `""` means no picture. The user picks the chats, can edit or clear the caption and sends it with Telegram's own send button. Nothing is sent until then. Secret chats are not offered.
- **`peer`** opens the sheet with that chat already selected, for an invite to one contact. It is a `peerId` as `telegram.chats` and contexts give it (`"peer:0:42"`), and it counts only when the plugin holds `chats.read` or `messages.read`, the chat is not hidden by Hidden Chats or the private space, and the chat can take the message. Otherwise the sheet opens with nobody selected; a bad `peer` never fails the call. The user can still deselect it, add other chats or cancel, and the plugin still learns only `true` or `false`. Apps before this field refuse the unknown key and return `false` without a sheet, so call again without `peer` when the first call returns `false`: the second call can't open another sheet for the same click (one sheet per user action, 10 seconds after a cancel), so on newer apps it does nothing.
- **What the plugin learns.** `true` when the user sent it, `false` when they closed the sheet or the call was refused. It never learns which chats, how many, or the final caption.
- **User action.** The sheet opens only within 5 seconds of a click or key press in the plugin's view (await `plugin.snapshot` in between is fine), one sheet per user action, one sheet at a time across plugins, and not for 10 seconds after the user cancels one.
- **Journal.** `plugin.snapshot`, `plugin.share.content` and `plugin.share` (sent or not) are recorded in the access journal; the picture, caption and chats are not.
- **Review.** The grant is low risk on its own. With a Telegram read grant the review marks it moderate, because the picture or message could show private data; the user sees both before sending.

## Payments (Stars)

A plugin with `payments` can sell things for Telegram Stars: coins, items, a season pass. The plugin's own bot (the manifest's `bot`) creates each invoice, Telegram shows its own Stars payment sheet, the user pays or closes it there, and the bot's server hands out what was bought. The plugin never touches money, cards or account data and never learns the user's balance.

**The bot is the source of truth.** `plugin.pay` tells the plugin what the sheet saw, nothing more. Only the bot's `successful_payment` update proves a payment, so grant goods on the bot's server when it arrives and have the plugin ask the bot for the result. Never grant anything because `plugin.pay` returned `"paid"`.

### The flow

1. **The plugin asks its bot for an invoice**, from the click handler: `let offer = await bot.call("invoice", ["pack": "coins_100"])`. The endpoint knows the user from the init data Telegram signs (`ctx.initData.user.id`).
2. **The bot creates the invoice** with the Bot API's `createInvoiceLink`: `currency: "XTR"`, one `prices` entry in whole Stars, an empty or missing `provider_token`, and a `payload` it can check later (1–128 bytes, such as an order id). It saves the order (id, user, pack, price, `open`) before it answers with the link, `https://t.me/$…`. The price comes from the bot's own table, never from the plugin's input.
3. **The plugin opens the sheet**: `let status = await plugin.pay(offer.link)`. Telegram checks the invoice (below) and shows the sheet with the invoice's title, description, photo, price and bot. The user pays with Stars, buying more first if the balance is short, or closes the sheet.
4. **The bot answers `pre_checkout_query` within 10 seconds** with `answerPreCheckoutQuery`: `ok: true` only when `invoice_payload` names an open order of `from.id` with the same `currency` (`XTR`) and `total_amount`; otherwise `ok: false` with an `error_message` the user reads in the sheet. Without an answer in 10 seconds the payment fails.
5. **The bot gets a message with `successful_payment`** (`currency`, `total_amount`, `invoice_payload`, `telegram_payment_charge_id`). Grant the goods and mark the order paid in one step, keyed by `telegram_payment_charge_id`, so an update delivered twice never grants twice. Check that the payer (`message.from.id`) is the order's user.
6. **The plugin shows the result from the bot**: after `plugin.pay` returns, call the bot again (`bot.call("wallet")`) and draw what it says. The update usually arrives before the sheet closes; if the order is still open, the bot can answer `pending` and the plugin asks again a moment later.

**Refunds.** `refundStarPayment(user_id, telegram_payment_charge_id)` gives the Stars back; take back what the order granted in the same step. Bots that sell for Stars must handle refund and support requests under Telegram's terms for bot payments (a `/paysupport` command).

### `plugin.pay(link)`

- **`link`** is the invoice link as `createInvoiceLink` returns it, `https://t.me/$slug` (also without `https://`, and on `telegram.me` or `telegram.dog`), `https://t.me/invoice/slug` or `tg://invoice?slug=slug`: at most 256 bytes, the slug 1–128 letters, digits, `_` and `-`, no query or fragment. Anything else is refused.
- **Result**: `"paid"`, `"cancelled"` (the user closed the sheet) or `"failed"` (the payment failed, or Telegram refused the call). A sheet closed while the payment is still being sent reports `"failed"` even if it then goes through, one more reason to ask the bot. The plugin never learns why a call was refused; the access journal records each decision.
- **Only the plugin's own bot.** Before the sheet appears Telegram loads the invoice's payment form and resolves the manifest's `bot.username`, with a progress indicator, for at most 15 seconds. The sheet opens only when the invoice was issued by that bot, is in Stars (`XTR`) and is not a subscription, so a plugin can't make the user pay anybody else, and card invoices and subscriptions are refused.
- **A user action.** Only within 5 seconds of a click or key press in the plugin's view (awaiting `bot.call` in between is fine), one sheet per user action, one prompt at a time across all plugins (permission, confirmation, share and payment sheets), and not for 10 seconds after the user cancels one. Foreground pages, tabs, panels, windows and settings only; overlays and background handlers get `"failed"`.
- **Nothing is confirmed for the user.** The plugin can't reach the sheet: the user presses Telegram's own pay button. Each payment is a separate sheet.
- **Manifest.** Declare `payments` with a reason, a `bot` and `bot.call` (to fetch invoices). `payments` without a `bot` is refused, and so is a document that calls `plugin.pay` without the grant.
- **Engine 1.9.0.** The grant or a call to `plugin.pay` needs `"minimumEngineVersion": "1.9.0"`, so older apps offer **Update Telegram** instead of installing a plugin that can't take payments.
- **Review.** The install review shows "Ask you to pay @bot in Stars" with the publisher's reason and rates the grant moderate. Revoking it in Settings ends the plugin's open sessions.
- **Testing.** `loom-plugin run` and `page-shot` take `--pay paid|cancelled|failed` to answer every invoice link with that status; the install review's simulation answers `"paid"`. Test the bot side with Telegram's test environment, or with prices of 1 Star and `refundStarPayment`.

### Example

The plugin's page:

```loom
import plugin
import bot
state context = [:]
state coins = 0
state note = ""
VStack(spacing: 8) {
    Text("Coins: \(coins)")
    Button("Buy 100 coins for 50 Stars") {
        note = ""
        try {
            let offer = await bot.call("invoice", ["pack": "coins_100"])
            let status = await plugin.pay(offer.link)
            let wallet = await bot.call("wallet")
            coins = wallet.coins
            note = status == "paid" ? (wallet.pending ? "Payment received, coins on the way" : "Thanks!") : ""
        } catch err {
            note = err.message
        }
    }
    Text(note)
}
```

The bot on Telegram Serverless (`tgcloud/`), with an `orders` table (`id`, `userId`, `pack`, `stars`, `status`, `charge`) and a `wallets` table:

```js
// endpoints/invoice.js
import { api, db, EndpointError } from 'sdk'
import { orders } from '../schema.js'

const PACKS = { coins_100: { stars: 50, coins: 100, title: '100 coins' } }

export default async function (input, ctx) {
  const userId = ctx.initData.user.id
  const pack = PACKS[input.pack]
  if (!pack) throw new EndpointError('Unknown pack', { code: 'UNKNOWN_PACK' })
  const id = [...crypto.getRandomValues(new Uint8Array(12))].map(b => b.toString(16).padStart(2, '0')).join('')
  await db.insert(orders).values({ id, userId, pack: input.pack, stars: pack.stars, status: 'open' }).run()
  const link = await api.createInvoiceLink({
    title: pack.title, description: 'Coins for Terminal Farm', payload: id,
    currency: 'XTR', prices: [{ label: pack.title, amount: pack.stars }],
  })
  return { link }
}

// handlers/pre_checkout_query.js
import { api, db } from 'sdk'
import { eq } from 'sdk/db'
import { orders } from '../schema.js'

export default async function (query) {
  const order = await db.select().from(orders).where(eq(orders.id, query.invoice_payload)).get()
  const ok = order && order.status === 'open' && order.userId === query.from.id &&
    query.currency === 'XTR' && query.total_amount === order.stars
  await api.answerPreCheckoutQuery(ok
    ? { pre_checkout_query_id: query.id, ok: true }
    : { pre_checkout_query_id: query.id, ok: false, error_message: 'This order has expired. Try again in the game.' })
}

// handlers/message.js (the successful_payment part)
import { db } from 'sdk'
import { and, eq } from 'sdk/db'
import { orders } from '../schema.js'
import { grantPack } from '../lib/wallet.js'

export default async function (message) {
  const paid = message.successful_payment
  if (!paid || paid.currency !== 'XTR') return
  const [claimed] = await db.update(orders)
    .set({ status: 'paid', charge: paid.telegram_payment_charge_id })
    .where(and(eq(orders.id, paid.invoice_payload), eq(orders.status, 'open'),
               eq(orders.userId, message.from.id), eq(orders.stars, paid.total_amount)))
    .returning()
  if (claimed) await grantPack(claimed.userId, claimed.pack)
}
```

The conditional update claims each order once, so a repeated `successful_payment` grants nothing. The `wallet` endpoint returns the user's coins and `pending: true` while one of their orders is still `open` a short while after it was created.

## Keys

Every foreground plugin view except overlays routes keys to the document while one of its own views has the keyboard: `on key(name, modifiers)` gets the arrows, Escape, Return, Space, Delete, page keys, Tab and the Control and Command letter and digit shortcuts that no menu item took (`("l", ["ctrl"])`), and `on fieldKey(name, id, send, modifiers)` gets Up, Down, Tab, Escape, the page keys and those shortcuts typed into the plugin's own text fields. Characters, editing keys, copy and paste stay with the field. Call `plugin.passKey()` for every key the handler doesn't use. A routed key press is a direct user action, like a click, while its handler runs. Shortcuts the app's window handles first never arrive, keys typed into Telegram's composer, secret fields, other windows or the rest of the app never reach a plugin, and there is no global key monitoring. See the [input topic](../../../packages/Loom/Sources/LoomCompiler/Docs/input.md#keys) (`loom docs input`) and the [Terminal example](terminal.md).

## Writes

Every Telegram write (`telegram.write.*`) requires all of:
1. A declared and granted write permission that covers the operation.
2. An active foreground plugin session (never background, never while Hidden Chats private space is unlocked, never targeting hidden or secret chats).
3. Admin rights for `pin` and `unpin`.
4. Explicit user approval in the app-rendered `plugin.writeConfirm` sheet (`trust: .app`), which shows the exact preview text, target chat, permission, and undoability. Approval mints a single-use host receipt bound to the proposal's structural digest; a plugin cannot auto-confirm or forge a receipt.
5. Per-plugin rate limits (including a cooldown after cancellation). All decisions (executed, cancelled, denied, rate-limited, failed, undone) are recorded in the write journal and mirrored into the plugin access journal. Undoable writes return a single-use `undoToken` valid for 5 minutes (reversing via `telegram.write.undo` also requires confirmation).

The journal keeps the latest 100 observations per plugin. Each observation records the operation, grant, time and grant decision. Repeated identical calls within one second coalesce. Journals store capability names and decisions, avoiding message text, peer IDs, store contents and full request URLs. An **Allowed** entry means the permission check passed. Error handling and data availability still apply to the operation.

A signed update requires a newer version from the same verified signer. Review the permissions for that version and choose each grant again.

The app checks the current write grant and chat visibility again on approval. Changing either while the sheet is open cancels the proposal. The app currently declines forwarding because the host cannot guarantee that the content shown will still match the messages Telegram forwards.
