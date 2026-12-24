public protocol PeerMediaTab: RawRepresentable, Equatable where RawValue == Int32 {
    static var stories: Self { get }
    static var gifts: Self { get }
    static var savedMessages: Self { get }
    static var photoOrVideo: Self { get }
    static var saved: Self { get }
    static var file: Self { get }
    static var webpage: Self { get }
    static var music: Self { get }
    static var voice: Self { get }
    static var gifs: Self { get }
    static var commonGroups: Self { get }
    static var polls: Self { get }
}

public typealias PeerMediaTabEntry<Tab> = (tag: Tab, exists: Bool, hasLoaded: Bool)

public func peerMediaVisibleTabModes<Tab>(_ tabs: [PeerMediaTabEntry<Tab>]) -> [Tab] {
    tabs.filter { $0.exists }.map { $0.tag }
}

public func orderPeerMediaTabs<Tab: PeerMediaTab>(general: [PeerMediaTabEntry<Tab>], saved: PeerMediaTabEntry<Tab>, first: [PeerMediaTabEntry<Tab>],
                                                  last: [PeerMediaTabEntry<Tab>], isMain: (Tab) -> Bool, opensWithoutHistory: Bool, channel: Bool = false) -> [PeerMediaTabEntry<Tab>] {
    var general = general
    general.insert(saved, at: general.contains { $0.tag == .photoOrVideo && $0.exists } ? 1 : 0)
    var tabs = first + general + last
    if channel, let index = tabs.firstIndex(where: { $0.tag == .gifts }) {
        let gift = tabs.remove(at: index)
        let before: [Tab] = [.stories, .photoOrVideo, .saved, .file]
        tabs.insert(gift, at: (tabs.lastIndex { $0.exists && before.contains($0.tag) } ?? -1) + 1)
    }
    if let index = tabs.firstIndex(where: { isMain($0.tag) }) {
        tabs.insert(tabs.remove(at: index), at: 0)
    }
    guard opensWithoutHistory else { return tabs }
    return tabs.map { tab in
        switch tab.tag {
        case .photoOrVideo, .saved, .savedMessages, .file, .webpage, .music, .voice, .gifs, .commonGroups, .polls:
            return (tab.tag, false, tab.hasLoaded)
        default:
            return tab
        }
    }
}
