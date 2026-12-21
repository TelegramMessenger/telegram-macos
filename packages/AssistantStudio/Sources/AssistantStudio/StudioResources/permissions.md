# Permissions (plugin.json "permissions": [{"id", "required", "reason"}])

| id | allows |
|---|---|
{{tableRows}}
Each entry needs a required Boolean and a non-empty reason. Use required: true for permissions the plugin needs to function. These start on and the user must keep them on to install. Optional permissions start off. Give each network:<host> and links:<destination> its own reason. Localize reasons with Permission.<id> in l10n/<locale>.json. A declined optional permission leaves the add-on running without it, so design an empty state ("Allow access to see your chats") with a button that calls `await plugin.request("chats.read")` from a foreground action. If the user asks to reconsider a declined grant, addon_request_permission opens a request in Telegram. Nobody but the user grants permissions.
The host passes context.peerId for the visible peer in the current invocation only after the user grants chats.read or messages.read. messages.read is required for context.messageId and for newMessage, messageDelete and reaction handlers. A context ID supplies an argument, and each read still requires its own grant. Hidden and Secret Chats are excluded.