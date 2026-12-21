import QuartzCore
import InputDataUI
import LoomCore
import LoomUI

final class AgentIconDelivery {
    weak var screen: LoomScreenController?
    private var loaded: [String: Value] = [:]
    private var pending = false

    func receiver(_ name: String, update: @escaping (CGImage?, Bool) -> Void) -> (CGImage?, Bool) -> Void {
        set(name, visible: false)
        return { [weak self] image, animated in
            update(image, animated)
            self?.set(name, visible: image != nil)
        }
    }

    private func set(_ name: String, visible: Bool) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.set(name, visible: visible) }
            return
        }
        guard (loaded[name] != nil) != visible else { return }
        loaded[name] = visible ? .bool(true) : nil
        guard !pending else { return }
        pending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.pending = false
            guard let screen = self.screen else { return }
            let icons = Value.record(LoomRecord(self.loaded))
            screen.set("agentIcons", icons)
            if let page = (screen.pageHost as? LoomScreenModal)?.currentPage, page !== screen {
                page.set("agentIcons", icons)
            }
        }
    }

    func providerImages(emoji: LoomImageSource?) -> LoomImageSource {
        let prefix = "agentProvider:"
        return LoomChainedImageSource(.prefix(prefix), fallback: nil) { name, size, scale, _, update in
            let fields = name.dropFirst(prefix.count).split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            guard fields.count == 2 else { return nil }
            let receive = self.receiver(name, update: update)
            guard let fileId = Int64(fields[0]) else { receive(nil, false); return nil }
            return emoji?.loadImage("emoji:\(fileId)", size: size, scale: scale) { image, _ in
                receive(image, false)
            }
        }
    }
}
