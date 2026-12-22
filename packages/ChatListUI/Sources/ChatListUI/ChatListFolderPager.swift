import Foundation
import SwiftSignalKit
import TelegramCore
import TelegramContext
import LoomUI
import PlatformServices

final class ChatListFolderPager {
    struct Folders: Equatable {
        let tabs: [ChatListFilter]
        let selected: ChatListFilter
    }

    private let context: any AccountContextProtocol
    private var list: ChatListLoomBody
    private(set) var section: LoomSections?
    private var lists: [ChatListLoomBody?] = []
    private var preloads: [MetaDisposable] = []
    private var folders: [ChatListFilter] = []
    private var current: Int?
    private var insets = (top: CGFloat(0), bottom: CGFloat(0))

    var loadPreview: ((ChatListFilter, ChatListLoomBody) -> Disposable)?
    var select: ((ChatListFilter) -> Bool)?
    var activateList: ((ChatListLoomBody, ChatListFilter) -> Void)?
    var canPage: ((NSPoint) -> Bool)?
    var onPosition: ((CGFloat, Bool) -> Void)?

    init(context: any AccountContextProtocol, list: ChatListLoomBody) {
        self.context = context
        self.list = list
    }

    deinit {
        preloads.forEach { $0.dispose() }
    }

    func update(folders: [ChatListFilter], selected: ChatListFilter?) {
        let index = selected.flatMap { selected in folders.firstIndex { $0.folderSharingId == selected.folderSharingId } }
        if folders == self.folders, current == index { return }
        if section != nil, let index, current == index, folders.count == self.folders.count,
           zip(self.folders, folders).allSatisfy({ $0.folderSharingId == $1.folderSharingId }) {
            let previous = self.folders
            self.folders = folders
            for i in folders.indices where i != index && previous[i].data != folders[i].data {
                clear(at: i)
            }
            refreshNeighbors()
            return
        }
        self.folders = folders
        reset(to: index)
    }

    func activate(_ filter: ChatListFilter) -> Bool {
        guard let section, let target = folders.firstIndex(where: { $0.folderSharingId == filter.folderSharingId }),
              target != current, let targetList = loadPage(at: target, preload: false) else { return false }
        list = targetList
        current = target
        preloads[target].set(nil)
        activateList?(targetList, filter)
        if section.selectedIndex != target {
            section.select(target, animated: !Platform.current.accessibility.reduceMotion)
        }
        DispatchQueue.main.async { [weak self] in self?.refreshNeighbors() }
        return true
    }

    func updateInsets(top: CGFloat, bottom: CGFloat, animated: Bool) {
        insets = (top, bottom)
        list.setSpace(height: top, animated: animated)
        list.setBottomInset(bottom)
        for case let page? in lists where page !== list {
            page.setSpace(height: top)
            page.setBottomInset(bottom)
        }
    }

    private func reset(to index: Int?) {
        current = index
        section?.onPageDetach = nil
        let bounds = section?.bounds ?? list.view.bounds
        section?.view.removeFromSuperview()
        section = nil
        preloads.forEach { $0.dispose() }
        lists = []
        preloads = []
        guard let index else { return }
        lists = folders.map { _ in nil }
        preloads = folders.map { _ in MetaDisposable() }
        let section = LoomSections(frame: bounds, count: folders.count, selected: index)
        section.setContent(list.screen.view, at: index)
        lists[index] = list
        section.onPageDetach = { [weak self] page in self?.discardDistantPage(at: page) }
        section.view.layer?.masksToBounds = true
        section.canPage = { [weak self, weak section] point in
            guard let section else { return false }
            return self?.canPage?(section.view.convert(point, to: nil)) == true
        }
        section.onSelect = { [weak self, weak section] target in
            guard let self, target != self.current else { return }
            if self.select?(self.folders[target]) != true {
                DispatchQueue.main.async { [weak self, weak section] in
                    guard let self, let section, section === self.section,
                          section.selectedIndex == target, let current = self.current else { return }
                    section.select(current, animated: true)
                }
            }
        }
        section.onPosition = { [weak self] position, animated in
            self?.onPosition?(position, animated)
        }
        self.section = section
        onPosition?(CGFloat(index), false)
        refreshNeighbors()
    }

    private func loadPage(at index: Int, preload: Bool) -> ChatListLoomBody? {
        if let existing = lists[index] { return existing }
        guard let section, let list = ChatListLoomBody(context: context) else { return nil }
        section.setContent(list.screen.view, at: index)
        lists[index] = list
        list.setSpace(height: insets.top)
        list.setBottomInset(insets.bottom)
        if preload {
            preloads[index].set(loadPreview?(folders[index], list))
        }
        return list
    }

    private func clear(at index: Int) {
        preloads[index].set(nil)
        section?.setContent(nil, at: index)
        lists[index] = nil
    }

    private func refreshNeighbors() {
        guard let current else { return }
        for index in lists.indices {
            if abs(index - current) == 1 {
                _ = loadPage(at: index, preload: true)
            } else {
                discardDistantPage(at: index)
            }
        }
    }

    private func discardDistantPage(at index: Int) {
        guard let current, abs(index - current) > 1, section?.isAttached(index) == false else { return }
        clear(at: index)
    }
}
