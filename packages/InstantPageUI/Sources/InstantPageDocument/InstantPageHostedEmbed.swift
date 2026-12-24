package struct InstantPageHostedEmbed {
    package let url: String?
    package let html: String?
    package let enableScrolling: Bool

    package init(url: String?, html: String?, enableScrolling: Bool) {
        self.url = url
        self.html = html
        self.enableScrolling = enableScrolling
    }
}
