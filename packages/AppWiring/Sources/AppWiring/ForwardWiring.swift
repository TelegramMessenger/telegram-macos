import ChatHistoryModel
import EntertainmentUI

extension EmojiesSectionRowItem.SelectedItem {
    public init(source: ChatEmojiSelection.Source, style: ChatEmojiSelection.Style) {
        let nativeSource: Source = switch source {
        case let .builtin(emoji): .builtin(emoji)
        case let .custom(fileId): .custom(fileId)
        }
        let nativeStyle: Selection = switch style {
        case .normal: .normal
        case .transparent: .transparent
        }
        self.init(source: nativeSource, type: nativeStyle)
    }
}
