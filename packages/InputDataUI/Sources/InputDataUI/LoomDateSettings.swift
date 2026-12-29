import Foundation
import LoomCore
import FoundationUtils

public enum LoomDateSettings {
    public static var value: Value {
        let date = DateUtils.shortDate
        return .record(["h12": .bool(DateUtils.uses12hFormat()), "yearFirst": .bool(date.yearFirst), "monthFirst": .bool(date.monthFirst),
                        "separator": .string(date.separator), "suffix": .string(date.suffix),
                        "firstWeekday": .int(DateUtils.firstWeekday)])
    }
}
