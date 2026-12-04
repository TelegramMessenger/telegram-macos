import Cocoa
import SwiftSignalKit

struct PeerId: Hashable {
    let packed: Int64
    init(_ packed: Int64) { self.packed = packed }
    func toInt64() -> Int64 { packed }
}

struct Peer {
    let rawDisplayTitle: String
}

struct Postbox {
    let peers: [PeerId: Peer]
    func getPeer(_ id: PeerId) -> Peer? { peers[id] }
    func transaction<T>(_ f: (Postbox) -> T) -> Signal<T, NoError> { .single(f(self)) }
}

struct StatsDateRange {
    var minDate: Int32 = 1_767_225_600
    var maxDate: Int32 = 1_767_830_400
}

struct StatsValue {
    var current: Double = 0
    var previous: Double = 0
}

public enum StatsGraph: Equatable {
    case OnDemand(token: String)
    case Failed(error: String)
    case Loaded(token: String?, data: String)
    case Empty
}

struct GroupStatsTopPoster {
    let peerId: PeerId
    let messageCount: Int32
    let averageChars: Int32
}

struct GroupStatsTopAdmin {
    let peerId: PeerId
    let deletedCount: Int32
    let kickedCount: Int32
    let bannedCount: Int32
}

struct GroupStatsTopInviter {
    let peerId: PeerId
    let inviteCount: Int32
}

struct GroupStats {
    var period = StatsDateRange()
    var members = StatsValue()
    var messages = StatsValue()
    var viewers = StatsValue()
    var posters = StatsValue()
    var growthGraph: StatsGraph = .Empty
    var membersGraph: StatsGraph = .Empty
    var newMembersBySourceGraph: StatsGraph = .Empty
    var languagesGraph: StatsGraph = .Empty
    var messagesGraph: StatsGraph = .Empty
    var actionsGraph: StatsGraph = .Empty
    var topHoursGraph: StatsGraph = .Empty
    var topWeekdaysGraph: StatsGraph = .Empty
    var topPosters: [GroupStatsTopPoster] = []
    var topAdmins: [GroupStatsTopAdmin] = []
    var topInviters: [GroupStatsTopInviter] = []
}

public final class Window {}

func showModalProgress<T>(signal: Signal<T, NoError>, for window: Window) -> Signal<T, NoError> { signal }

struct ChartsCollection {
    struct Series {
        let name: String
        let color: NSColor
        let values: [Double]
    }

    let axisValues: [Date]
    let chartValues: [Series]

    init(from data: [String: Any]) throws {
        guard let x = data["x"] as? [Double], let y = data["y"] as? [Double] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        axisValues = x.map { Date(timeIntervalSince1970: $0) }
        chartValues = [Series(name: "Total", color: .systemBlue, values: y)]
    }
}

struct FixtureColors {
    var text = NSColor.black
    let redUI = NSColor.red
    let greenUI = NSColor.green
}

struct FixtureTheme {
    var colors = FixtureColors()
}

var theme = FixtureTheme()

enum TextInputAttributes {
    static let embedded = NSAttributedString.Key("embedded")
}

enum FontSize: CGFloat {
    case header = 14
    case small = 11
}

extension NSFont {
    static func medium(_ size: FontSize) -> NSFont { .systemFont(ofSize: size.rawValue, weight: .medium) }
    static func normal(_ size: FontSize) -> NSFont { .systemFont(ofSize: size.rawValue) }
}

extension NSMutableAttributedString {
    func append(string: String, color: NSColor, font: NSFont) -> NSRange {
        let start = length
        append(NSAttributedString(string: string, attributes: [.foregroundColor: color, .font: font]))
        return NSRange(location: start, length: length - start)
    }
}

extension NSAttributedString {
    static func initialize(string: String) -> NSAttributedString { NSAttributedString(string: string) }
}
