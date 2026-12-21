public enum ChatEmojiSelection {
    public enum Source: Equatable {
        case builtin(String)
        case custom(Int64)
    }

    public enum Style: Equatable {
        case normal
        case transparent
    }
}
