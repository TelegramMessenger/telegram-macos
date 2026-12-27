package struct InstantPageHostedEmbed {
    package let url: String?, html: String?, site: String, enableScrolling: Bool

    package init(url: String?, html: String?, site: String, enableScrolling: Bool) {
        (self.url, self.html, self.site, self.enableScrolling) = (url, html, site, enableScrolling)
    }
}
