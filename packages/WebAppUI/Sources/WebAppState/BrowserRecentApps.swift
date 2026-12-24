public class WebappRecentlyUsed: ValueEquatable {
    public func isValueEqual(to rhs: WebappRecentlyUsed) -> Bool { self === rhs }
    public var tabdata: BrowserTabData
    public init(tabdata: BrowserTabData) { self.tabdata = tabdata }
}

public struct WebappsState: Equatable {
    public var recentlyUsed: [WebappRecentlyUsed] = []
    public init(recentlyUsed: [WebappRecentlyUsed] = []) { self.recentlyUsed = recentlyUsed }
}

    private let statePromise = ValuePromise<WebappsState>(.init(), ignoreRepeated: true)
    private let stateValue = Atomic<WebappsState>(value: .init())

    public struct FullState: Equatable {
        public struct ResolvedRecently: Equatable {
            public let tab: BrowserTabData
            public init(tab: BrowserTabData) { self.tab = tab }
        }

        public struct Recommended: Equatable {
            public let peer: EnginePeer
            public init(peer: EnginePeer) { self.peer = peer }
        }

        public let opened: [BrowserTabData]
        public let state: WebappsState
        public let recentlyMenu: [ResolvedRecently]
        public let recommended: [Recommended]
        public let recentUsedApps: [Recommended]

        public init(opened: [BrowserTabData], state: WebappsState, recentlyMenu: [ResolvedRecently], recommended: [Recommended], recentUsedApps: [Recommended]) {
            self.opened = opened; self.state = state; self.recentlyMenu = recentlyMenu
            self.recommended = recommended; self.recentUsedApps = recentUsedApps
        }
    }

    public func fullState() -> Signal<FullState, NoError> {
        let context = self.context
        return combineLatest(statePromise.get(), browserState.get()) |> mapToSignal { value, browserState in
            let recommendedList: (Signal<[EnginePeer.Id]?, NoError>) -> Signal<[FullState.Recommended], NoError> = { signal in
                signal |> mapToSignal { appIds in
                    guard let appIds else { return .single([]) }
                    return context.engine.data.subscribe(EngineDataMap(appIds.map(TelegramEngine.EngineData.Item.Peer.Peer.init))) |> map { peers in
                        appIds.compactMap { (peers[$0] as? EnginePeer).map(FullState.Recommended.init) }
                    }
                }
            }
            let recommendedApps = recommendedList(context.engine.peers.recommendedAppPeerIds())
            let recentUsedApps = combineLatest(recommendedList(context.engine.peers.recentApps() |> map(Optional.init)), FeatureHiddenChatsHooks.context(for: context.account).visibility) |> map { apps, visibility in
                Array(apps.filter { $0.peer._asPeer().botInfo?.flags.contains(.hasWebApp) == true && visibility.allowsActivity(from: $0.peer.id) }.prefix(10))
            }
            let combinedRecentApps: [FullState.ResolvedRecently] = value.recentlyUsed.compactMap { recent in
                browserState.contains(where: { $0.unique == recent.tabdata.unique }) ? nil : .init(tab: recent.tabdata)
            }
            return combineLatest(recommendedApps, recentUsedApps) |> map { recommendedApps, recentUsedApps in
                let recommended = recommendedApps.filter { rec in !recentUsedApps.contains(where: { $0.peer.id == rec.peer.id }) }
                return FullState(opened: browserState, state: value, recentlyMenu: combinedRecentApps, recommended: recommended, recentUsedApps: recentUsedApps)
            }
        }
    }

    private func updateState(_ f: (inout WebappsState) -> Void) {
        statePromise.set(stateValue.modify { var current = $0; f(&current); return current })
    }

    public func add(_ recently: WebappRecentlyUsed) {
        guard recently.tabdata.peer?.addressName != context.appConfiguration.getStringValue("verify_age_bot_username", orElse: ""),
              recently.tabdata.data.canBeRecent else { return }
        updateState { current in
            if let index = current.recentlyUsed.firstIndex(where: { $0.tabdata.unique == recently.tabdata.unique }) {
                current.recentlyUsed.move(at: index, to: 0)
                current.recentlyUsed[0] = recently
            } else {
                current.recentlyUsed.insert(recently, at: 0)
            }
        }
    }

    public func setExternalState(_ unique: BrowserTabData.Unique, external: WebpageModalState) {
        updateState { current in
            guard let index = current.recentlyUsed.firstIndex(where: { $0.tabdata.unique == unique }) else { return }
            var tabdata = current.recentlyUsed[index].tabdata
            tabdata.external = external
            current.recentlyUsed[index] = WebappRecentlyUsed(tabdata: tabdata)
        }
    }

    public func getExternal(_ unique: BrowserTabData.Unique) -> WebpageModalState? {
        stateValue.with { $0.recentlyUsed.first(where: { $0.tabdata.unique == unique })?.tabdata.external }
    }

