import LoomCore
import LoomTelegram

struct FixtureSelection {
    let ids: Set<Int>?
    let isReporting: Bool
    let canDelete: Bool
    let canForward: Bool
}

struct FixtureInteractions {
    struct Presentation {
        let selectionState: Set<Int>?
    }

    let presentation: Presentation
}

extension PeerMediaPresenter {
    func set(_ fields: [String: Value]) {
        for (key, value) in fields {
            snapshot[key] = value
        }
    }

    func libraries() -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.peerMedia])
        registerFormatters(in: libraries)
        libraries.implementSource("peerMedia.tabs") { [snapshot] _, _, update in
            update(.record(snapshot))
            return {}
        }
        return libraries
    }
}

public func peerMediaFixture(ids: [Int], loaded: Bool, initial: Int?, fallback: Int?, mode: Int?, searchable: Bool,
                             searching: Bool, selectionCount: Int?, reporting: Bool, delete: Bool, forward: Bool,
                             profile: Bool, bot: Bool, channel: Bool, storiesOnly: Bool, clear: Bool,
                             selectAfterClear: Bool, pageSelecting: Bool?) -> LoomLibraries {
    let presenter = PeerMediaPresenter()
    presenter.set([
        "profile": .bool(profile), "bot": .bool(bot), "channel": .bool(channel),
        "ids": .list(ids.map(Value.int)), "loaded": .bool(loaded),
        "initial": initial.map(Value.int) ?? .null, "fallback": fallback.map(Value.int) ?? .null,
    ])
    if storiesOnly {
        presenter.startMyStories()
        presenter.storySelection(selectionCount != nil)
    } else {
        let selected = selectionCount.map { Set(0..<$0) }
        let selection = FixtureSelection(ids: selected, isReporting: reporting, canDelete: delete, canForward: forward)
        presenter.selectionChanged(selection)
        if let mode = mode.flatMap(Int32.init(exactly:)).flatMap(PeerMediaCollectionMode.init(rawValue:)) {
            let pageSelection = pageSelecting.map { $0 ? Set<Int>() : nil } ?? selected
            presenter.show(mode, searchable: searchable ? true : nil, interactions: .init(presentation: .init(selectionState: pageSelection)))
        }
        presenter.set(["searching": .bool(searching)])
        if clear {
            presenter.clear()
            if selectAfterClear { presenter.selectionChanged(selection) }
        }
    }
    return presenter.libraries()
}
