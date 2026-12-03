import TelegramContext
import TelegramTheme
import TelegramUtils
import InputDataUI
import Cocoa
import TGUIKit
import SwiftSignalKit
import Postbox
import TelegramCore
import WalletContext
import Localization
import AppAnalytics
import HiddenChats

private let walletExpandedPeersLimit = 30

func walletRecipientIsEligiblePeer(_ peer: EnginePeer, accountPeerId: PeerId) -> Bool {
    guard case let .user(user) = peer else {
        return false
    }
    return user.canBeDirectRecipient(accountPeerId: accountPeerId)
}

func walletRecipientSearchPeers(local: [EnginePeer], remote: [EnginePeer]) -> [EnginePeer] {
    var seen = Set<PeerId>()
    return (local + remote).filter { seen.insert($0.id).inserted }
}

func walletSendIsTonDomainCandidate(_ value: String) -> Bool {
    let value = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    return (value.hasSuffix(".ton") || value.hasSuffix(".t.me")) && value.count > 4 && !value.contains(" ")
}

@available(macOS 10.15, *)
func walletNeedsRecipientResolution(_ value: String) -> Bool {
    return WalletContext.transferAddress(from: value) != nil || walletSendIsTonDomainCandidate(value)
}

@available(macOS 10.15, *)
enum WalletRecipientMode: Equatable {
    case transfer
    case collectible(WalletContext.Collectible)

    func giftForMove(restrictsTrading: Bool) -> (collectible: WalletContext.Collectible, slug: String)? {
        guard !restrictsTrading, case let .collectible(collectible) = self,
              collectible.kind == .gift, let slug = collectible.giftSlug else {
            return nil
        }
        return (collectible, slug)
    }
}

@available(macOS 10.15, *)
enum WalletRecipientDestination: Equatable {
    case send(address: String, publicKey: Data?)
    case collectiblePreview(address: String, collectible: WalletContext.Collectible)
}

@available(macOS 10.15, *)
func walletRecipientDestination(mode: WalletRecipientMode, address: String, publicKey: Data?) -> WalletRecipientDestination {
    switch mode {
    case .transfer:
        return .send(address: address, publicKey: publicKey)
    case let .collectible(collectible):
        return .collectiblePreview(address: address, collectible: collectible)
    }
}

func walletRecipientPeerAddress(_ addresses: [WalletUserAddress], peerId: PeerId) -> String? {
    guard let entry = addresses.first(where: { $0.userId == peerId }) else {
        return nil
    }
    let address = entry.address.trimmingCharacters(in: .whitespacesAndNewlines)
    return address.isEmpty ? nil : address
}

@available(macOS 10.15, *)
struct WalletRecipientState: Equatable {
    var address: String = ""
    var resolved: WalletContext.ResolvedTransferRecipient? = nil
    var owner: WalletAddressOwner? = nil
    var isResolving: Bool = false
    var resolveFailed: Bool = false
    var resolveRevision: Int = 0
    var recentPeers: [EnginePeer]? = nil
    var isSearchingLocalPeers: Bool = false
    var isSearchingRemotePeers: Bool = false
    var localSearchResults: [EnginePeer] = []
    var remoteSearchResults: [EnginePeer] = []
    var peerAddresses: [PeerId: String] = [:]
    var resolvingPeerId: PeerId? = nil

    var isSearching: Bool {
        return isSearchingLocalPeers || isSearchingRemotePeers
    }

    mutating func beginSearch(_ query: String) -> Bool {
        let searches = !query.isEmpty && WalletContext.transferAddress(from: query) == nil && !walletSendIsTonDomainCandidate(query)
        if !searches || recipientQuery(self).isEmpty {
            localSearchResults = []
            remoteSearchResults = []
        }
        isSearchingLocalPeers = searches
        isSearchingRemotePeers = searches
        return searches
    }

    mutating func finishLocalSearch(_ peers: [EnginePeer]) {
        localSearchResults = peers
        isSearchingLocalPeers = false
    }

    mutating func finishRemoteSearch(_ peers: [EnginePeer]) {
        remoteSearchResults = peers
        isSearchingRemotePeers = false
    }
}

func walletPeerStatus(_ peer: EnginePeer, addresses: [PeerId: String]) -> String? {
    if let username = peer.addressName, !username.isEmpty {
        return "@\(username)"
    }
    if let address = addresses[peer.id] {
        return formatTonAddress(address)
    }
    return nil
}

@available(macOS 10.15, *)
private func recipientQuery(_ state: WalletRecipientState) -> String {
    return state.address.trimmingCharacters(in: .whitespacesAndNewlines)
}

@available(macOS 10.15, *)
func walletMatchingPeers(_ state: WalletRecipientState) -> [EnginePeer] {
    guard state.resolved == nil else {
        return []
    }
    let peers = recipientQuery(state).isEmpty ? state.recentPeers ?? [] : walletRecipientSearchPeers(local: state.localSearchResults, remote: state.remoteSearchResults)
    var seen = Set<PeerId>()
    return Array(peers.filter { seen.insert($0.id).inserted }.prefix(walletExpandedPeersLimit))
}

@available(macOS 10.15, *)
func walletShowsNoRecipientResults(_ state: WalletRecipientState) -> Bool {
    guard state.resolved == nil, !state.isResolving, state.resolveFailed, !state.isSearching else {
        return false
    }
    guard !recipientQuery(state).isEmpty else {
        return false
    }
    return walletMatchingPeers(state).isEmpty
}

@available(macOS 10.15, *)
func walletRecipientAddressLooksInvalid(_ state: WalletRecipientState) -> Bool {
    guard state.address.count >= walletAddressLength, isValidTonAddress(state.address) else {
        return false
    }
    if walletSendIsTonDomainCandidate(state.address) {
        return false
    }
    return WalletContext.transferAddress(from: state.address) == nil
}

@available(macOS 10.15, *)
func walletRecipientSendOpensChat(hasPeer: Bool, address: String?) -> Bool {
    return hasPeer && address != nil
}

@available(macOS 10.15, *)
public func walletMoveCollectibleToGifts(context: any AccountContextProtocol, environment: WalletUIEnvironment, walletContext: WalletContext, collectible: WalletContext.Collectible?, slug: String, name: String, window: Window) {
    let networkFee: Signal<Int64?, NoError>
    if let address = collectible?.address ?? walletContext.stateValue.collectibles.items.first(where: { $0.giftSlug == slug })?.address {
        networkFee = walletContext.estimateTransferFee(address: address, comment: .none)
        |> map { Optional($0.fee) }
        |> `catch` { _ -> Signal<Int64?, NoError> in .single(nil) }
    } else {
        networkFee = .single(nil)
    }
    guard let confirmation = walletGiftDepositConfirmationController(context: context, environment: environment, networkFee: networkFee, confirmed: {
        _ = showModalProgress(signal: context.engine.payments.depositStarGift(peerId: context.peerId, slug: slug, hideSender: false), for: window).start(next: { payload in
            let collectible = collectible ?? walletContext.stateValue.collectibles.items.first(where: { $0.giftSlug == slug }) ?? WalletContext.Collectible(address: payload.nftAddress, name: name, kind: .gift, giftSlug: slug)
            _ = showModalProgress(signal: walletContext.prepareCollectibleDeposit(collectible: collectible, address: payload.nftAddress, payload: payload.payload, amount: payload.amount), for: window).start(next: { prepared in
                submitWalletTransferDetached(context: context, environment: environment, walletContext: walletContext, prepared: prepared, window: window, recipientName: nil, submitted: {
                    closeAllModals(window: window)
                    environment.showModalText(for: window, text: L.gift.moveToGiftsSuccess, button: L.alert.view, callback: { _ in
                        _ = showModalProgress(signal: context.engine.payments.getUniqueStarGift(slug: slug), for: window).start(next: { gift in
                            environment.openGift(gift)
                        })
                    })
                })
            }, error: { error in
                presentWalletAuthorizationError(environment: environment, error, window: window, fallbackTitle: L.wallet.sendControllerTransferFailedTitle, fallbackText: L.wallet.sendControllerSendFailedInfo)
            })
        }, error: { _ in
            environment.alert(for: window, info: L.unscoped.unknownError)
        })
    }) else {
        environment.alert(for: window, info: L.unscoped.unknownError)
        return
    }
    showModal(with: confirmation, for: window, animationType: .scaleCenter)
}
