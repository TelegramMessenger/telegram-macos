# Where an add-on can appear

| point | where | context fields | typical request |
|---|---|---|---|
{{tableRows}}
Declare each place in plugin.json "extensions": {"point", "id", "document", "title"}; command and link need a lowercase ASCII "trigger", timer needs "interval" (seconds), overlay needs "target" ("window", "leftColumn", "rightColumn", "chatList", "chat", "profile" or "screen:<screen id>"). In the document declare `state context = [:]` and read context.peerId, context.messageId and so on; the host also calls `on invoke(input)` with the same record. Peer ids look like peer:2:42 and message ids like message:2:42:0:7; pass them back to telegram.* unchanged.
Overlays are transparent: only what the document draws shows, clicks, scrolling, keys and VoiceOver go to the view below, and Telegram pauses them while the window is hidden and hides them with Reduce Motion. {{overlayInteractionGuide}} Overlay targets (the entry's "target"):
{{overlayTargets}}
The fixture sandbox also supports messageEdit, readState, typing, chatListChange and storyPosted background points. The app supplies selected-peer typing, read counters and stories through foreground telegram.events.* sources, along with visible chat-list changes.