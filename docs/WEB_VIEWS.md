# Web views

`Platform.current.webViews` opens web pages for Mini Apps, games and sites. The engine reports what a page does and carries out the answer. Every rule about senders, addresses, permissions and tabs stays in the Swift of the feature.

| Part | File |
| --- | --- |
| Contract | [PlatformWebView.swift](../packages/PlatformServices/Sources/PlatformServices/PlatformWebView.swift), [PlatformReply.swift](../packages/PlatformServices/Sources/PlatformServices/PlatformReply.swift) |
| macOS engine | [MacWebView.swift](../packages/PlatformMac/Sources/PlatformMac/MacWebView.swift) |
| Windows engine | [WindowsWebView.swift](../packages/PlatformServices/Sources/PlatformWindows/WindowsWebView.swift), the rules over [WindowsWebHost](../packages/PlatformServices/Sources/PlatformWindows/WindowsWebHost.swift), which the program supplies with a WebView2 control |
| Linux engine | [LinuxWebView.swift](../packages/PlatformServices/Sources/PlatformLinux/LinuxWebView.swift), the rules over [LinuxWebHost](../packages/PlatformServices/Sources/PlatformLinux/LinuxWebHost.swift), which the program supplies with a WebKitGTK page |
| Headless engine for tests | [HeadlessWebView.swift](../packages/PlatformServices/Sources/PlatformServices/HeadlessWebView.swift), installed with `Platform.headless(webViews:)` |

## Use one in a feature

- `webViews` is `nil` on a platform without an engine. Show the page's error then. A view without a `host` shows nothing either: show the error when its load fails.
- While `LockdownMode.blocksWebPages` is true, Lockdown keeps every page of this engine closed. Name Lockdown as the reason then, not the plain error.
- Choose the store when you create the `PlatformWebViewSetup`, then pass the setup to `LockdownMode.applyWebLockdown(to:)`. Lockdown can only make the store private.
- Call the view on the main thread. Every `PlatformWebEvent` arrives there, in the closure you pass to `makeView`.
- Answer a question through its `PlatformReply`, once and from any thread. Dropping the reply refuses a navigation, closes an alert, answers a confirm with no, chooses no files and leaves a camera request to the engine's own question.
- A message carries only the text fields of the record the page sent, whether the main frame sent it, and that frame's security origin.
- `url` is the address being loaded, otherwise the shown one.
- A download ends with `.failed(.interrupted)`. A second window is never made: it arrives as `.newWindow`, sometimes with an empty address. `.window` can repeat what it last gave, `nil` too.
- `canFind` is false where the engine has no search, as before macOS 11.
- `Platform.current.paymentPage(_:)` shows a payment form in such a view on every platform with an engine; macOS keeps its own. It is `nil` when the engine can't show the page, as in Lockdown on Windows.
- `Platform.current.webEmbed(_:)` shows the page embedded in an article in such a view on every platform with an engine; macOS keeps its own. Keep the returned page as long as its host is shown: dropping it closes the view. It is `nil` when the engine can't show the page, as in Lockdown on Windows.
- `close()` ends all events and every load. A script, call or search that already runs may still answer once, or never. Dropping the view without `close()` ends the events only: the page runs until its native view is gone.

## Write an engine

Where an engine can't tell something, it reports the stricter reading:

| Unknown | Report |
| --- | --- |
| The frame that sent a message | not the main frame, and no origin |
| The frame that navigates | the main frame |
| The frame a navigation goes to | the main frame |
| Whether the user clicked a link | a link, when the user started a new document |

- `load` returns its `PlatformWebLoad` before `.decide` arrives. `.redirected` and `.committed` of this load bring the same object, a link, a reload or the history another one. Keep it alive until the load ends.
- With `isLockedDown`, switch on the strictest mode the engine has, such as Lockdown Mode in WebKit. An engine without one returns `false` from `opensLockedDownPages`, gives such a view no `host`, answers every load with `.failed(.other, isCommitted: false)` and loads nothing.
- Send `referrer` of a request as its `Referer` header.
- With `scrollsVertically` off, leave a wheel that moves only up or down to what is around the page. An engine whose page takes the wheel itself may ignore it, as WebView2 does.
- Without separate stores, `.profile` uses the shared one. A private store never becomes a permanent one: an engine without private mode answers every load with `.failed(.other, isCommitted: false)` and loads nothing.

### Order of events

Measured with WebKit on macOS 27.2. `MacWebViewTests` keeps this table, except for the redirects: its pages come from a scheme handler, which can't redirect.

| What happens | Events |
| --- | --- |
| `load` | `address`, `decide`, `started`, `committed`, `finished` |
| A clicked link | `decide` while `url` is still the old address, then `address`, `started`, … |
| Back, forward or a history item | like `load` |
| `reload` | `decide`, `started`, `committed`, `finished` |
| A redirect | `address` of the next hop, `decide`, `redirected` |
| A refused first hop | the old `address` |
| A refused redirect, a download | the old `address`, `failed(.interrupted)` |
| `stopLoading` after `started` | the old `address`, `failed(.cancelled)` |
| A second `load` after `started` | the new `address`, `failed(.cancelled)` for the first, then like `load` |
| A page that changes its own address | `address` |
| A new part after `#` | `decide`, `address` |

- Only `address` and `progress` arrive while `load` still runs.
- The old `title` is emptied and `canGoBack` changes before `committed`. The new title can come before or after `finished`.
- `committed` comes before the first message of the new page, `resized` after the page knows its size.
- `HeadlessWebView.serve` plays a load, a reload and a link with redirects, refusals and failures in this order. It has no history, second load or stop.

### Windows

`WindowsWebViews` turns what a `WindowsWebHost` reports into the order above. Where WebView2 can't do the same:

- WebView2 needs the answer to a navigation at once. When the feature answers later, the navigation is refused and started again after a yes. A sent form can't be repeated, so a late yes refuses it. A late yes to a reload or a history item makes a new entry. Frames and new windows need the answer at once.
- A new part after `#` brings `address` only.
- WebView2 can't tell who started a load, so a load is recognised by its address. A page that starts the same address first is taken for it.
- A script reaches the app through `window.webkit.messageHandlers`, as on macOS. The page can't reach the channel below it. The origin is given only when the script and WebView2 name the same one, so a sandboxed page has none.
- `chooseFiles` never comes: WebView2 shows its own file dialog. `prompt()` is refused.
- `prefersCache` and `timeout` have no effect.
- Lockdown has no equal in WebView2, so a locked down view loads nothing.

The host opens a private store in InPrivate mode or returns no page. It sends `address` for changes inside a document and `committed` when the content of a new one starts.

### Linux

`LinuxWebViews` turns what a `LinuxWebHost` reports into the order above. The signals were measured with WebKitGTK 2.52.6. It mostly follows the table by itself, late answers included. The rest:

- WebKitGTK doesn't tell which frame sent a message, so the host asks a script the page can't reach (see below). The origin of the main frame is given only when it is the origin of the shown page, so a sandboxed page has none.
- A question doesn't tell which frame goes to the address, so it is reported as the main frame.
- `stopLoading`, a new load, a reload and a history item refuse the questions that are still open. Without that a late yes undoes a reload.
- WebKitGTK reports addresses in their normal form: `https://A.test?x=1` comes back as `https://a.test/?x=1`. A load is recognised by that form, and once it starts, `url` follows the page.
- `window.open` asks no question. It arrives as `.newWindow`.
- WebKitGTK has no question of its own for the camera, so `.ask` refuses. `chooseFiles` never offers folders.
- `timeout` has no effect.
- Lockdown has no equal in WebKitGTK, so a locked down view loads nothing.

The host:

- holds its client weakly, or the view never closes its page.
- registers the message handler in a script world of its own, never in the world of the page or of `call`. A script in that world, in every frame, passes on the text the page sends as a `CustomEvent` and adds `window === window.top` and `self.origin`. A frame of another origin can't send an event to the main frame. A frame of the same origin can act as the main frame, as it can on macOS.
- answers every policy decision, also a late one: WebKitGTK takes a dropped decision for a yes.
- refuses a file that the page can't show, which ends the load with `.failed(.interrupted)`. WebKitGTK would show an empty page.
- sends `address` when the address of the view changes, before the `load` or `failed` that belongs to it.
- opens a private store in an ephemeral session, or returns no page.
- sends `window` when the view enters or leaves a window: Mini Apps, games and sites take the Escape key there.
- gives the same object for the same history item every time, and sends `history` when the lists change.
