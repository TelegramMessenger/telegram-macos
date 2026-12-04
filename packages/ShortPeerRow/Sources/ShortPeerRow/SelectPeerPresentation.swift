import Cocoa
import TelegramCore
import IdentifiedEquatable
import Postbox
import SwiftSignalKit
import TelegramUtils

public final class SelectPeerPresentation : ValueEquatable {
    
    public struct Comment : Equatable {
        public let string: String
        public let range: NSRange
        public init(string: String, range: NSRange) {
            self.string = string
            self.range = range
        }
    }
    public let premiumRequired:Set<PeerId>
    public let selected:Set<PeerId>
    public let orderedSelected: [PeerId]
    public let peers:[PeerId: Peer]
    public let limit:Int32
    public let inputQueryResult: ChatPresentationInputQueryResult?
    public let comment: Comment
    public let multipleSelection: Bool
    private let someFlagsAsNotice: Bool
    public func isValueEqual(to rhs: SelectPeerPresentation) -> Bool {
        let lhs = self
        return lhs.selected == rhs.selected && lhs.orderedSelected == rhs.orderedSelected && lhs.limit == rhs.limit && lhs.someFlagsAsNotice == rhs.someFlagsAsNotice && lhs.inputQueryResult == rhs.inputQueryResult && lhs.comment == rhs.comment && lhs.multipleSelection == rhs.multipleSelection && lhs.premiumRequired == rhs.premiumRequired
    }
    
    public init(_ selected:Set<PeerId> = Set(), peers:[PeerId: Peer] = [:], limit: Int32 = 0, someFlagsAsNotice:Bool = false, inputQueryResult: ChatPresentationInputQueryResult? = nil, comment: Comment = Comment(string: "", range: NSMakeRange(0, 0)), multipleSelection: Bool = true, premiumRequired: Set<PeerId> = Set(), orderedSelected: [PeerId]? = nil) {
        self.selected = selected
        var remaining = selected
        self.orderedSelected = (orderedSelected ?? []).filter { remaining.remove($0) != nil } + remaining.sorted()
        self.peers = peers
        self.limit = limit
        self.someFlagsAsNotice = someFlagsAsNotice
        self.inputQueryResult = inputQueryResult
        self.comment = comment
        self.multipleSelection = multipleSelection
        self.premiumRequired = premiumRequired
    }
    
    public func deselect(peerId:PeerId) -> SelectPeerPresentation {
        var selectedIds:Set<PeerId> = Set<PeerId>()
        var peers:[PeerId: Peer] = self.peers
        selectedIds.formUnion(selected)
        let _ = selectedIds.remove(peerId)
        peers.removeValue(forKey: peerId)
        return SelectPeerPresentation(selectedIds, peers: peers, limit: limit, someFlagsAsNotice: someFlagsAsNotice, inputQueryResult: inputQueryResult, comment: comment, multipleSelection: self.multipleSelection, premiumRequired: premiumRequired, orderedSelected: orderedSelected.filter { $0 != peerId })
    }
    
    public var isLimitReached: Bool {
        return limit > 0 && limit == selected.count
    }
    
    public func withUpdateLimit(_ limit: Int32) -> SelectPeerPresentation {
        return SelectPeerPresentation(selected, peers: peers, limit: limit, someFlagsAsNotice: someFlagsAsNotice, inputQueryResult: inputQueryResult, comment: comment, multipleSelection: multipleSelection, premiumRequired: premiumRequired, orderedSelected: orderedSelected)
    }
    public func withUpdatedMultipleSelection(_ multipleSelection: Bool) -> SelectPeerPresentation {
        return SelectPeerPresentation(selected, peers: peers, limit: limit, someFlagsAsNotice: someFlagsAsNotice, inputQueryResult: inputQueryResult, comment: comment, multipleSelection: multipleSelection, premiumRequired: premiumRequired, orderedSelected: orderedSelected)
    }
    
    public func updatedInputQueryResult(_ f: (ChatPresentationInputQueryResult?) -> ChatPresentationInputQueryResult?) -> SelectPeerPresentation {
        return SelectPeerPresentation(selected, peers: peers, limit: limit, someFlagsAsNotice: someFlagsAsNotice, inputQueryResult: f(inputQueryResult), comment: comment, multipleSelection: multipleSelection, premiumRequired: premiumRequired, orderedSelected: orderedSelected)
    }
    
    public func withUpdatedComment(_ comment: Comment) -> SelectPeerPresentation {
        return SelectPeerPresentation(selected, peers: peers, limit: limit, someFlagsAsNotice: someFlagsAsNotice, inputQueryResult: inputQueryResult, comment: comment, multipleSelection: multipleSelection, premiumRequired: premiumRequired, orderedSelected: orderedSelected)
    }
    
    public func withUpdatedPremiumRequired(_ premiumRequired: Set<PeerId>) -> SelectPeerPresentation {
        return SelectPeerPresentation(selected, peers: peers, limit: limit, someFlagsAsNotice: someFlagsAsNotice, inputQueryResult: inputQueryResult, comment: comment, multipleSelection: multipleSelection, premiumRequired: premiumRequired, orderedSelected: orderedSelected)
    }
    
    public func withToggledSelected(_ peerId: PeerId, peer:Peer, toggle: Bool? = nil) -> SelectPeerPresentation {
        var someFlagsAsNotice: Bool = self.someFlagsAsNotice
        var selectedIds:Set<PeerId> = Set<PeerId>()
        var peers:[PeerId: Peer] = self.peers
        var orderedSelected = self.orderedSelected
        selectedIds.formUnion(selected)
        if selectedIds.contains(peerId), toggle == nil || toggle == false {
            let _ = selectedIds.remove(peerId)
            peers.removeValue(forKey: peerId)
            orderedSelected.removeAll { $0 == peerId }
        } else if !selectedIds.contains(peerId), toggle == nil || toggle == true {
            if limit == 0 || selected.count < limit {
                selectedIds.insert(peerId)
                orderedSelected.append(peerId)
                peers[peerId] = peer
            } else {
                someFlagsAsNotice = !someFlagsAsNotice
            }
        }
        return SelectPeerPresentation(selectedIds, peers: peers, limit: limit, someFlagsAsNotice: someFlagsAsNotice, inputQueryResult: inputQueryResult, comment: comment, multipleSelection: multipleSelection, premiumRequired: premiumRequired, orderedSelected: orderedSelected)
    }
    
}
