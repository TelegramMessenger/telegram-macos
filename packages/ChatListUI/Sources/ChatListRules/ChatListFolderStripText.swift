import LoomUI; import LoomCore
import TelegramCore
import PlatformServices

package final class ChatListFolderStripText {
    private var badgeFilters: [String: (filter: ChatListFilter, revision: Int)] = [:]
    private var nextFilterRevision = 0
    private var appearance: (colors: [PlatformColor], font: LoomFont, revision: Int)?

    package init() {}

    package func badgeFilterRevision(_ filter: ChatListFilter, id: String) -> Int {
        if let previous = badgeFilters[id], previous.filter == filter {
            return previous.revision
        }
        nextFilterRevision += 1
        badgeFilters[id] = (filter, nextFilterRevision)
        return nextFilterRevision
    }

    package func appearanceRevision(colors: [PlatformColor]) -> Int {
        let font = LoomFont.normal(.text)
        if let appearance, appearance.colors == colors, appearance.font == font {
            return appearance.revision
        }
        let revision = (appearance?.revision ?? 0) + 1
        appearance = (colors, font, revision)
        return revision
    }

    package func retain(titles: Set<String>) {
        for id in Set(badgeFilters.keys).subtracting(titles) {
            badgeFilters.removeValue(forKey: id)
        }
    }
}
