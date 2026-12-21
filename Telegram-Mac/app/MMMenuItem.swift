import Cocoa

class MMMenuItem: NSMenuItem {
    override var title: String {
        get { identifier.map { _NSLocalizedString("\($0.rawValue).title") } ?? super.title }
        set { super.title = newValue }
    }
}

class MMMenu: NSMenu {
    override var title: String {
        get { identifier.map { _NSLocalizedString("\($0.rawValue).title") } ?? super.title }
        set { super.title = newValue }
    }
}
