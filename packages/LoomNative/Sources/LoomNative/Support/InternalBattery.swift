import Foundation

public class InternalBattery {
    public var currentCapacity: Int?
    public var maxCapacity: Int?

    public var charge: Double? {
        get {
            if let current = self.currentCapacity,
               let max = self.maxCapacity {
                return (Double(current) / Double(max)) * 100.0
            }

            return nil
        }
    }
}
