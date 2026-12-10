import Foundation
import FoundationUtils
import Localization
import LocalizedDateFormatting

public extension DataSizeStringFormatting {
    
    static var current: DataSizeStringFormatting {
        return DataSizeStringFormatting.init(decimalSeparator: FormatterCache.decimalSeparator, byte: { value in
            return (L.fileSize.b(value), [])
        }, kilobyte: { value in
            return (L.fileSize.kb(value), [])
        }, megabyte: { value in
            return (L.fileSize.mb(value), [])
        }, gigabyte: { value in
            return (L.fileSize.gb(value), [])
        })
    }
}
