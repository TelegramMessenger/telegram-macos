import PlatformServices

package final class ChatListFolderStripText {
    private var appearance: (colors: [PlatformColor], family: String, revision: Int)?

    package init() {}

    package func appearanceRevision(colors: [PlatformColor], family: String) -> Int {
        if let appearance, appearance.colors == colors, appearance.family == family {
            return appearance.revision
        }
        let revision = (appearance?.revision ?? 0) + 1
        appearance = (colors, family, revision)
        return revision
    }
}
