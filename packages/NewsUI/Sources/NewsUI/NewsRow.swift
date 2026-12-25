import NewsRules

extension NewsRow {
    var feedPost: NewsPost? {
        if let item = self as? NewsPostRowItem {
            return item.post
        }
        if let panel = self as? NewsPostFeedbackRowItem {
            return panel.post
        }
        return nil
    }
}
