# macOS Focus filters

On macOS 13 or later, you can choose which Telegram chats appear in the chat
list and which can send notifications while a Focus is active. Each Focus has
its own settings and follows the schedule you set in macOS.

## Set up a filter

1. Open a build of Telegram that includes Focus filters. Sign in and unlock
   Telegram so System Settings can load your accounts, folders and chats.
2. Open **System Settings → Focus**, choose a Focus such as Work, then choose
   **Add Filter → Telegram**.
3. Choose the accounts, effect and rule. Add folders, individual chats or both.
4. Save the filter and turn on the Focus. Turn it off to restore normal behavior.

For example, to see only work conversations on one account, choose that account,
**Notifications and Chat List** and **Allow Selected**. Select your Work folder
and an individual chat outside it. Both the folder's current members and the
extra chat qualify. Other accounts keep working as usual.

| Setting | Behavior |
| --- | --- |
| Accounts | Only selected accounts are affected. Leave this empty to disable filtering. |
| Effect | Notifications Only (default), Chat List Only, or Notifications and Chat List. |
| Rule | Allow Selected (default) keeps matches. Exclude Selected removes matches. |
| Folders | Membership follows changes to the folder, including its automatic rules. |
| Chats | Add individual private chats, groups or channels. |

**An empty selection matters.** For a selected account with no matching folders
or chats, Allow Selected lets nothing through and Exclude Selected blocks nothing.
Selections from a different account never count toward a match.

Search accounts and chats by name or Telegram ID. Group and channel IDs can be
negative. Search folders by name or by the owning account's name or Telegram ID.
The subtitle identifies the account. Clearing search restores suggestions.
Choosing the same item twice keeps one selection.

### What changes

- Notifications still respect Telegram mutes, macOS permissions and the Focus's
  app and person settings. Chat List Only leaves notification decisions alone.
- The main list, folders and archive retain matching chats and eligible pins.
  The archive row keeps its unread count while hiding chat titles and previews.
  When the filter hides an entire folder, Loom explains why the list is empty.
  A genuinely empty custom folder still offers folder editing.
- Search, quick switching, open conversations, calls and unread badge totals
  remain available as usual. Anyone who can use Telegram can still find a
  filtered chat. Use Telegram's passcode lock to protect access.

Loom test fixtures show the empty folder
[before filtering](../tools/tests/focus-visuals/before.png) and
[when Focus hides all chats](../tools/tests/focus-visuals/after.png).

### Locked or unavailable accounts

New picker requests need an unlocked, running Telegram with an up-to-date
account catalog. While access is unavailable, suggestions are empty and saved
identifiers can resolve to placeholders. The saved rule still applies. System
Settings can retain names that were already on screen when Telegram locked.
Close the editor and reopen it after unlocking to refresh the labels.

Telegram uses the last configuration delivered by macOS. If saved settings or
required folder information become unreadable, Telegram can fall back to normal
notification behavior and warn once the app is unlocked. The list can retain
its last valid snapshot. Open Telegram, then reopen and save the filter in
System Settings to refresh it.

## Build and test

Follow [INSTALL.md](../INSTALL.md). Build the **Telegram** scheme in
`Telegram-Mac.xcworkspace`. The app embeds
`Contents/Extensions/FocusIntents.appex`. The extension uses the project's
marketing version and copies the app build number from `Telegram-Mac/Info.plist`.

For a signed development build, use your own team and bundle identifiers.
Give the extension the host bundle ID with `.FocusIntents` appended. Both
provisioning profiles must allow the same App Group. Check the app entitlements,
the extension's `FOCUS_APP_GROUP` setting and `ApiEnvironment.group` against
the same value (`<TEAM_ID>.<host bundle ID>`).

Debug runs with `TG_ISOLATED_PROFILE` deliberately disable Focus integration.
For a manual end-to-end test, use a dedicated macOS test user, a separate signed
build with its own App Group and test accounts. Keep your regular Telegram
installation and data separate. The [System Settings test host](../tools/tests/focus-system-settings/README.md)
can exercise the system editor with synthetic data without a Telegram login.

### Manual checks on a signed build

1. Use two accounts with similarly named folders and chats. Search by name and
   ID, including a chat late in a large list. Clear search, remove and re-add a
   selection, then reopen each picker. Verify distinct results and no duplicates.
2. Save different filters for two Focus modes. Switch modes, restart Telegram
   and reopen the editor. Verify selections and account labels survive.
3. Try both rules with all three effects. Test empty accounts, empty chat and
   folder selections, an overlapping folder and chat, and a muted chat. Send
   messages to both accounts and check banners, sounds and list visibility.
4. Change folder membership during Focus. Check pins, archive previews, later
   pages and the loading state. Compare an empty custom folder with one whose
   members are all filtered out. Check light and dark appearances and VoiceOver.
5. Lock Telegram with each picker open. Check already displayed labels separately
   from fresh queries. Reopen while locked, unlock and retry. Sign out of one
   account and verify it disappears. Turn off Focus and confirm normal behavior.
6. Install an updated signed build at the same path. Open Telegram and verify a
   saved filter and a new picker request after the extension has updated.

### Automated checks

The [Loom Focus workflow](../.github/workflows/loom-focus-checks.yml) runs checks
for `feature/loom-macos-focus-filters`. See [CI options](../tools/tests/focus-macos-ci/README.md)
for optional jobs and the [Linux query suite](../tools/tests/focus-catalog-queries/README.md).
With the dependencies initialized, run
these checks from the repository root on macOS.

```sh
swift test --package-path packages/FocusFilterCore
python3 -B tools/tests/focus-intents/run.py
python3 -B tools/tests/focus-lock-state/run.py
python3 -B tools/tests/focus-filters/build_extension.py --configuration Debug
python3 -B tools/tests/focus-filters/build_extension.py --configuration Release
tools/loom/loom check packages/ChatListUI/Sources/ChatListUI/Loom/chatlist.list.loom
tools/loom/loom test chatlist.list --filter Focus --json
```

The extension builds check packaging in isolation. Use the signed app to verify
notification delivery, App Group access and lock behavior end to end.

## Implementation

- `FocusIntents` exposes `TelegramFocusFilter` through App Intents. Set-valued
  parameters use each entity's default `EntityStringQuery`. Identity depends on
  stable local account and namespaced peer or folder keys. Display names and
  Telegram IDs can change without altering a saved selection.
- `packages/FocusFilterCore` shares selection and matching logic between the app
  and extension. Its infrastructure target uses PlatformMac's
  `MacExtensionServices`. The extension writes `configuration.json` and the app
  publishes `catalog.json` under `<App Group>/<channel>/FocusFilters`. The catalog
  contains names, identifiers and membership information, without messages.
- `FocusFilterSession` and `FocusFilterCoordinator` in `Telegram-Mac/account`
  observe account changes, publish snapshots and refresh policy on activation.
  A live permit under `FocusRuntime/<channel>` ties catalog access to the
  extension installation, resolved lock state and current published accounts.
- `ChatListFocusHooks` passes account-specific rules to ChatListUI. The feed
  filters Postbox queries before pagination and checks the resulting peers.
  `chatlist.list.loom` uses `hiddenByFocus` to distinguish a filtered list from
  an empty folder.
- `FocusNotificationResolver` and `FocusFolderMembership` evaluate live folder
  membership in the notification path. A policy change during a lookup causes
  a retry. The intent supplies a notification predicate to macOS.
- The **Telegram Focus Filters** process watches for replacement of its binary
  at the same path. Once the replacement is stable and requests have finished,
  the process exits so macOS can launch the updated extension on demand.
