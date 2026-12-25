import argparse
from pathlib import Path
import re
import subprocess
import tempfile


root = Path(__file__).resolve().parents[3]
parser = argparse.ArgumentParser()
parser.add_argument("--postbox-source", type=Path, default=root / "submodules/telegram-ios/submodules/Postbox/Sources")
args = parser.parse_args()
postbox = args.postbox_source


if postbox.is_file():
    postbox = postbox.parent


def verify_access(path, names):
    source = path.read_text()
    for name in names:
        if not re.search(r"\bpublic\s+(?:let|var|func|struct|class)\s+" + name + r"\b", source):
            raise SystemExit(f"{path.name}: expected public {name}")


if (postbox / "Postbox.swift").is_file() and (postbox / "SeedConfiguration.swift").is_file():
    verify_access(postbox / "Postbox.swift", [
        "getPeer", "getPeerCachedData", "getPeerNotificationSettings", "getPeerChatListIndex", "getChatListPeers",
        "getCombinedPeerReadState", "getMessageHistoryThreadIndex", "getGlobalNotificationSettings", "getMessageCounterStats", "isPeerContact",
    ])
    verify_access(postbox / "SeedConfiguration.swift", ["peerSummaryIsThreadBased", "decodeDisplayPeerAsRegularChat"])
    verify_access(postbox / "MessageThreadIndexTable.swift", ["StoredMessageHistoryThreadInfo", "summary", "totalUnreadCount", "mutedUntil"])
    verify_access(postbox / "PeerReadState.swift", ["CombinedPeerReadState", "isUnread"])
    verify_access(postbox / "MessageCounters.swift", ["MessageCounterKey", "MessageCounterKind", "MessageCounterStats", "count"])
    seed = postbox.parents[1] / "TelegramCore/Sources/SyncCore/SyncCore_StandaloneAccountTransaction.swift"
    if seed.is_file():
        verify_access(seed, ["telegramPostboxSeedConfiguration"])
    print("PASS Postbox notification and forum API visibility in the checked-out sources")

chat_list = (postbox / "ChatListView.swift").read_text()
predicate = chat_list[chat_list.index("public struct ChatListFilterPredicate {"):chat_list.index("\nstruct MutableChatListAdditionalItemEntry:")]
notification_settings = (postbox / "PeerNotificationSettings.swift").read_text()
notification_settings = notification_settings[notification_settings.index("public final class PostboxGlobalNotificationSettings {"):]
mapper = (root / "packages/TelegramUtils/Sources/TelegramUtils/ChatListFilterMatching.swift").read_text()
mapper = mapper[mapper.index("public func chatListFilterPredicate("):]


def without_imports(source):
    return "\n".join(line for line in source.splitlines() if not line.startswith("import "))


adapter = without_imports((root / "Telegram-Mac/account/FocusNotificationMembership.swift").read_text())
membership = without_imports((root / "Telegram-Mac/account/FocusFolderMembership.swift").read_text())
catalog = (root / "Telegram-Mac/account/FocusCatalogProjection.swift").read_text()
catalog = catalog[catalog.index("func focusAccountCatalog("):]
notification_filter = without_imports((root / "packages/FocusFilterCore/Sources/FocusFilterInfrastructure/FocusNotificationFilter.swift").read_text())
resolver = without_imports((root / "Telegram-Mac/account/FocusNotificationResolver.swift").read_text())
core = sorted((root / "packages/FocusFilterCore/Sources/FocusFilterCore").glob("*.swift"))
fixture = Path(__file__).with_name("FocusNotificationMembershipTests.swift").read_text()
fixture = fixture.replace("__PEER_GROUP__", (postbox / "PeerGroup.swift").read_text().replace("import Foundation", ""))
fixture = fixture.replace("__POSTBOX_PREDICATE__", predicate)
fixture = fixture.replace("__NOTIFICATION_SETTINGS__", notification_settings).replace("__CANONICAL_FOLDER_MAPPER__", mapper).replace("__LIVE_NOTIFICATION_ADAPTER__", adapter)
fixture = fixture.replace("__FOLDER_MEMBERSHIP__", membership).replace("__CATALOG_PROJECTION__", catalog)

with tempfile.TemporaryDirectory(prefix="telegram-focus-notifications-") as directory:
    directory = Path(directory)
    source = directory / "Tests.swift"
    source.write_text(fixture + "\n" + notification_filter + "\n" + resolver)
    executable = directory / "tests"
    subprocess.run([
        "xcrun", "swiftc", "-parse-as-library", "-module-cache-path", str(directory / "ModuleCache"),
        *(str(path) for path in core),
        str(Path(__file__).with_name("FocusNotificationResolverTests.swift")),
        str(source), "-o", str(executable),
    ], check=True)
    raise SystemExit(subprocess.run([str(executable)]).returncode)
