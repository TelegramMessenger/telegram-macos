import AppKit

public enum FixtureFontSize { case text }
extension NSFont {
    public static func normal(_ size: FixtureFontSize) -> NSFont { .systemFont(ofSize: 13) }
    public static func bold(_ size: FixtureFontSize) -> NSFont { .boldSystemFont(ofSize: 13) }
    static func medium(_ size: FixtureFontSize) -> NSFont { .systemFont(ofSize: 13, weight: .medium) }
}
public enum presentation {
    public enum colors { public static let grayText = NSColor.gray }
}
enum theme {
    enum contentFilter {
        static func apply(rgb: UInt32) -> UInt32 { rgb }
    }
}
struct StarGift: Equatable {
    struct Gift: Equatable {
        struct Background: Equatable { let centerColor: Int32; let edgeColor: Int32 }
        struct Availability: Equatable { let remains: Int; let total: Int }
        struct File: Equatable {
            struct ID: Equatable { let id: Int }
            let fileId = ID(id: 42)
        }
        var title: String?
        let file = File()
        var availability: Availability? = .init(remains: 7, total: 20)
        var auctionGiftsPerRound: Int32? = 2
        var auctionStartDate: Int32? = 110
        var background: Background?
        var upgradeVariantsCount: Int32?
    }
    var generic: Gift?
}
enum GiftAuctionContext {
    enum State {
        enum Round: Equatable {
            case generic(Int32, Int32)
            case extendable(Int32, Int32, Int32, Int32)
            var num: Int32 {
                switch self { case let .generic(n, _), let .extendable(n, _, _, _): return n }
            }
            var duration: Int32 {
                switch self { case let .generic(_, d), let .extendable(_, d, _, _): return d }
            }
        }
        enum AuctionState: Equatable {
            case ongoing(Int, Int32, Int32, Int, [Int], [Int], Int, Int, Int32, Int32, [Round], Int)
            case finished(Int32, Int32, Int64, Int?, Int?, String?)
        }
    }
}
func stringForFullDate(timestamp: Int32) -> String { "Date \(timestamp)" }
func autoremoveLocalized(_ duration: Int) -> String { "\(duration) seconds" }
func formatDHm(from seconds: Int32) -> String { "\(seconds)s" }
