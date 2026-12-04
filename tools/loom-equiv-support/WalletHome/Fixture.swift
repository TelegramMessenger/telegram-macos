import Foundation
import LoomCore

struct WalletContext {
    enum FiatCurrency: String, CaseIterable {
        case usd, eur, rub, cny, aed, afn, all, amd, ars, aud, azn, bam, bdt, bgn, bhd, bnd
        case bob, brl, byn, cad, chf, clp, cop, crc, czk, dkk, dop, dzd, egp, etb, gbp, gel, ghs, gtq
        case hkd, hnl, hrk, huf, idr, ils, inr, iqd, irr, isk, jmd, jod, jpy, kes, kgs, krw, kzt, lbp
        case lkr, mad, mdl, mmk, mnt, mop, mur, mvr, mxn, myr, mzn, ngn, nio, nok, npr, nzd, pab, pen
        case php, pkr, pln, pyg, qar, ron, rsd, sar, sek, sgd, syp, thb, tjs, `try`, ttd, twd, tzs
        case uah, ugx, uyu, uzs, vnd, yer, zar
        var code: String { rawValue.uppercased() }
    }
    enum Phase: String { case wallet, empty, creating, restoring, failed }
    struct Fiat {
        let selectedCurrency: FiatCurrency
        let hasRate: Bool
    }
    struct Transaction {
        enum Kind { case transfer, deployContract }
        let presentationId: String
        let title: String
        var isVisibleInWalletHistory = true
        var kind: Kind = .transfer
    }
    struct Collectible {
        enum Kind { case gift, other }
        let address: String
        let kind: Kind
    }
    struct Page<Item> {
        let items: [Item]
        var canLoadMore = false
        var isLoadingMore = false
        var isRefreshing = false
    }
    struct State {
        let phase: Phase
        let fiat: Fiat
        let walletAddress: String?
        let balance: Balance
        let transactions: Page<Transaction>
        let collectibles: Page<Collectible>
    }
    struct Balance { let currentValue: Int64? }
    let stateValue: State
}

func walletCurrencyName(_ currency: WalletContext.FiatCurrency) -> String {
    switch currency {
    case .cad, .aud: return "Dollar"
    case .gbp: return String(repeating: "Long currency name ", count: 4)
    case .jpy: return "\u{05D9}\u{05DF}"
    default: return currency.code
    }
}

struct ExistingBalance { let hasBalance: Bool }
struct WalletHomeState {
    let walletState: WalletContext.State?
    let existingWaltBalance: ExistingBalance?
    let availableEarnings: Int64?
    let previousWalletsBalance: Int64
    let transferMinimumAmount: Int64
    let gaslessDailyTransfers: Int32
    let hasConnectedApps: Bool
    let selectedTab: WalletMainTab
    let hasTwoStepAuth: Bool?
    let isResolvingSigningAccess: Bool
    let continuousTransactionLoading: Bool
    let suppressedCollectibleAddresses: Set<String>
    let accountName = "Alex"
    let hiddenChats = false
    let pendingTransferAnimations: [String: Value]
}

enum WalletHomeLoomMedia {
    static let collectiblePrefix = "wallet.collectible:"
    struct Card {
        let balance: Int64
        let fiatText: String?
        let name: String
        let address: String
    }
}

struct WalletUIEnvironment { let accentLightness: Double }
typealias PeerId = Int64
let walletHomeTransferStars = Value.list([])
let walletHomeTransferSheen = Value.null

func walletFiatText(_ state: WalletContext.State, balance: Int64?) -> String? {
    state.fiat.hasRate ? balance.map { "$" + formatTonAmountText($0, maxDecimalPositions: 2) } : nil
}

func walletTransactionHidingPeer(_ item: WalletContext.Transaction, visibility: Bool) -> WalletContext.Transaction { item }

func walletHomeTransactionRecord(_ transaction: WalletContext.Transaction, elementId: String, walletAddress: String, environment: WalletUIEnvironment, animation: Value?) -> Value {
    .record(["id": .string(elementId), "tx": .string(transaction.presentationId), "title": .string(transaction.title),
             "titleWidth": 200, "date": "9:30 AM", "chip": .list([]), "avatar": "", "subtitle": "", "fx": animation ?? .null])
}

struct WalletHomeTransactionRecordCache {
    func record(_ item: WalletContext.Transaction, elementId: String, walletAddress: String, environment: WalletUIEnvironment, animation: Value?) -> Value {
        walletHomeTransactionRecord(item, elementId: elementId, walletAddress: walletAddress, environment: environment, animation: animation)
    }
    func prune(keeping: Set<String>) {}
}

public func walletHomeFixture(phase: String? = "wallet", address: String? = "address", balance: Int64? = 12_345_678_901,
                              twoStep: Bool? = nil, signing: Bool = false, lightness: Double = 0.8,
                              walt: Bool? = nil, earnings: Int64? = nil, previous: Int64 = 0,
                              daily: Int32 = 3, minimum: Int64 = 1, apps: Bool = false, currency: String = "USD", hasRate: Bool = true,
                              titles: [String] = [], more: Bool = false, loading: Bool = false, continuous: Bool = false,
                              collectiblesTab: Bool = false, gifts: [Bool] = [], suppress: Set<String> = [],
                              moreCollectibles: Bool = false, refreshing: Bool = false, loadingCollectibles: Bool = false,
                              collapse: [CGFloat] = [], animatedId: String? = nil, hiddenRows: Bool = false, publishesHome: Bool = true) -> (functions: [String: Value], headers: [String: [Value]]) {
    var rows = titles.enumerated().map { i, title in WalletContext.Transaction(presentationId: String(min(i, 1)), title: title) }
    if hiddenRows {
        rows.insert(.init(presentationId: "1", title: "Hidden", isVisibleInWalletHistory: false), at: 0)
        rows.append(.init(presentationId: "deploy", title: "Deploy", kind: .deployContract))
    }
    let collectibles = gifts.enumerated().map { i, gift in WalletContext.Collectible(address: "item-\(i)", kind: gift ? .gift : .other) }
    let current = WalletContext.State(phase: phase.flatMap(WalletContext.Phase.init(rawValue:)) ?? .empty,
                                      fiat: .init(selectedCurrency: WalletContext.FiatCurrency(rawValue: currency.lowercased()) ?? .usd, hasRate: hasRate),
                                      walletAddress: address, balance: .init(currentValue: balance),
                                      transactions: .init(items: rows, canLoadMore: more, isLoadingMore: loading),
                                      collectibles: .init(items: collectibles, canLoadMore: moreCollectibles, isLoadingMore: loadingCollectibles, isRefreshing: refreshing))
    let pending: Value = .record(["phase": "pending", "reduced": true, "flight": false, "moves": true, "w": 360, "h": 68])
    let state = WalletHomeState(walletState: phase == nil ? nil : current, existingWaltBalance: walt.map(ExistingBalance.init),
                                availableEarnings: earnings, previousWalletsBalance: previous, transferMinimumAmount: minimum,
                                gaslessDailyTransfers: daily, hasConnectedApps: apps, selectedTab: collectiblesTab ? .collectibles : .transactions,
                                hasTwoStepAuth: twoStep, isResolvingSigningAccess: signing, continuousTransactionLoading: continuous,
                                suppressedCollectibleAddresses: suppress, pendingTransferAnimations: animatedId.map { [$0: pending] } ?? [:])
    let session = WalletHomeLoomSession(walletContext: .init(stateValue: current), state: state)
    var functions: [String: Value] = ["walletHome.menu": session.menu(), "walletHome.shimmer": false]
    if publishesHome {
        functions["walletHome.state"] = WalletHomeLoomSession.record(state, environment: WalletUIEnvironment(accentLightness: lightness), accountPeerId: 1).value
    }
    return (functions, session.headerUpdates(collapse))
}
