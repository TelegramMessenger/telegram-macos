import Foundation

public enum WalletContext {
    public struct WalletInfo {
        let canSign: Bool
        let canExportPhrase: Bool
        let canEnableBackup: Bool
        let backupEnabled: Bool

        public init(canSign: Bool, canExportPhrase: Bool, canEnableBackup: Bool, backupEnabled: Bool) {
            self.canSign = canSign
            self.canExportPhrase = canExportPhrase
            self.canEnableBackup = canEnableBackup
            self.backupEnabled = backupEnabled
        }

        var canRevealPhrase: Bool { canSign || canExportPhrase }
    }

    public enum Phase {
        case restoring, creating, empty, failed
        case wallet(WalletInfo)
    }

    struct State {
        let phase: Phase
    }

    public struct PreviousWallet {
        let id: String
        let address: String
        let balance: Int64?
        let lastUsedAt: Int32

        public init(_ id: String, _ address: String, _ balance: Int64?, _ lastUsedAt: Int32) {
            self.id = id
            self.address = address
            self.balance = balance
            self.lastUsedAt = lastUsedAt
        }
    }
}

struct FixtureCalendar {
    private(set) var calendar = Calendar(identifier: .gregorian)
    let today = Date(timeIntervalSince1970: 1_735_718_460)

    init(_ timeZone: TimeZone) {
        calendar.timeZone = timeZone
    }

    var yesterday: Date {
        calendar.date(byAdding: .day, value: -1, to: today)!
    }
}
