import Cocoa
import TGUIKit
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramContext
import InputDataUI

open class ContactsController<Context: AccountContextProtocol>: PeersListController<Context> {

    private var contactsList: LoomScreenController?
    private let contactsLayoutDisposable = MetaDisposable()

    open override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        contactsList?.viewDidAppear(animated)
    }

    open override func becomeFirstResponder() -> Bool? {
        return false
    }

    open override func viewDidLoad() {
        super.viewDidLoad()
        let sort = stateUpdater |> map { $0.contactsSort } |> distinctUntilChanged
        guard let list = ContactsListController(context: context, sort: sort, navigation: { [weak self] in self?.navigationController }) else {
            readyOnce()
            return
        }
        contactsList = list
        list.isEmbeddedPage = true
        list.navigationController = navigationController
        list.loadViewIfNeeded()
        ContactsListLoomLibrary.installDropTargets(on: list)
        let opensOnPress = stateUpdater |> map { $0.splitState != .single } |> distinctUntilChanged |> deliverOnMainQueue
        contactsLayoutDisposable.set(opensOnPress.start(next: { [weak list] opensOnPress in
            guard let list else { return }
            list.set("openOnPress", .bool(opensOnPress))
            list.loomView?.updateNow()
        }))
        genericView.addList(list.view)
        loomListView = list.view
        list.updateContainerContentInsets(containerContentInsets, transition: .immediate)
        ready.set(list.ready.get())

        let resizeSearch = genericView.customHandler.size
        genericView.customHandler.size = { [weak list] size in
            resizeSearch?(size)
            list?.frame = CGRect(x: 0, y: 90, width: size.width, height: max(0, size.height - 90))
        }
        genericView.customHandler.size?(genericView.bounds.size)
        genericView.searchView.externalScroll = { [weak list] event in
            list?.pageScrollWheel(with: event)
        }
        moveListSelection = { [weak list] direction, wraps in
            list?.handle("moveSelection", [.int(direction), .bool(wraps)]) == true
        }
    }

    open override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        contactsList?.viewWillAppear(animated)
        contactsList?.set("visible", .bool(true))
    }

    open override func scrollup(force: Bool = false) {
        contactsList?.pageScrollToTop(animated: true) { _ in }
    }

    open override func updateContainerContentInsets(_ insets: NSEdgeInsets, transition: ContainedViewLayoutTransition) {
        super.updateContainerContentInsets(insets, transition: transition)
        contactsList?.updateContainerContentInsets(insets, transition: transition)
    }

    open override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        contactsList?.set("visible", .bool(false))
        contactsList?.viewWillDisappear(animated)
    }

    open override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        contactsList?.viewDidDisappear(animated)
    }

    deinit {
        contactsLayoutDisposable.dispose()
    }

    open override var defaultBarTitle: String {
        return localizedString("Telegram.ContactsController")
    }

    public init(_ context:Context) {
        super.init(context, isContacts: true, searchOptions: [.chats])
    }

    open override func changeSelection(_ location: ChatLocation?, globalForumId: PeerId?) {
    }
}
