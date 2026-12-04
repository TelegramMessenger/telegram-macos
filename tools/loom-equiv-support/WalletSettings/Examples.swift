import LoomCore
import LoomTelegram
import WalletSettingsFixture

func walletSettingsExamples() -> [ScreenExample] {
    typealias Wallet = WalletContext.PreviousWallet
    func example(_ name: String, _ phase: WalletContext.Phase, _ wallets: [Wallet] = []) -> ScreenExample {
        ScreenExample(name: name, events: ["deleteConfirmed": []]) { log in
            walletSettingsFixture(phase, wallets, environment: log.environment)
        }
    }

    let today: Int32 = 1_735_718_460
    let boundary: Int32 = 1_735_689_660
    let short = Wallet("one", "", nil, today)
    let repeated = "UQ" + String(repeating: "0123456789", count: 5)
    let archive = [
        Wallet("older-duplicate", repeated, 0, 0),
        Wallet("first-tie", String(repeating: "x", count: 24), -1, boundary),
        Wallet("newest", repeated, 1_000_000_000, today),
        Wallet("second-tie", FixtureDomain.strings[3] + "\n" + FixtureDomain.strings[2], 1, boundary),
        Wallet("same-time-duplicate", repeated, 2_000_000_000, today),
        Wallet("empty-address", "", nil, today - 86_400),
        Wallet("one-over-line", String(repeating: "a", count: 24) + "\u{1F469}\u{200D}\u{1F4BB}", .max, .min),
        Wallet("old", "1234", .min, 0),
        Wallet("future", "tomorrow", 1_009_999_999, today + 86_400),
        Wallet("midnight", "UTC midnight", 0, 1_735_689_600),
        Wallet("before-midnight", "UTC midnight minus one", 0, 1_735_689_599),
        Wallet("two-days-ago", "two days ago", nil, today - 172_800)
    ]
    var examples = [
        ScreenExample(name: "awaiting-source") { _ in
            let libraries = LoomTelegramLibraries.registry()
            libraries.implementSource("wallet.settings") { _, _, _ in {} }
            return libraries
        },
        example("restoring", .restoring),
        example("creating-with-archive", .creating, archive),
        example("empty", .empty),
        example("failed", .failed, [short])
    ]
    for sign in FixtureDomain.booleans {
        for export in FixtureDomain.booleans {
            for enable in FixtureDomain.booleans {
                for backup in FixtureDomain.booleans {
                    let info = WalletContext.WalletInfo(canSign: sign, canExportPhrase: export, canEnableBackup: enable, backupEnabled: backup)
                    examples.append(example("wallet-\(sign)-\(export)-\(enable)-\(backup)", .wallet(info), enable ? [short] : []))
                }
            }
        }
    }
    return examples
}
