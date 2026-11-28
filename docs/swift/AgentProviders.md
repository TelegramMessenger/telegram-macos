# Agent providers

Agent bot profiles connect the providers returned by Telegram's `agent.getProviders`, switch the active provider and disconnect through the row context menu. Setup is enabled only for cloud bots listed in the account's `agent_bot_ids` app configuration, in Debug and release builds. IDs may be numeric or strings.

## Backend and state

`TelegramAgentService` uses the shared `AgentSettingsContext`. Settings and the provider catalog come from the persistent Postbox cache and refresh from the server; updates from other sessions refresh the cache. Keys and the active provider are account scoped. The setup methods do not accept a bot ID.

The connect picker excludes connected providers. Add Another Provider is hidden when all catalog providers have keys. A single connection has no active-provider checkmark; multiple connections show only the active provider. Delete disconnects directly. Profiles display the provider's title and vendor. The success text names the actual agent bot.

Provider rows use the server's `icon_emoji_id` as a static custom emoji, with a rounded first-letter fallback when no icon is supplied. No vector assets are added. English UI strings intentionally retain `//TODOLANG` markers.

The Model picker searches the active provider's catalog by model name or ID and loads additional pages on demand. Models that support reasoning expose a Reasoning Effort picker. Both pickers apply the selection when the user chooses Save.

## Live diagnostic

A Debug build can run the real provider/settings reads using its signed-in account:

```sh
open -n /absolute/path/to/Debug/Telegram.app --args -PerfLab agent-backend -PerfLabLabel test-agent
```

The existing Debug app should be quit before relaunching with diagnostic arguments. The probe uses the existing network engine and account; it does not change proxies, switch accounts, collect keys or send chat messages. It calls `agent.getProviders`, `agent.getSettings` and resolves the candidate agent username (default `agent`, override with `-PerfLabAgentUsername`). It records configured agent IDs and cached bot metadata. The report identifies configured agent profiles to open for setup.

Results are saved as `agent-backend-<label>.json` in the normal PerfLab output directory. `-PerfLabOutput /absolute/directory` may select an output directory accessible to the app. Reports include provider IDs, connected provider IDs, availability errors and bot metadata; API keys and key suffixes are omitted.

The optional `-PerfLabAgentCreateBotUsername <unique_username>` explicitly requests a real managed test bot. It requires successful agent reads and a resolved manager with `canManageBots`. Its title defaults to AI Test, overridable with `-PerfLabAgentCreateBotTitle`. Creation calls `bots.createBot` with the managed-link flag and records the resulting chat username. This creates a server resource; use it only when a test bot is requested. Provider settings are configured through the server-designated agent bot, not automatically through every newly created bot's profile.

## Manual checks

1. Open a configured agent profile, select Add Your AI API Key, and enter a real provider key through the secure field. Empty input must not submit. Check Connecting, invalid-key and unavailable-provider feedback.
2. Check the success message uses this bot's name. Start opens its chat; a real reply requires provider access and functioning bot backend.
3. Connect two providers. Confirm active selection, filtered picker entries and direct disconnect behavior. Reopen the profile and verify cached state and updates from another session.
4. Check custom emoji and initial fallback icons in the profile, picker and key-page header in light/dark themes.
5. Managed-creation links pass `viaDeeplink=true`; Mini App/peer-request creation passes false so the manager gets one creation service message.

Bundled historical brand artwork remains PNG at 1x/2x. Its attribution is in [the artwork license](AgentProviderIcons-LICENSE.txt).
