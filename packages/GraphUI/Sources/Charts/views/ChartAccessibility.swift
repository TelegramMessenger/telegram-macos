import Cocoa
import Accessibility
import TGUIKit
import GraphCore

struct ChartAccessibilityData {
    struct Series {
        let name: String
        let values: [Double]
    }

    let title: String
    let dates: [Date]
    let series: [Series]

    init(title: String, dates: [Date], series: [Series]) {
        self.title = title
        self.dates = dates
        self.series = series
    }

    init(collection: ChartsCollection, visibility: [Bool], range: ClosedRange<CGFloat>, title: String) {
        let count = collection.axisValues.count
        guard count > 0 else {
            self.init(title: title, dates: [], series: [])
            return
        }
        let lastIndex = CGFloat(count - 1)
        let lower = crop(0, Int((lastIndex * range.lowerBound).rounded(.down)), count - 1)
        let upper = crop(lower, Int((lastIndex * range.upperBound).rounded(.up)), count - 1)
        let series: [Series] = collection.chartValues.enumerated().compactMap { index, chart in
            guard index >= visibility.count || visibility[index], chart.values.count == count else {
                return nil
            }
            return Series(name: chart.name, values: Array(chart.values[lower ... upper]))
        }
        self.init(title: title, dates: Array(collection.axisValues[lower ... upper]), series: series)
    }

    private var isTimeOfDay: Bool {
        guard let last = dates.last else {
            return false
        }
        return last.timeIntervalSince1970 < 24
    }

    private var dateFormatter: DateFormatter {
        let formatter = DateFormatter()
        formatter.timeZone = TimeZone(identifier: "UTC")
        if isTimeOfDay {
            formatter.dateStyle = .none
            formatter.timeStyle = .short
            return formatter
        }
        formatter.dateStyle = .medium
        let isHourly = zip(dates, dates.dropFirst()).contains { $1.timeIntervalSince($0) < 24 * 60 * 60 }
        formatter.timeStyle = isHourly ? .short : .none
        return formatter
    }

    private func describe(_ timestamp: TimeInterval, formatter: DateFormatter) -> String {
        return formatter.string(from: Date(timeIntervalSince1970: isTimeOfDay ? timestamp * 60 * 60 : timestamp))
    }

    var period: String {
        if !title.isEmpty {
            return title
        }
        guard let first = dates.first, let last = dates.last else {
            return ""
        }
        let formatter = self.dateFormatter
        return "\(describe(first.timeIntervalSince1970, formatter: formatter)) – \(describe(last.timeIntervalSince1970, formatter: formatter))"
    }

    private static let numberFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 2
        return formatter
    }()

    static func format(_ value: Double) -> String {
        return numberFormatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }

    var summary: String {
        let formatter = self.dateFormatter
        let parts: [String] = series.compactMap { item in
            guard let highest = item.values.indices.max(by: { item.values[$0] < item.values[$1] }), let lowest = item.values.min() else {
                return nil
            }
            return String(format: localizedString(isTimeOfDay ? "VoiceOver.Chart.SeriesAtTime" : "VoiceOver.Chart.Series"), item.name, ChartAccessibilityData.format(item.values[highest]), describe(dates[highest].timeIntervalSince1970, formatter: formatter), ChartAccessibilityData.format(lowest))
        }
        let body = parts.isEmpty ? [localizedString("VoiceOver.Chart.NoData")] : parts
        return ([period].filter { !$0.isEmpty } + body).joined(separator: ". ")
    }

    @available(macOS 12.0, *)
    var descriptor: AXChartDescriptor {
        let formatter = self.dateFormatter
        let xs = dates.map { $0.timeIntervalSince1970 }
        let ys = series.flatMap { $0.values }
        let xAxis = AXNumericDataAxisDescriptor(title: localizedString("VoiceOver.Chart.Date"), range: (xs.first ?? 0) ... (xs.last ?? 0), gridlinePositions: [], valueDescriptionProvider: { value in
            return self.describe(value, formatter: formatter)
        })
        let yAxis = AXNumericDataAxisDescriptor(title: localizedString("VoiceOver.Chart.Value"), range: (ys.min() ?? 0) ... (ys.max() ?? 0), gridlinePositions: [], valueDescriptionProvider: { value in
            return ChartAccessibilityData.format(value)
        })
        let seriesDescriptors = series.map { item in
            AXDataSeriesDescriptor(name: item.name, isContinuous: true, dataPoints: zip(xs, item.values).map { AXDataPoint(x: $0, y: $1) })
        }
        return AXChartDescriptor(title: title, summary: summary, xAxis: xAxis, yAxis: yAxis, additionalAxes: [], series: seriesDescriptors)
    }
}

@available(macOS 12.0, *)
extension ChartView: AXChart {
    var accessibilityChartDescriptor: AXChartDescriptor? {
        get {
            return accessibilityData?()?.descriptor
        }
        set {
        }
    }
}
