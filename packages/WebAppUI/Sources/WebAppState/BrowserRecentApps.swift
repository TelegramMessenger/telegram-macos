import IdentifiedEquatable
import SwiftSignalKit
import TelegramCore

public class WebappRecentlyUsed: ValueEquatable {
    public func isValueEqual(to rhs: WebappRecentlyUsed) -> Bool { self === rhs }
    public var tabdata: BrowserTabData
    public init(tabdata: BrowserTabData) { self.tabdata = tabdata }
}

public struct BrowserAppsState: Equatable {
    public struct Recommended: Equatable {
        public let peer: EnginePeer
        public init(peer: EnginePeer) { self.peer = peer }
    }

    public let opened: [BrowserTabData]
    public let recentlyUsed: [WebappRecentlyUsed]
    public let recommended: [Recommended]
    public let recentUsedApps: [Recommended]

    public var recentlyMenu: [BrowserTabData] {
        recentlyUsed.compactMap { recent in
            opened.contains(where: { $0.unique == recent.tabdata.unique }) ? nil : recent.tabdata
        }
    }
}

package struct BrowserAppSources {
    let recommended: () -> Signal<[EnginePeer.Id]?, NoError>
    let recent: () -> Signal<[EnginePeer.Id], NoError>
    let peers: ([EnginePeer.Id]) -> Signal<[EnginePeer.Id: EnginePeer], NoError>
    let allowsActivity: () -> Signal<(EnginePeer.Id) -> Bool, NoError>

    package init(recommended: @escaping () -> Signal<[EnginePeer.Id]?, NoError>, recent: @escaping () -> Signal<[EnginePeer.Id], NoError>,
                 peers: @escaping ([EnginePeer.Id]) -> Signal<[EnginePeer.Id: EnginePeer], NoError>,
                 allowsActivity: @escaping () -> Signal<(EnginePeer.Id) -> Bool, NoError>) {
        self.recommended = recommended; self.recent = recent; self.peers = peers; self.allowsActivity = allowsActivity
    }
}

package final class BrowserRecentApps {
    private let statePromise = ValuePromise<[WebappRecentlyUsed]>(.init(), ignoreRepeated: true)
    private let stateValue = Atomic<[WebappRecentlyUsed]>(value: .init())

    package init() {}

    package func fullState(opened: Signal<[BrowserTabData], NoError>, sources: BrowserAppSources) -> Signal<BrowserAppsState, NoError> {
        combineLatest(statePromise.get(), opened) |> mapToSignal { value, browserState in
            let recommendedList: (Signal<[EnginePeer.Id]?, NoError>) -> Signal<[BrowserAppsState.Recommended], NoError> = { signal in
                signal |> mapToSignal { appIds in
                    guard let appIds else { return .single([]) }
                    return sources.peers(appIds) |> map { peers in
                        appIds.compactMap { peers[$0].map(BrowserAppsState.Recommended.init) }
                    }
                }
            }
            let recommendedApps = recommendedList(sources.recommended())
            let recentUsedApps = combineLatest(recommendedList(sources.recent() |> map(Optional.init)), sources.allowsActivity()) |> map { apps, allowsActivity in
                Array(apps.filter { ($0.peer._asPeer() as? TelegramUser)?.botInfo?.flags.contains(.hasWebApp) == true && allowsActivity($0.peer.id) }.prefix(10))
            }
            return combineLatest(recommendedApps, recentUsedApps) |> map { recommendedApps, recentUsedApps in
                let recommended = recommendedApps.filter { rec in !recentUsedApps.contains(where: { $0.peer.id == rec.peer.id }) }
                return BrowserAppsState(opened: browserState, recentlyUsed: value, recommended: recommended, recentUsedApps: recentUsedApps)
            }
        }
    }

    private func updateState(_ f: (inout [WebappRecentlyUsed]) -> Void) {
        statePromise.set(stateValue.modify { var current = $0; f(&current); return current })
    }

    package func add(_ recently: WebappRecentlyUsed, verifyAgeBot: @autoclosure () -> String) {
        guard recently.tabdata.peer?.addressName != verifyAgeBot(),
              recently.tabdata.data.canBeRecent else { return }
        updateState { current in
            if let index = current.firstIndex(where: { $0.tabdata.unique == recently.tabdata.unique }) {
                current.move(at: index, to: 0)
                current[0] = recently
            } else {
                current.insert(recently, at: 0)
            }
        }
    }

    package func setExternalState(_ unique: BrowserTabData.Unique, external: WebpageModalState) {
        updateState { current in
            guard let index = current.firstIndex(where: { $0.tabdata.unique == unique }) else { return }
            var tabdata = current[index].tabdata
            tabdata.external = external
            current[index] = WebappRecentlyUsed(tabdata: tabdata)
        }
    }

    package func getExternal(_ unique: BrowserTabData.Unique) -> WebpageModalState? {
        stateValue.with { $0.first(where: { $0.tabdata.unique == unique })?.tabdata.external }
    }
}
