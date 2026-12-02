import Cocoa
import TelegramCore
import TelegramTheme
import TelegramUtils
import LoomNative

public struct ChannelOverviewItem : Equatable {
    public let title: String
    public let value: NSAttributedString

    public init(title: String, value: NSAttributedString) {
        self.title = title
        self.value = value
    }
}

public extension StatsValue {
    var attributedString: NSAttributedString {
        
        let deltaValue = self.current - self.previous
        let deltaCompact = abs(Int(deltaValue)).prettyNumber
        var delta = deltaValue == 0 ? "" : deltaValue > 0 ? " +\(deltaCompact)" : " -\(deltaCompact)"
        var deltaPercentage = 0.0
        if self.previous > 0.0, deltaValue != 0 {
            deltaPercentage = abs(deltaValue / self.previous)
            delta += String(format: " (%.02f%%)", deltaPercentage * 100)
        }
        
        let attr = NSMutableAttributedString()
        
        _ = attr.append(string: Int(self.current).prettyNumber, color: theme.colors.text, font: .medium(.header))
        if !delta.isEmpty {
            _ = attr.append(string: delta, color: deltaValue < 0 ? theme.colors.redUI : theme.colors.greenUI, font: .normal(.small))
        }
        
        return attr

    }
}
public extension StatsPercentValue {
    var attributedString: NSAttributedString {
        let attr = NSMutableAttributedString()

        let deltaPercentage = abs(self.value / self.total)

        _ = attr.append(string: String(format: "%.02f%%", deltaPercentage * 100), color: theme.colors.text, font: .medium(.header))
        
        return attr
    }
}
