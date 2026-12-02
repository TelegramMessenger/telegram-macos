import Foundation
import Postbox
import TelegramCore

public enum EmojiesSectionRowItem {
    public struct SelectedItem : Equatable {
        public enum Selection : Equatable {
            case normal
            case transparent
        }
        public enum Source : Equatable {
            case builtin(String)
            case custom(Int64)
        }
        public let source : Source
        public let type: Selection
        public let index: Int?
        public init(source: Source, type: Selection, index: Int? = nil) {
            self.source = source
            self.type = type
            self.index = index
        }

        public func isEqual(to file: TelegramMediaFile) -> Bool {
            switch self.source {
            case let .custom(fileId):
                return file.fileId.id == fileId
            case let .builtin(emoji):
                return file.stickerText == emoji
            }
        }
    }
}
