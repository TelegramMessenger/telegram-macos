# Cross-platform tasks

Pick an **open** task and comment on its issue to get assigned. Once assigned, start a topic branch from `loom` and send a pull request to `loom` that links the issue. Follow the [contributor guide](../CONTRIBUTING.md) for setup and checks. While a link says TBD, the issue is awaiting publication.

The people who contribute the most will be thanked by name in the app's About screen.

S covers a focused change, M spans a few related types and L needs integration and failure-path tests. A **taken** task already has a contributor. Three areas are **in progress by maintainers** and outside these tasks. Leave the platform host type replacing `NSView` in signatures, screen factories and hooks, and `*ModalController` functions to them.

**Before claiming a task:** Check the linked issue and its pull requests. The status column can lag behind what has landed in `loom`.

Examples of implementations merged into `loom`: 01 ([#666](https://github.com/TelegramMessenger/telegram-macos/pull/666)), 05 ([#792](https://github.com/TelegramMessenger/telegram-macos/pull/792)), 07 ([#785](https://github.com/TelegramMessenger/telegram-macos/pull/785)), 13 ([#663](https://github.com/TelegramMessenger/telegram-macos/pull/663)), 14 ([#664](https://github.com/TelegramMessenger/telegram-macos/pull/664)).

A merge does not imply that the issue is closed or that every acceptance check was run. For task 07, the PR did not report testing a click after a real display change or comparing the restored position after reopening.

| ID | Title | Area | Size | Status | Issue |
| --- | --- | --- | --- | --- | --- |
| 01 | [Parse color literals without NSColor](#task-01) | Theme colors | S | open | [#623](https://github.com/TelegramMessenger/telegram-macos/issues/623) |
| 02 | [Make chat span recoloring preserve portable text data](#task-02) | Chat text | M | open | [#624](https://github.com/TelegramMessenger/telegram-macos/issues/624) |
| 03 | [Resolve Instant Page font traits independently of the system font](#task-03) | Instant Page | M | open | [#625](https://github.com/TelegramMessenger/telegram-macos/issues/625) |
| 04 | [Choose rich editor button styles without native colors](#task-04) | Rich text editor | S | open | [#626](https://github.com/TelegramMessenger/telegram-macos/issues/626) |
| 05 | [Make Settings search key routing testable without a field editor](#task-05) | Settings | S | open | [#627](https://github.com/TelegramMessenger/telegram-macos/issues/627) |
| 06 | [Drive push-to-talk with normalized key transitions](#task-06) | Group calls | M | open | [#628](https://github.com/TelegramMessenger/telegram-macos/issues/628) |
| 07 | [Separate floating assistant placement from window operations](#task-07) | Assistant window | M | open | [#629](https://github.com/TelegramMessenger/telegram-macos/issues/629) |
| 08 | [Compute capture exclusion regions independently of NSWindow](#task-08) | Screen capture | M | open | [#630](https://github.com/TelegramMessenger/telegram-macos/issues/630) |
| 09 | [Defer notification image conversion until platform delivery](#task-09) | Notifications | M | open | [#631](https://github.com/TelegramMessenger/telegram-macos/issues/631) |
| 10 | [Compute QR module geometry without a drawing context](#task-10) | QR codes | M | open | [#632](https://github.com/TelegramMessenger/telegram-macos/issues/632) |
| 11 | [Describe gift background layers independently of CoreGraphics](#task-11) | Gifts | M | open | [#633](https://github.com/TelegramMessenger/telegram-macos/issues/633) |
| 12 | [Make image editor blur selection independent of CGImage](#task-12) | Image editor | M | open | [#634](https://github.com/TelegramMessenger/telegram-macos/issues/634) |
| 13 | [Calculate video scrubber timestamps without CoreMedia](#task-13) | Video editor | S | open | [#635](https://github.com/TelegramMessenger/telegram-macos/issues/635) |
| 14 | [Make avatar export frame selection portable](#task-14) | Avatar editor | S | open | [#636](https://github.com/TelegramMessenger/telegram-macos/issues/636) |
| 15 | [Describe incoming call video planes independently of Metal](#task-15) | Call video | L | open | [#637](https://github.com/TelegramMessenger/telegram-macos/issues/637) |
| 16 | [Separate confirmation particle simulation from Metal encoding](#task-16) | Animation | M | open | [#638](https://github.com/TelegramMessenger/telegram-macos/issues/638) |
| 17 | [Make audio decode request accounting independent of XPC](#task-17) | Audio decoding | L | open | [#639](https://github.com/TelegramMessenger/telegram-macos/issues/639) |
| 18 | [Test Loom compiler reconnection without a running XPC service](#task-18) | Loom compiler | L | open | [#640](https://github.com/TelegramMessenger/telegram-macos/issues/640) |
| 19 | [Normalize native field edits for Loom input policy](#task-19) | Text input | M | open | [#641](https://github.com/TelegramMessenger/telegram-macos/issues/641) |
| 20 | [Model phone sign-in editing without NSTextView](#task-20) | Sign-in | M | open | [#642](https://github.com/TelegramMessenger/telegram-macos/issues/642) |

<a id="task-01"></a>

## 01. Parse color literals without NSColor

The hex parser lives in an NSColor extension. Importing a serialized theme should yield portable channel values before any native color is constructed.

**Files** [`packages/Strings/Sources/Colors/Colors.swift`](../packages/Strings/Sources/Colors/Colors.swift)

**Acceptance criteria**

- [ ] Use an existing portable color value or channel representation for parsing. Keep the macOS conversion at the edge.
- [ ] Characterize current supported lengths, casing, alpha ordering and malformed input with table tests. Verify results without NSColor.
- [ ] Check that existing macOS callers render identical colors, including transparent values.

<a id="task-02"></a>

## 02. Make chat span recoloring preserve portable text data

ChatTextSpans combines LoomParsedSpans, links and emoji with NSFont and NSColor. Recoloring should preserve text semantics independently of the native text renderer.

**Files** [`packages/ChatModeTypes/Sources/ChatModeTypes/MessageTextUtils/ChatTextSpans.swift`](../packages/ChatModeTypes/Sources/ChatModeTypes/MessageTextUtils/ChatTextSpans.swift), [`packages/ChatModeTypes/Sources/ChatModeTypes/MessageTextUtils/ChatTextComposer.swift`](../packages/ChatModeTypes/Sources/ChatModeTypes/MessageTextUtils/ChatTextComposer.swift)

**Acceptance criteria**

- [ ] Perform recoloring using Loom color and style values. Leave font resolution to the existing text backend.
- [ ] Test nested formatting, a link, an emoji with spoken text and right-to-left text. Assert marks, ranges and link targets survive each change.
- [ ] Compare a selected and unselected chat message in both themes. Reduce the native color dependencies in the span transformation.

<a id="task-03"></a>

## 03. Resolve Instant Page font traits independently of the system font

The Instant Page style stack combines nested bold, italic, fixed-width and serif choices with NSFont lookup. A second renderer needs the same trait precedence.

**Files** [`packages/InstantPageRendering/Sources/InstantPageRendering/InstantPageTextStyleStack.swift`](../packages/InstantPageRendering/Sources/InstantPageRendering/InstantPageTextStyleStack.swift), [`packages/InstantPageRendering/Sources/InstantPageRendering/InstantPageTheme.swift`](../packages/InstantPageRendering/Sources/InstantPageRendering/InstantPageTheme.swift)

**Acceptance criteria**

- [ ] Make push, pop and trait resolution produce an AppKit-free style value. Keep macOS font lookup in one conversion step.
- [ ] Use table tests for nested emphasis, fixed-width text, superscript and popping back to the prior size and weight.
- [ ] Compare line breaks and baselines in a mixed-style article at two text sizes.

<a id="task-04"></a>

## 04. Choose rich editor button styles without native colors

EditorAppearance.resolvedButtonColors chooses fills and labels for neutral, primary, danger and success buttons. Those rules can be tested without building a native editor.

**Files** [`packages/RichTextEditorViews/Sources/RichTextEditorViews/EditorAppearance.swift`](../packages/RichTextEditorViews/Sources/RichTextEditorViews/EditorAppearance.swift)

**Acceptance criteria**

- [ ] Express selection in terms of semantic palette roles or existing portable values, including the fallback for missing optional colors.
- [ ] Cover enabled, disabled, link and block cases with table tests. Verify current defaults in day and night modes.
- [ ] Keep the final NSColor conversion inside the macOS drawing boundary and avoid duplicating the decision tree.

<a id="task-05"></a>

## 05. Make Settings search key routing testable without a field editor

The Settings search handler checks the active NSTextView before deciding whether Escape or an arrow should be handled. Focus changes can leave old callbacks installed.

**Files** [`packages/SettingsUI/Sources/SettingsUI/SettingsSearchKeyboard.swift`](../packages/SettingsUI/Sources/SettingsUI/SettingsSearchKeyboard.swift)

**Acceptance criteria**

- [ ] Represent the decision using focus state and a portable key action. Keep responder inspection and registration at the platform boundary.
- [ ] Test Escape dismissing once, horizontal arrows reaching the focused editor and all three keys being rejected after focus moves.
- [ ] Reactivate the same input and then switch inputs. Confirm no duplicate handlers and no stale dismissal after deactivation.

<a id="task-06"></a>

## 06. Drive push-to-talk with normalized key transitions

KeyboardGlobalHandler reads NSEvent to decide when a push-to-talk binding starts and stops. Key repeat and focus loss must never leave the microphone held open.

**Files** [`packages/GroupCallScreenUI/Sources/GroupCallScreenUI/PushToTalk/PushToTalk.swift`](../packages/GroupCallScreenUI/Sources/GroupCallScreenUI/PushToTalk/PushToTalk.swift)

**Acceptance criteria**

- [ ] Translate key, modifier and mouse changes into portable transitions at the input boundary. Keep platform permission checks in the platform implementation.
- [ ] Test down, repeat, unrelated key release, binding change, lost focus and explicit listener removal. Verify exactly one release per hold.
- [ ] Verify both toggle and hold behavior locally with the input permission allowed and denied.

<a id="task-07"></a>

## 07. Separate floating assistant placement from window operations

The floating assistant computes overlay placement and translates coordinates while managing an NSWindow. Display geometry is enough to test placement.

**Files** [`packages/AIAssistantUI/Sources/AIAssistantUI/AIFloatingAssistant.swift`](../packages/AIAssistantUI/Sources/AIAssistantUI/AIFloatingAssistant.swift)

**Acceptance criteria**

- [ ] Compute placement from portable screen bounds, visible area and saved position without a live window. Leave window mutation in the macOS adapter.
- [ ] Test a secondary display with negative coordinates, a disconnected display and a changed visible area. Confirm the overlay remains reachable.
- [ ] Verify pointer hit testing after a display change and compare the restored location after reopening.

<a id="task-08"></a>

## 08. Compute capture exclusion regions independently of NSWindow

The capture exclusion manager tracks weak view references, observes frame changes and combines rectangles per window. Combining regions should be independent of AppKit observation.

**Files** [`packages/ChatHeaderPanels/Sources/ChatHeaderPanels/CaptureExclusion/CaptureExclusionManager.swift`](../packages/ChatHeaderPanels/Sources/ChatHeaderPanels/CaptureExclusion/CaptureExclusionManager.swift)

**Acceptance criteria**

- [ ] Keep the existing host signatures intact. Isolate the rectangle combination and clearing decisions using converted bounds and registration identities.
- [ ] Test overlapping and disjoint regions, disappearing views, removal of the final token and isolation of two windows.
- [ ] Verify with a local capture that protected content stays covered during resize and observers are released on cleanup.

<a id="task-09"></a>

## 09. Defer notification image conversion until platform delivery

Message and story notification pipelines carry NSImage through batching and lock-state decisions. A portable request can defer macOS image creation until delivery.

**Files** [`packages/FeatureScreensUI/Sources/FeatureScreensUI/NotificationsCore/NotificationListener.swift`](../packages/FeatureScreensUI/Sources/FeatureScreensUI/NotificationsCore/NotificationListener.swift), [`packages/PlatformServices/Sources/PlatformServices/PlatformNotifications.swift`](../packages/PlatformServices/Sources/PlatformServices/PlatformNotifications.swift)

**Acceptance criteria**

- [ ] Use an existing bounded image representation or resource identifier for the batch. Keep native conversion in PlatformMac and preserve helper isolation.
- [ ] Test correct photo association across two messages, a missing photo and a lock transition during loading. Locked notifications must reveal no preview.
- [ ] Confirm one delivery per eligible message or story and reduce NSImage references in the listener.

<a id="task-10"></a>

## 10. Compute QR module geometry without a drawing context

The QR renderer combines cutout size, marker locations and per-cell corner decisions with CGContext drawing. Another renderer needs the same matrix and geometry.

**Files** [`packages/TelegramHelpers/Sources/TelegramHelpers/QRCodeUtils/QRCode.swift`](../packages/TelegramHelpers/Sources/TelegramHelpers/QRCodeUtils/QRCode.swift)

**Acceptance criteria**

- [ ] Produce portable drawing data from a validated QR matrix, scale and icon choice without changing QRCodeHooks.
- [ ] Test odd and even matrix sizes, multiple scales and center cutouts. Assert marker positions, quiet zones and pixel alignment.
- [ ] Render representative codes using the existing macOS path and verify the scanned content matches the input.

<a id="task-11"></a>

## 11. Describe gift background layers independently of CoreGraphics

The gift renderer already consumes geometry and colors but assembles masks and gradient ellipses inside the CoreGraphics renderer. Other renderers need the same layer order and clipping.

**Files** [`packages/UniqueGiftRenderer/Sources/UniqueGiftRenderer/UniqueGiftBackgroundRenderer.swift`](../packages/UniqueGiftRenderer/Sources/UniqueGiftRenderer/UniqueGiftBackgroundRenderer.swift)

**Acceptance criteria**

- [ ] Express gradient stops, mask placement and clip bounds in portable data derived from the existing geometry. Keep bitmap creation in the renderer.
- [ ] Cover absent glyphs, a repeated pattern, transparent colors and a non-square output at 1× and 2×.
- [ ] Compare deterministic output against the current macOS renderer and keep large intermediate buffers bounded.

<a id="task-12"></a>

## 12. Make image editor blur selection independent of CGImage

The editor has portable and Accelerate blur paths alongside CoreGraphics image creation. Kernel selection and edge handling can be verified on bounded pixel arrays.

**Files** [`packages/ImageCanvasUI/Sources/ImageCanvasUI/EditImageCanvasRenderer.swift`](../packages/ImageCanvasUI/Sources/ImageCanvasUI/EditImageCanvasRenderer.swift)

**Acceptance criteria**

- [ ] Isolate kernel parameters and portable blur arithmetic from native image and context types. Preserve the existing accelerated path.
- [ ] Test uniform pixels, a single impulse, a one-pixel edge and invalid dimensions. Compare both paths using a documented tolerance.
- [ ] Run the editor preview at two scales and confirm no new unsafe memory operations or main-thread decoding.

<a id="task-13"></a>

## 13. Calculate video scrubber timestamps without CoreMedia

videoEditorThumbnailTimes uses CMTime to spread samples across a clip and avoid requesting the end frame. The sampling rule is independent of AVAssetImageGenerator.

**Files** [`packages/TelegramMediaImages/Sources/TelegramMediaImages/VideoEditorThumbs.swift`](../packages/TelegramMediaImages/Sources/TelegramMediaImages/VideoEditorThumbs.swift)

**Acceptance criteria**

- [ ] Express the schedule with checked integer ticks and a timescale. Convert to CMTime only where the generator consumes it.
- [ ] Test invalid duration, zero count, one thumbnail, more thumbnails than ticks and non-integral frame rates.
- [ ] Compare against current macOS output for ordinary clips. Preserve ordering and keep all times inside the clip.

<a id="task-14"></a>

## 14. Make avatar export frame selection portable

AvatarVideoFrameSequence selects input frames and output timestamps for a trimmed video. Tests should be able to exercise that schedule without an AV writer.

**Files** [`packages/AvatarEditorUI/Sources/AvatarEditorUI/AvatarVideoExport.swift`](../packages/AvatarEditorUI/Sources/AvatarEditorUI/AvatarVideoExport.swift)

**Acceptance criteria**

- [ ] Separate frame selection and progress calculation from CVPixelBuffer and CMTime. Keep output time conversion beside the writer.
- [ ] Test a nonzero trim start, a one-frame clip, mismatched source and output rates and invalid ranges.
- [ ] Verify monotonic timestamps and progress, correct last frame and termination without duplicate completion.

<a id="task-15"></a>

## 15. Describe incoming call video planes independently of Metal

VideoSourceOutput exposes Metal textures for bi-planar and BGRA frames. Consumers that only need layout, mirroring and frame dimensions should not require a GPU.

**Files** [`packages/CallVideoLayer/Sources/VideoSource.swift`](../packages/CallVideoLayer/Sources/VideoSource.swift), [`packages/CallVideoLayer/Sources/MetalVideoRenderView.swift`](../packages/CallVideoLayer/Sources/MetalVideoRenderView.swift)

**Acceptance criteria**

- [ ] Expose portable frame metadata for plane dimensions, pixel layout and mirroring. Keep texture ownership and lifetime in the rendering backend.
- [ ] Use simulated frames to test both layouts, rotated or mirrored frames and inconsistent plane sizes without a Metal device.
- [ ] Compare local preview and remote video orientation on macOS. Do not introduce per-frame CPU readback or change capture permissions.

<a id="task-16"></a>

## 16. Separate confirmation particle simulation from Metal encoding

ConfirmationParticles.advance runs next to the Metal renderer. The progress and reduced-motion behavior should be verifiable without a drawable.

**Files** [`packages/LockdownMode/Sources/LockdownDialogs/LockdownParticleField.swift`](../packages/LockdownMode/Sources/LockdownDialogs/LockdownParticleField.swift)

**Acceptance criteria**

- [ ] Separate simulation inputs and output sprite values from MTL types. Preserve existing confirmation and cancellation rules.
- [ ] Test forward progress, reversal, resize, reduced motion and a large time step using deterministic inputs. Keep particle counts bounded.
- [ ] Verify confirmation remains usable without a renderer and compare the normal animation in both themes.

<a id="task-17"></a>

## 17. Make audio decode request accounting independent of XPC

AudioDecodeClient records an NSXPCConnection alongside each pending request, byte reservation and timeout. Request accounting should survive a transport restart.

**Files** [`packages/TelegramXPC/Sources/AudioDecodeXPC/AudioDecodeClient.swift`](../packages/TelegramXPC/Sources/AudioDecodeXPC/AudioDecodeClient.swift)

**Acceptance criteria**

- [ ] Use a portable request and connection identity in the accounting logic. Keep NSXPCConnection creation, endpoints and proxy calls in the macOS adapter.
- [ ] With a fake transport, cover timeout followed by a late reply, invalidation during concurrent requests and a subsequent successful request. Release each reservation exactly once.
- [ ] Preserve byte limits and output validation. The sandboxed service remains the only decoder. Run the existing macOS integration tests.

<a id="task-18"></a>

## 18. Test Loom compiler reconnection without a running XPC service

The compiler client manages proxy and connection state for document compilation and developer requests. A stale error must not invalidate a replacement connection.

**Files** [`packages/LoomCompilerXPC/Sources/LoomCompilerXPC/LoomCompilerClient.swift`](../packages/LoomCompilerXPC/Sources/LoomCompilerXPC/LoomCompilerClient.swift)

**Acceptance criteria**

- [ ] Hide connection acquisition and invalidation behind a narrow request interface. Keep transport-independent retry decisions free of NSXPC types.
- [ ] Exercise initial failure, replacement, delayed failure from the old connection, malformed replies and exactly-once completion with a fake transport.
- [ ] Verify the embedded service still enforces existing trust and size limits. No in-process compilation fallback for untrusted documents.

<a id="task-19"></a>

## 19. Normalize native field edits for Loom input policy

LoomInputFieldPolicy handles prefix edits, caret positioning and limit feedback beside an NSTextView-backed input. Making edit decisions portable allows other input implementations to share the same behavior.

**Files** [`packages/InputTextView/Sources/InputTextView/LoomInputControl.swift`](../packages/InputTextView/Sources/InputTextView/LoomInputControl.swift)

**Acceptance criteria**

- [ ] Represent edits with text ranges, composition state and limits. Keep secure field and caret operations inside the native slot.
- [ ] Test prefix deletion, selection replacement, emoji composed of multiple scalars, marked text and a paste beyond the limit. Match existing caret and feedback behavior.
- [ ] Check focus, keyboard navigation and VoiceOver in normal and secure fields. Never expose secure text in diagnostics.

<a id="task-20"></a>

## 20. Model phone sign-in editing without NSTextView

AuthPhoneFields coordinates the dialing code, national number and selected country. The macOS control also decides when to switch focus and apply external updates.

**Files** [`packages/AuthUI/Sources/AuthUI/PhoneInputComponents/AuthPhoneFieldLoomControl.swift`](../packages/AuthUI/Sources/AuthUI/PhoneInputComponents/AuthPhoneFieldLoomControl.swift)

**Acceptance criteria**

- [ ] Represent edits and focus requests as portable data or Loom events. Keep text editor mutation confined to the existing native input slot.
- [ ] Cover pasting an international number, ambiguous country codes, backspace at the start of the number, external replacement and a disabled field.
- [ ] Verify Return submits at most once, tab order is unchanged and both controls have VoiceOver labels. Use fictional numbers in tests.
