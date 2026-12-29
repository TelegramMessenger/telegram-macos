struct BrowserAttachMenu {
    var isInstalled: Bool?
    private var isChanging = false

    var item: String {
        isChanging ? "none" : isInstalled.map { $0 ? "remove" : "install" } ?? "none"
    }

    mutating func start(install: Bool) -> Bool {
        guard item == (install ? "install" : "remove") else { return false }
        isChanging = true
        return true
    }

    mutating func finish(install: Bool, accepted: Bool) {
        isChanging = false
        if accepted { isInstalled = install }
    }
}
