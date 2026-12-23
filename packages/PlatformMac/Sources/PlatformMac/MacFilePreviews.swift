import PlatformMacSystem
import PlatformServices
import Quartz

public final class MacFilePreviews: MacPreviewTransition, PlatformFilePreviews, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    final class Item: NSObject, QLPreviewItem {
        let preview: PlatformFilePreview
        var previewItemURL: URL! { preview.file }
        var previewItemTitle: String! { preview.title }

        init(_ preview: PlatformFilePreview) { self.preview = preview }
    }

    public static let shared = MacFilePreviews()
    var item: Item?
    private var pendingShow: Timer?

    public func show(_ preview: @escaping () -> PlatformFilePreview?) {
        pendingShow?.invalidate()
        let timer = Timer.scheduledTimer(withTimeInterval: 0, repeats: false) { [weak self] _ in
            self?.pendingShow = nil
            if let preview = preview() { self?.open(preview) }
        }
        pendingShow = timer
        RunLoop.current.add(timer, forMode: .modalPanel)
    }

    public func hide() {
        pendingShow?.invalidate()
        pendingShow = nil
        guard QLPreviewPanel.sharedPreviewPanelExists(), let panel = QLPreviewPanel.shared(), panel.isVisible else { return }
        panel.close()
    }

    private func open(_ preview: PlatformFilePreview) {
        guard let panel = QLPreviewPanel.shared() else { return }
        item = Item(preview)
        panel.updateController()
        if panel.isVisible {
            panel.currentPreviewItemIndex = 0
        } else {
            panel.makeKeyAndOrderFront(nil)
        }
    }

    public func beginControl(of panel: QLPreviewPanel?) {
        panel?.delegate = self
        panel?.dataSource = self
    }

    public func endControl(of panel: QLPreviewPanel?) {
        panel?.delegate = nil
        panel?.dataSource = nil
        if panel?.isVisible == true { panel?.orderOut(nil) }
        item?.preview.closed()
    }

    public func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { item == nil ? 0 : 1 }
    public func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! { item }
    public func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool { true }
    public func previewPanel(_ panel: QLPreviewPanel!, sourceFrameOnScreenFor item: QLPreviewItem!) -> NSRect {
        self.item?.preview.sourceFrame() ?? .zero
    }
    public override func transitionImage() -> Any? { item?.preview.sourceImage()?.nsImage }
}
