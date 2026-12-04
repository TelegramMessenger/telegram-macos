import Cocoa
import Foundation
import TGUIKit
import Localization
import TelegramContext
import TelegramUtils
import TelegramTheme
import InputDataUI
import ShortPeerRow
import InAppSettings
import ColorPalette
import DateUtils
import TelegramIconsTheme
import InputView
import InputTextView
import SwiftSignalKit
import Postbox
import TelegramCore
import AppAnalytics

public struct _ExportedInvitation : Equatable {
    public var link: String
    public var title: String?
    public var isPermanent: Bool
    public var requestApproval: Bool
    public var isRevoked: Bool
    public var adminId: PeerId
    public var date: Int32
    public var startDate: Int32?
    public var expireDate: Int32?
    public var usageLimit: Int32?
    public var count: Int32?
    public var requestedCount: Int32?
    public var pricing: StarsSubscriptionPricing?

    public init(link: String, title: String?, isPermanent: Bool, requestApproval: Bool, isRevoked: Bool, adminId: PeerId, date: Int32, startDate: Int32?, expireDate: Int32?, usageLimit: Int32?, count: Int32?, requestedCount: Int32?, pricing: StarsSubscriptionPricing? = nil) {
        self.link = link
        self.title = title
        self.isPermanent = isPermanent
        self.requestApproval = requestApproval
        self.isRevoked = isRevoked
        self.adminId = adminId
        self.date = date
        self.startDate = startDate
        self.expireDate = expireDate
        self.usageLimit = usageLimit
        self.count = count
        self.requestedCount = requestedCount
        self.pricing = pricing
    }

    public var invitation: ExportedInvitation {
        return .link(link: link, title: title, isPermanent: isPermanent, requestApproval: requestApproval, isRevoked: isRevoked, adminId: adminId, date: date, startDate: startDate, expireDate: expireDate, usageLimit: usageLimit, count: count, requestedCount: requestedCount, pricing: pricing)
    }
    
    public static func initialize(_ inivitation: ExportedInvitation) -> _ExportedInvitation? {
        switch inivitation {
        case .link(let link, let title, let isPermanent, let requestApproval, let isRevoked, let adminId, let date, let startDate, let expireDate, let usageLimit, let count, let requestedCount, let pricing):
            return .init(link: link, title: title, isPermanent: isPermanent, requestApproval: requestApproval, isRevoked: isRevoked, adminId: adminId, date: date, startDate: startDate, expireDate: expireDate, usageLimit: usageLimit, count: count, requestedCount: requestedCount, pricing: pricing)
        case .publicJoinRequest:
            return nil
        }
    }
}

public extension _ExportedInvitation {
    var isExpired: Bool {
        if let expiryDate = expireDate {
            if expiryDate < Int32(CFAbsoluteTimeGetCurrent() + NSTimeIntervalSince1970) {
                return true
            }
        }
        return false
    }
    var isLimitReached: Bool {
        if let usageLimit = usageLimit, let count = count {
            if usageLimit == count {
                return true
            }
        }
        return false
    }
    
    func withUpdatedIsRevoked(_ isRevoked: Bool) -> _ExportedInvitation {
        return _ExportedInvitation(link: self.link, title: self.title, isPermanent: self.isPermanent, requestApproval: self.requestApproval, isRevoked: isRevoked, adminId: self.adminId, date: self.date, startDate: self.startDate, expireDate: self.expireDate, usageLimit: self.usageLimit, count: self.count, requestedCount: self.requestedCount)
    }
}

public extension ExportedInvitation {
    var _invitation: _ExportedInvitation? {
        return _ExportedInvitation.initialize(self)
    }
}

public final class InviteLinkPeerManager {
    
    public struct State : Equatable {
        
        public var list: [_ExportedInvitation]?
        public var next: _ExportedInvitation?
        public var creators:[ExportedInvitationCreator]?
        public var totalCount: Int32
        public var activeLoaded: Bool
        public var revokedList: [_ExportedInvitation]?
        public var nextRevoked: _ExportedInvitation?
        public var totalRevokedCount: Int32
        public var revokedLoaded: Bool
        public var effectiveCount: Int32 {
            return totalCount + (self.creators?.reduce(0, { current, value in
                return current + value.count
            }) ?? 0)
        }

        public static var `default`: State {
            return State(list: nil, next: nil, creators: nil, totalCount: 0, activeLoaded: false, revokedList: nil, nextRevoked: nil, totalRevokedCount: 0, revokedLoaded: false)
        }
    }
    
    public let context: any AccountContextProtocol
    public let peerId: PeerId
    public let adminId: PeerId?
    private let listDisposable = DisposableDict<Bool>()
    private let loadCreatorsDisposable = MetaDisposable()
    private let stateValue: Atomic<State> = Atomic(value: State.default)
    private let statePromise = ValuePromise(State.default, ignoreRepeated: true)
    private func updateState(_ f: (State) -> State) {
        statePromise.set(stateValue.modify (f))
    }
    
    public var state: Signal<State, NoError> {
        return self.statePromise.get()
    }
    
    deinit {
        listDisposable.dispose()
        loadCreatorsDisposable.dispose()
        updateAdminsDisposable.dispose()
    }
    
    private let updateAdminsDisposable = MetaDisposable()
    public init(context: any AccountContextProtocol, peerId: PeerId, adminId: PeerId? = nil) {
        self.context = context
        self.peerId = peerId
        self.adminId = adminId
        self.loadNext()
        self.loadNext(true)
        if adminId == nil {
            self.loadCreators()
            let (disposable, _) = context.peerChannelMemberCategoriesContextsManager.admins(peerId: peerId, updated: { [weak self] _ in
                self?.loadCreators()
            })
            updateAdminsDisposable.set(disposable)
        }
        
    }
    
    public func createPeerExportedInvitation(title: String?, expireDate: Int32?, usageLimit: Int32?, requestNeeded: Bool? = nil, pricing: StarsSubscriptionPricing? = nil) -> Signal<_ExportedInvitation?, NoError> {
        let context = self.context
        let peerId = self.peerId
        return Signal { [weak self] subscriber in
            let signal = context.engine.peers.createPeerExportedInvitation(peerId: peerId, title: title, expireDate: expireDate, usageLimit: usageLimit, requestNeeded: requestNeeded, subscriptionPricing: pricing) |> deliverOnMainQueue
            let disposable = signal.start(next: { [weak self] value in
                self?.updateState { state in
                    var state = state
                    state.list = state.list ?? []
                    if let value = value?._invitation {
                        state.list?.insert(value, at: 0)
                        state.totalCount += 1
                    }
                    return state
                }
                
                subscriber.putNext(value?._invitation)
                subscriber.putCompletion()
            })
            return disposable
        }
    }
    
    public func editPeerExportedInvitation(link: _ExportedInvitation, title: String?, expireDate: Int32?, usageLimit: Int32?, requestNeeded: Bool? = nil) -> Signal<NoValue, EditPeerExportedInvitationError> {
        let context = self.context
        let peerId = self.peerId
        return Signal { [weak self] subscriber in
            let signal = context.engine.peers.editPeerExportedInvitation(peerId: peerId, link: link.link, title: title, expireDate: expireDate, usageLimit: usageLimit, requestNeeded: requestNeeded)
            let disposable = signal.start(next: { [weak self] value in
                self?.updateState { state in
                    var state = state
                    state.list = state.list ?? []
                    if let value = value?._invitation, let index = state.list?.firstIndex(where: { $0.link == value.link }) {
                        state.list?[index] = value
                    }
                    return state
                }
                subscriber.putCompletion()
            }, error: { error in
                subscriber.putError(error)
            })
            return disposable
        }
    }

    public func revokePeerExportedInvitation(link: _ExportedInvitation) -> Signal<NoValue, RevokePeerExportedInvitationError> {
        let context = self.context
        let peerId = self.peerId
        return Signal { [weak self] subscriber in
            
            let signal: Signal<RevokeExportedInvitationResult?, RevokePeerExportedInvitationError>
            signal = context.engine.peers.revokePeerExportedInvitation(peerId: peerId, link: link.link)
            let disposable = signal.start(next: { [weak self] value in
                self?.updateState { state in
                    var state = state
                    state.list = state.list ?? []
                    if let value = value {
                        switch value {
                        case let .update(link):
                            if let link = link._invitation {
                                state.revokedList = state.revokedList ?? []
                                state.list!.removeAll(where: { $0.link == link.link})
                                state.revokedList?.append(link)
                                state.revokedList?.sort(by: { $0.date < $1.date })
                                state.totalCount -= 1
                            }
                        case let .replace(link, new):
                            if let link = link._invitation, let new = new._invitation {
                                let link = link.withUpdatedIsRevoked(true)
                                state.revokedList = state.revokedList ?? []
                                state.list!.removeAll(where: { $0.link == link.link})
                                state.list!.insert(new, at: 0)
                                state.revokedList?.insert(link, at: 0)
                                state.revokedList?.sort(by: { $0.date > $1.date })
                            }
                        }

                    }
                    
                    return state
                }
                subscriber.putCompletion()
            }, error: { error in
                subscriber.putError(error)
            })
            return disposable
        }
    }

    public func deletePeerExportedInvitation(link: _ExportedInvitation) -> Signal<Never, DeletePeerExportedInvitationError> {
        let context = self.context
        let peerId = self.peerId
        return Signal { [weak self] subscriber in
            let signal = context.engine.peers.deletePeerExportedInvitation(peerId: peerId, link: link.link)
            let disposable = signal.start(error: { error in
                subscriber.putError(error)
            }, completed: { [weak self] in
                self?.updateState { state in
                    var state = state
                    state.revokedList = state.revokedList ?? []
                    state.revokedList?.removeAll(where: { $0.link == link.link })
                    state.totalRevokedCount -= 1
                    return state
                }
                subscriber.putCompletion()
            })
            return disposable
        }
    }
    
    public func deleteAllRevokedPeerExportedInvitations() -> Signal<Never, NoError> {
        let context = self.context
        let peerId = self.peerId
        return Signal { [weak self] subscriber in
            let signal = context.engine.peers.deleteAllRevokedPeerExportedInvitations(peerId: peerId, adminId: self?.adminId ?? context.peerId)
            let disposable = signal.start(completed: {
                self?.updateState { state in
                    var state = state
                    state.revokedList?.removeAll()
                    state.totalRevokedCount = 0
                    state.nextRevoked = nil
                    state.revokedLoaded = true
                    return state
                }
                subscriber.putCompletion()
            })
            return disposable
        }
    }

    public func loadCreators() {
        let signal = context.engine.peers.peerExportedInvitationsCreators(peerId: peerId) |> deliverOnMainQueue
        loadCreatorsDisposable.set(signal.start(next: { [weak self] creators in
            self?.updateState { state in
                var state = state
                state.creators = creators
                return state
            }
        }))
    }

    
    public func loadNext(_ forceLoadRevoked: Bool = false) {
        
        let revoked = forceLoadRevoked ? true : stateValue.with { $0.activeLoaded }
        
        if stateValue.with({ revoked ? !$0.revokedLoaded : !$0.activeLoaded }) {
            let offsetLink: _ExportedInvitation? = stateValue.with { state in
                if revoked {
                    return state.nextRevoked
                } else {
                    return state.next
                }
            }
            
            let signal = context.engine.peers.direct_peerExportedInvitations(peerId: peerId, revoked: revoked, adminId: self.adminId, offsetLink: offsetLink?.invitation) |> deliverOnMainQueue
            self.listDisposable.set(signal.start(next: { [weak self] list in
                self?.updateState { state in
                    var state = state
                    if revoked {
                        state.revokedList = (state.revokedList ?? []) + (list?.list?.compactMap { $0._invitation } ?? [])
                        state.totalRevokedCount = list?.totalCount ?? 0
                        state.revokedLoaded = state.revokedList?.count == Int(state.totalRevokedCount)
                        state.nextRevoked = state.revokedList?.last
                    } else {
                        state.list = (state.list ?? []) + (list?.list?.compactMap { $0._invitation } ?? [])
                        state.totalCount = list?.totalCount ?? 0
                        state.activeLoaded = state.list?.count == Int(state.totalCount)
                        state.next = state.list?.last
                    }
                    return state
                }
            }), forKey: revoked)
        }
        
    }
    
    private struct CachedKey : Hashable {
        let string: String
        let requested: Bool
    }
    private var cachedImporters:[CachedKey : PeerInvitationImportersContext] = [:]
    
    public func importer(for link: _ExportedInvitation) -> (joined: PeerInvitationImportersContext, requested: PeerInvitationImportersContext) {
        let joined = self.cachedImporters[.init(string: link.link, requested: false)]
        let requested = self.cachedImporters[.init(string: link.link, requested: true)]

        if let requested = requested, let joined = joined {
            return (joined: joined, requested: requested)
        } else {
            let joined = context.engine.peers.peerInvitationImporters(peerId: peerId, subject: .invite(invite: link.invitation, requested: false))
            let requested = context.engine.peers.peerInvitationImporters(peerId: peerId, subject: .invite(invite: link.invitation, requested: true))
            self.cachedImporters[.init(string: link.link, requested: false)] = joined
            self.cachedImporters[.init(string: link.link, requested: true)] = requested
            return (joined: joined, requested: requested)
        }
    }
}
