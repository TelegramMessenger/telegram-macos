import Cocoa
import FoundationUtils
import InAppSettings
import InputDataUI
import InputView
import Localization
import LoomCore
import LoomTelegram
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils
import TGUIKit

public struct ClosureInviteLinkState: Equatable {
    var isEditing: Bool
    public internal(set) var date: Int32
    public internal(set) var count: Int32
    var tempCount: Int32?
    var tempDate: Int32?
    public internal(set) var requestApproval: Bool
    public internal(set) var title: String?
    public internal(set) var isPublic: Bool = false
    var initialDate: Int32?
    var initialCount: Int32?
    var initialRequestApproval: Bool?
    var initialTitle: String?
    var requestMonthlyFeeState: Updated_ChatTextInputState?

    var hasChanges: Bool {
        return self.editedTitle != nil || self.editedExpireDate != nil || self.editedUsageLimit != nil || self.editedRequestNeeded != nil
    }

    public var editedTitle: String? {
        if (self.title ?? "") == (self.initialTitle ?? "") {
            return nil
        }
        return self.title ?? ""
    }

    public var editedExpireDate: Int32? {
        if self.date == self.initialDate {
            return nil
        }
        return self.date == .max ? 0 : self.date + Int32(Date().timeIntervalSince1970)
    }

    public var editedUsageLimit: Int32? {
        if self.requestApproval {
            return self.editedRequestNeeded == true ? 0 : nil
        }
        if self.count == self.initialCount {
            return nil
        }
        return self.count == .max ? 0 : self.count
    }

    public var editedRequestNeeded: Bool? {
        if self.requestApproval == self.initialRequestApproval {
            return nil
        }
        if self.isPublic, self.count == self.initialCount {
            return nil
        }
        return self.requestApproval
    }

    public var pricing: StarsSubscriptionPricing? {
        if let requestMonthlyFee {
            return .init(period: inviteLinkStarsSubscriptionPeriod, amount: .init(value: requestMonthlyFee, nanos: 0))
        } else {
            return nil
        }
    }

    var requestMonthlyFee: Int64? {
        if let state = self.requestMonthlyFeeState {
            return Int64(state.string)
        } else {
            return nil
        }
    }
}

public enum InviteLinkClosureMode: Equatable {
    case new
    case edit(_ExportedInvitation)

    var title: String {
        switch self {
        case .new:
            return L.editInvitation.newTitle
        case .edit:
            return L.editInvitation.editTitle
        }
    }

    var done: String {
        switch self {
        case .new:
            return L.editInvitation.okCreate
        case .edit:
            return L.editInvitation.okSave
        }
    }
}

enum ClosureInviteLinkLoomLibrary {
    private static let expiryFormatter: DateFormatter = {
        let formatter = makeNewDateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()

    static func initialState(_ mode: InviteLinkClosureMode) -> ClosureInviteLinkState {
        var initialState = ClosureInviteLinkState(isEditing: mode != .new, date: 0, count: 0, requestApproval: false)
        let week: Int32 = 60 * 60 * 24 * 1 * 7
        switch mode {
        case .new:
            initialState.date = .max
            initialState.count = .max
        case let .edit(invitation):
            if invitation.isExpired {
                initialState.date = week
            } else {
                if let expireDate = invitation.expireDate {
                    initialState.date = Int32(TimeInterval(expireDate) - Date().timeIntervalSince1970)
                    initialState.tempDate = initialState.date
                } else {
                    initialState.date = .max
                }
                initialState.initialDate = initialState.date
            }
            initialState.requestApproval = invitation.requestApproval
            initialState.initialRequestApproval = invitation.requestApproval
            initialState.title = invitation.title
            initialState.initialTitle = invitation.title
            if let alreadyCount = invitation.count, let usageLimit = invitation.usageLimit {
                initialState.count = usageLimit - alreadyCount
            } else if let usageLimit = invitation.usageLimit {
                initialState.count = usageLimit
            } else {
                initialState.count = .max
            }
            if initialState.count != .max {
                initialState.tempCount = initialState.count
            }
            initialState.initialCount = initialState.count
            if let pricing = invitation.pricing {
                initialState.requestMonthlyFeeState = .init(inputText: .initialize(string: "\(pricing.amount)"))
            }
        }
        return initialState
    }

    static func state(_ initial: ClosureInviteLinkState) -> [String: Value] {
        let fee = initial.requestMonthlyFeeState?.string
        return [
            "isEditing": .bool(initial.isEditing),
            "expires": .int(Int(initial.date)),
            "uses": .int(Int(initial.count)),
            "tempDate": initial.tempDate.map { .int(Int($0)) } ?? .null,
            "tempCount": initial.tempCount.map { .int(Int($0)) } ?? .null,
            "approval": .bool(initial.requestApproval),
            "name": .string(initial.title ?? ""),
            "feeOn": .bool(fee != nil),
            "fee": .string(fee ?? ""),
        ]
    }

    static func make(context: any AccountContextProtocol, peerId: PeerId) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.inviteEdit])
        libraries.implementSource("inviteEdit.peer") { _, _, update in
            let disposable = (getPeerView(peerId: peerId, postbox: context.account.postbox) |> deliverOnMainQueue).start(next: { peer in
                let isPublic = peer?.addressName.map { !$0.isEmpty } ?? false
                update(.record(["ready": .bool(true), "isPublic": .bool(isPublic)]))
            })
            return { disposable.dispose() }
        }
        libraries.implementSource("inviteEdit.maxFee") { [weak context] _, _, update in
            guard let context else { return {} }
            update(.int(Int(context.appConfiguration.getGeneralValue("stars_subscription_amount_max", orElse: 2500))))
            return {}
        }
        libraries.implement("inviteEdit.usd") { args in
            let amount = Int64(args.first?.asInt ?? 0)
            return .string("~$" + "\(Double(amount) * inviteLinkStarsUSDValue)".prettyCurrencyNumberUsd + "/month")
        }
        libraries.implement("inviteEdit.number") { args in
            .string(Int(args.first?.asInt ?? 0).prettyNumber)
        }
        libraries.implement("inviteEdit.expiry") { args in
            return .string(expiryFormatter.string(from: Date(timeIntervalSinceNow: TimeInterval(args.first?.asInt ?? 0))))
        }
        libraries.implementAction("inviteEdit.pickDate") { args, call in
            guard let event = args.first?.asString else { return }
            let offset = Int32(clamping: args.count > 1 ? args[1].asInt ?? Int(Int32.max) : Int(Int32.max))
            let start = Date(timeIntervalSinceNow: TimeInterval(offset == .max ? Int32.secondsInWeek : offset))
            AppActions.perform(.featureSelectDate, context, (context.window, start, nil, .date(title: L.editInvitation.expiryDate, doneTitle: L.editInvitation.save), nil, { date, _ in
                call.send(event, [.int(Int(Int32(date.timeIntervalSinceNow)))])
            }, nil, nil))
        }
        libraries.implementAction("inviteEdit.pickCount") { args, call in
            guard let event = args.first?.asString else { return }
            let current = args.count > 1 ? args[1].asInt : nil
            guard let modal = NumberSelectorController(context: context, base: current == Int(Int32.max) ? nil : current, title: L.editInvitation.numberOfUsers, placeholder: L.editInvitation.enterNumber, okTitle: L.editInvitation.save, updated: { updated in
                call.send(event, [updated.map { Value.int($0) } ?? Value.null])
            }) else { return }
            showModal(with: modal, for: context.window)
        }
        return libraries
    }

    static func deliver(_ result: Value, initial: ClosureInviteLinkState, save: (ClosureInviteLinkState) -> Void) {
        guard case let .record(fields) = result,
              let title = fields["title"]?.asString,
              let date = fields["date"]?.asInt,
              let count = fields["count"]?.asInt else { return }
        var state = initial
        state.title = title.isEmpty && initial.title == nil ? nil : title
        state.date = Int32(clamping: date)
        state.count = Int32(clamping: count)
        state.requestApproval = fields["approval"]?.isTruthy ?? false
        state.isPublic = fields["isPublic"]?.isTruthy ?? false
        state.requestMonthlyFeeState = fields["fee"]?.asString.map { .init(inputText: .initialize(string: $0)) }
        if state.hasChanges {
            save(state)
        }
    }
}
