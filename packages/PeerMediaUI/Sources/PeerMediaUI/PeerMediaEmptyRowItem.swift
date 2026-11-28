import Cocoa
import TGUIKit
import Postbox
import GeneralRows
import Localization
import TelegramTheme



public class PeerMediaEmptyRowItem: TableRowItem {
    public let textLayout:TextViewLayout
    public let tags:MessageTags?
    public let image:CGImage
    let customTheme: GeneralRowItem.Theme?

    public init(_ initialSize:NSSize, tags:MessageTags?, customTheme: GeneralRowItem.Theme? = nil) {
        self.tags = tags
        self.customTheme = customTheme
        let text: String
        let icon: CGImage
        if let tags = tags {
            if tags.contains(.file) {
                icon = theme.icons.mediaEmptyFiles
                text = strings().peerMediaSharedFilesEmptyList1
            } else if tags.contains(.music) || tags.contains(.voiceOrInstantVideo) {
                icon = theme.icons.mediaEmptyMusic
                text = tags.contains(.voiceOrInstantVideo) ? strings().peerMediaSharedVoiceEmptyList : strings().peerMediaSharedMusicEmptyList
            } else if tags.contains(.webPage) {
                icon = theme.icons.mediaEmptyLinks
                text = strings().peerMediaSharedLinksEmptyList
            } else {
                icon = theme.icons.mediaEmptyShared
                text = strings().peerMediaSharedMediaEmptyList
            }
        } else {
            icon = theme.icons.mediaEmptyShared
            text = strings().peerMediaShareMediaSavedMessages
        }
        image = customTheme.map { icon.highlight(color: $0.grayTextColor) } ?? icon
        textLayout = TextViewLayout(.initialize(string: text, color: customTheme?.grayTextColor ?? theme.colors.grayText, font: .normal(.header)), alignment: .center)
        super.init(initialSize)
    }
    
    public override var height: CGFloat {
        if let table = table {
            return table.frame.height
        } else {
            return initialSize.height
        }
    }
    
    public override func makeSize(_ width: CGFloat, oldWidth:CGFloat) -> Bool {
        return true
    }
    
    public override func viewClass() -> AnyClass {
        return PeerMediaEmptyRowView.self
    }

    public override var accessibilityLabel: String? {
        return TGUIKitAccessibility.spokenText(textLayout.attributedString)
    }
}

public class PeerMediaEmptyRowView : TableRowView {
    private let textView:TextView = TextView()
    private let imageView:ImageView = ImageView()
    public required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(textView)
        textView.isSelectable = false
        addSubview(imageView)
        imageView.isAccessibilityDecorative = true
    }
    
    public override var backdorColor: NSColor {
        return (item as? PeerMediaEmptyRowItem)?.customTheme == nil ? theme.colors.listBackground : .clear
    }
    
    public override func updateColors() {
        super.updateColors()
        textView.backgroundColor = backdorColor
    }
    
    public override func layout() {
        super.layout()
        if let item = item as? PeerMediaEmptyRowItem {
            imageView.centerX(y: bounds.midY - imageView.frame.height)
            item.textLayout.measure(width: frame.width - 60)
            textView.update(item.textLayout)
            textView.centerX(y: imageView.frame.maxY + 16)
        }
    }
    
    public override func set(item: TableRowItem, animated: Bool) {
        super.set(item: item, animated: animated)
        if let item = item as? PeerMediaEmptyRowItem {
            imageView.image = item.image
            imageView.sizeToFit()
            needsLayout = true
        }
    }
    
    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
}
