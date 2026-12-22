import Foundation; import PlatformServices
import InputDataUI
import LoomCore
import SwiftSignalKit

enum PeerInfoMediaLayout {
    private static let planner: Atomic<LoomLayoutPlan> = {
        let source = LoomScreenSource.bundled(id: "peerinfo.root", bundle: .module)
        guard let document = try? source.bundledDocument() else { preconditionFailure("Missing peerinfo.root") }
        return Atomic(value: LoomLayoutPlan(document: document))
    }()

    static func pane(height: CGFloat = 0, shown: Bool = true, top: CGFloat = 0, offset: CGFloat = 0, navigation: CGFloat? = nil) -> LoomRecord {
        planner.with { $0.evaluate("mediaPane", [.double(height), .bool(shown), .double(top), .double(offset), navigation.map { .double($0) } ?? .null]) }
    }
}

final class PeerMediaBlockRowItem: PeerInfoRowItem {
    let controller: any PeerMediaProfileBlock
    let isMediaVisible: Bool
    var directory: LoomRecord?
    var previews: [PeerMediaTabsGift] = []
    var openDirectory: ((Int) -> Void)?

    init(_ initialSize: NSSize, stableId: AnyHashable, controller: any PeerMediaProfileBlock, isVisible: Bool, viewType: PeerInfoViewType) {
        self.controller = controller
        self.isMediaVisible = isVisible
        super.init(initialSize, height: initialSize.height, stableId: stableId, viewType: viewType, inset: PlatformEdgeInsets())
    }

    override var instantlyResize: Bool {
        return false
    }

    override var height: CGFloat {
        directory?.dimension("height") ?? PeerInfoMediaLayout.pane(height: scrollHost?.bounds.height ?? initialSize.height, shown: isMediaVisible).dimension("height")
    }

    override var accessibilityLabel: String? {
        return isMediaVisible ? L.peerInfo.sharedMedia : nil
    }

    override var accessibilityIsSpacer: Bool {
        return !isMediaVisible
    }
}
