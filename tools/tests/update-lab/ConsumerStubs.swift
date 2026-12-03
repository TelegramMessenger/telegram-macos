import Cocoa
import Sparkle

@dynamicMemberLookup
struct Labels {
    subscript(dynamicMember name: String) -> String { name }
}
func strings() -> Labels { Labels() }
struct Theme { let colors = Labels() }
let theme = Theme()
enum RowKind { case normal, none, singleItem, textBottomItem, textTopItem }
enum RowText { case plain(String) }
struct InputDataIdentifier { init(_ value: String) {} }
struct InputDataGeneralData {
    init(name: String, color: String, icon: String?, type: RowKind, viewType: RowKind, action: (() -> Void)?) {}
}
struct InputDataGeneralTextData {
    init(color: String = "", detectBold: Bool, viewType: RowKind) {}
}
struct GeneralTextRowItem {
    init(_ size: Int, stableId: Int, text: String, textColor: String, fontSize: Int, isTextSelectable: Bool, viewType: RowKind) {}
}
enum InputDataEntry {
    case sectionId(Int32, type: RowKind)
    case general(sectionId: Int32, index: Int32, value: RowKind, error: String?, identifier: InputDataIdentifier, data: InputDataGeneralData)
    case desc(sectionId: Int32, index: Int32, text: RowText, data: InputDataGeneralTextData)
    case custom(sectionId: Int32, index: Int32, value: RowKind, identifier: InputDataIdentifier, equatable: Int?, comparable: Int?, item: (Int, Int) -> GeneralTextRowItem)
}
extension String {
    static func prettySized(with value: Int, forceDecimal: Bool = false) -> String { String(value) }
}
extension SUAppcastItem {
    var versionTitle: String { displayVersionString }
    var updateText: String { itemDescription ?? "" }
}
