public enum LinkHooks {
    public static var openExternalLink: (String, Bool) -> Void = { _, _ in }
    public static var makeLink: (String, Bool) -> Any = { link, _ in link }
}
