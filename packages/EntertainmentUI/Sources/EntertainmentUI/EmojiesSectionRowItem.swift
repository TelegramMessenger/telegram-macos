public enum EmojiesSectionRowItem {
    public struct SelectedItem : Equatable {
        public enum Selection: String {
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
    }
}
