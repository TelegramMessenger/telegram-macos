struct EmojiStateEqualityFixture: Equatable {
    typealias State = EmojiStateEqualityFixture
    var search: [String]? = []
    var searchLoading = false
    var availableReactions: [Int] = []
    var color: [Int] = []
    var emojiState: [Int] = []
    var featuredBackgroundIconEmojiItems: [Int] = []
    var featuredChannelStatusEmojiItems: [Int] = []
    var featuredStatusItems: [Int] = []
    var forumTopicItems: [Int] = []
    var iconStatusEmoji: [Int] = []
    var peer: [Int] = []
    var reactionSettings: [Int] = []
    var reactions: [Int] = []
    var recent: [Int] = []
    var recentReactionsItems: [Int] = []
    var recentStatusItems: [Int] = []
    var revealed: [Int] = []
    var searchCategories: [Int] = []
    var searchFiles: [Int] = []
    var searchSections: [Int] = []
    var sections: [Int] = []
    var selectedEmojiCategory: [Int] = []
    var selectedItems: [Int] = []
    var topReactionsItems: [Int] = []
    var uniqueStarGiftsItems: [Int] = []
    static func ==(lhs: State, rhs: State) -> Bool {
        
        if lhs.sections != rhs.sections {
            return false
        }
        if lhs.peer != rhs.peer {
            return false
        }
        if lhs.emojiState != rhs.emojiState {
            return false
        }
        if lhs.revealed != rhs.revealed {
            return false
        }
        if lhs.search != rhs.search || lhs.searchLoading != rhs.searchLoading || lhs.searchFiles != rhs.searchFiles || lhs.searchSections != rhs.searchSections {
            return false
        }
        if lhs.reactions != rhs.reactions {
            return false
        }
        if lhs.recentStatusItems.count != rhs.recentStatusItems.count {
            return false
        }
        if lhs.forumTopicItems.count != rhs.forumTopicItems.count {
            return false
        }
        if lhs.featuredStatusItems.count != rhs.featuredStatusItems.count {
            return false
        }
        if lhs.recentReactionsItems.count != rhs.recentReactionsItems.count {
            return false
        }
        if lhs.topReactionsItems.count != rhs.topReactionsItems.count {
            return false
        }
        if lhs.uniqueStarGiftsItems.count != rhs.uniqueStarGiftsItems.count {
            return false
        }
        if lhs.recent != rhs.recent {
            return false
        }
        if lhs.reactionSettings != rhs.reactionSettings {
            return false
        }
        if lhs.iconStatusEmoji.count != rhs.iconStatusEmoji.count {
            return false
        }
        if lhs.selectedItems != rhs.selectedItems {
            return false
        }
        if lhs.searchCategories != rhs.searchCategories {
            return false
        }
        if lhs.selectedEmojiCategory != rhs.selectedEmojiCategory {
            return false
        }
        if lhs.featuredBackgroundIconEmojiItems != rhs.featuredBackgroundIconEmojiItems {
            return false
        }
        if lhs.featuredChannelStatusEmojiItems != rhs.featuredChannelStatusEmojiItems {
            return false
        }
        if lhs.color != rhs.color {
            return false
        }
        if lhs.availableReactions != rhs.availableReactions {
            return false
        }
        
        return true
    }
    
}
