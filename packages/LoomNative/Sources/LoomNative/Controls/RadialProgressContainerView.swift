import Cocoa

public class RadialProgressContainerView: View {
    public let progress:RadialProgressView
    public let proggressBackground:View = View()
    public init(theme: RadialProgressTheme) {
        progress = RadialProgressView(theme: theme)
        proggressBackground.backgroundColor = .blackTransparent
        super.init()
        addSubview(proggressBackground)
        addSubview(progress)
        self.backgroundColor = .clear
    }
    
    override public func layout() {
        super.layout()
        progress.center()
    }
    
    override public func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        proggressBackground.setFrameSize(newSize)
        layer?.cornerRadius = newSize.width/2
    }
    
    
    required public init(frame frameRect: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }
    
    required public convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
}
