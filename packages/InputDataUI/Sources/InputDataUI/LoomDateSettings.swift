import Foundation
import LoomCore
import FoundationUtils

public enum LoomDateSettings {
    public static var value: Value {
        .record([
            "h12": .bool(DateUtils.uses12hFormat()),
            "monthFirst": .bool(DateUtils.monthFirst()),
            "separator": .string(DateUtils.dateSeparator()),
        ])
    }
}
