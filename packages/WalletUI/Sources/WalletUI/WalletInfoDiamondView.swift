import Cocoa
import TGUIKit
import SceneEffects

#if arch(arm64)
let walletInfoDiamondHeight: CGFloat = 164

func walletInfoDiamondFrame(rowWidth: CGFloat, logoSize: NSSize) -> NSRect {
    return NSMakeRect(0, 10 + logoSize.height / 2 - walletInfoDiamondHeight / 2, rowWidth, walletInfoDiamondHeight)
}

final class WalletInfoDiamondView: View {
    let diamondLayer = InteractiveDiamondLayer()

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        layer?.addSublayer(diamondLayer)
        addGestureRecognizer(NSPanGestureRecognizer(target: diamondLayer, action: #selector(InteractiveDiamondLayer.handlePan(_:))))
        addGestureRecognizer(NSClickGestureRecognizer(target: diamondLayer, action: #selector(InteractiveDiamondLayer.handleTap(_:))))
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(lightBackground: Bool) {
        diamondLayer.lightBackground = lightBackground
        diamondLayer.setNeedsUpdate()
    }

    override func layout() {
        super.layout()
        diamondLayer.frame = bounds
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        diamondLayer.isInHierarchy = window != nil
    }
}
#endif
