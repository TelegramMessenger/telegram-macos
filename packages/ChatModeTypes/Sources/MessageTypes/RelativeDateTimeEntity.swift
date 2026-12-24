import Foundation

enum RelativeDateTimeEntityUnit: Equatable {
    case seconds
    case minutes
    case hours
    case days
}

struct RelativeDateTimeEntityValue: Equatable {
    let isPast: Bool
    let unit: RelativeDateTimeEntityUnit
    let value: Int

    init(date: Int32, timestamp: Int64) {
        let difference = timestamp - Int64(date)
        self.isPast = difference > 0
        let magnitude = abs(difference)
        if magnitude < 60 {
            self.unit = .seconds
            self.value = Int(magnitude)
        } else if magnitude <= 60 * 60 {
            self.unit = .minutes
            self.value = Int(round(Float(magnitude) / 60))
        } else if magnitude <= 24 * 60 * 60 {
            self.unit = .hours
            self.value = Int(round(Float(magnitude) / (60 * 60)))
        } else {
            self.unit = .days
            self.value = Int(round(Float(magnitude) / (24 * 60 * 60)))
        }
    }
}
