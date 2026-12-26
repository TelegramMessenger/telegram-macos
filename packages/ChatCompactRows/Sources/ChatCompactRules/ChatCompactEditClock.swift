import Foundation

public enum ChatCompactEditClock {
    public static func date(editedAt: Int32, timeDifference: TimeInterval) -> Date {
        Date(timeIntervalSince1970: TimeInterval(editedAt) - timeDifference)
    }

    public static func second(editedAt: Int32, timeDifference: TimeInterval) -> Int32 {
        Int32(clamping: Int64(date(editedAt: editedAt, timeDifference: timeDifference).timeIntervalSince1970.rounded()))
    }
}
