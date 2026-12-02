struct EmojiSectionEqualityFixture: Equatable {
    typealias Section = EmojiSectionEqualityFixture
    var info = 0
    var installed = false
    var items: [Int] = []
    var dict: [Int: Int] = [:]
    var groupEmojiPack = false
    var isBig = false
        static func ==(lhs: Section, rhs: Section) -> Bool {
            if lhs.info != rhs.info {
                return false
            }
            if lhs.installed != rhs.installed {
                return false
            }
            if lhs.items != rhs.items {
                return false
            }
            if lhs.dict.count != rhs.dict.count {
                return false
            }
            if lhs.groupEmojiPack != rhs.groupEmojiPack {
                return false
            }
            if lhs.isBig != rhs.isBig {
                return false
            }
            return true
        }
}
