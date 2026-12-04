import Cocoa
import TGUIKit
import SwiftSignalKit
import Localization
import TelegramTheme
import TelegramUtils

enum TokenSearchState : Equatable {
    case none
    case from(query: String, complete: Bool)
    case emojiTag(tag: EmojiTag)
}

struct ChatSearchFieldToken: Equatable {
    enum Kind: Equatable {
        case from
        case peer
        case tag(EmojiTag)
    }
    let kind: Kind
    let text: String
    let frame: NSRect
}

class ChatSearchView: SearchView {

    static let tagTokenSize = NSMakeSize(36, 20)
    static let tokenSpacing: CGFloat = 3
    static let peerTokenMaxWidth: CGFloat = 50

    private(set) var tokens: [ChatSearchFieldToken] = []

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
    }

    override var isEmpty: Bool {
        if case .from = tokenState {
            return false
        }
        if case .emojiTag = tokenState {
            return false
        }
        return super.isEmpty
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateLocalizationAndTheme(theme: PresentationTheme) {
        tokens = measureTokens()
        super.updateLocalizationAndTheme(theme: theme)
        updateClearButton()
    }

    private func measureTokens() -> [ChatSearchFieldToken] {
        let x = startTextInset + leftInset
        let scale = System.backingScale
        func text(_ string: String, color: NSColor, width: CGFloat) -> NSSize {
            let layout = TextViewLayout(.initialize(string: string, color: color, font: .normal(.text)), maximumNumberOfLines: 1)
            layout.measure(width: width)
            return layout.layoutSize
        }
        func centered(_ size: NSSize, at x: CGFloat) -> NSRect {
            NSMakeRect(x, floorToScreenPixels(scale, (frame.height - size.height) / 2), size.width, size.height)
        }
        switch tokenState {
        case .none:
            return []
        case let .from(query, complete):
            let label = "\(L.chat.searchFrom) "
            let fromFrame = centered(text(label, color: theme.colors.text, width: .greatestFiniteMagnitude), at: x)
            var result = [ChatSearchFieldToken(kind: .from, text: label, frame: fromFrame)]
            if complete {
                let size = text(query, color: theme.colors.link, width: ChatSearchView.peerTokenMaxWidth)
                result.append(ChatSearchFieldToken(kind: .peer, text: query, frame: centered(size, at: fromFrame.maxX + ChatSearchView.tokenSpacing)))
            }
            return result
        case let .emojiTag(tag):
            return [ChatSearchFieldToken(kind: .tag(tag), text: "", frame: centered(ChatSearchView.tagTokenSize, at: x))]
        }
    }

    private func updateClearButton() {
        updateClearVisibility(state == .Focus && !isEmpty)
    }

    override func change(state: SearchFieldState, _ animated: Bool) {
        super.change(state: state, animated)
        updateClearButton()
    }

    override func cancelSearch() {
        switch tokenState {
        case let .from(q, complete):
            if complete {
                if !query.isEmpty {
                    setString("")
                } else {
                    tokenState = .from(query: "", complete: false)
                    self.searchInteractions?.textModified(.init(state: self.state, request: self.query, responder: true))
                }
            } else if !q.isEmpty {
                setString("")
                tokenState = .from(query: "", complete: false)
                self.searchInteractions?.textModified(.init(state: self.state, request: self.query, responder: true))
            } else {
                tokenState = .none
                self.searchInteractions?.textModified(.init(state: self.state, request: self.query, responder: true))
            }
        case .emojiTag:
            if !query.isEmpty {
                setString("")
            } else {
                tokenState = .none
                self.searchInteractions?.textModified(.init(state: self.state, request: self.query, responder: true))
            }
        case .none:
            super.cancelSearch()
        }
    }

    override func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(deleteBackward(_:)) {
            if query.isEmpty {
                switch tokenState {
                case .none:
                    break
                default:
                    cancelSearch()
                }
                return true
            }
        }
        return false
    }

    override func textDidChange(_ notification: Notification) {
        super.textDidChange(notification)

        switch tokenState {
        case .from(_, let complete):
            if !complete {
                let updatedState:TokenSearchState = .from(query: query, complete: complete)
                self.tokenState = updatedState
            }
        default:
            break
        }
        updateClearButton()
    }

    override var placeholderTextInset:CGFloat {
        var x = super.startTextInset
        switch tokenState {
        case .none:
            break
        case .from(_, let complete):
            if let from = tokens.first(where: { $0.kind == .from }) {
                x += from.frame.width + ChatSearchView.tokenSpacing
            }
            if complete, let peer = tokens.first(where: { $0.kind == .peer }) {
                x += peer.frame.width + ChatSearchView.tokenSpacing
            }
        case .emojiTag:
            if let tag = tokens.first {
                x += tag.frame.width + ChatSearchView.tokenSpacing
            }
        }
        return x
    }

    func initToken() {
        tokenState = .from(query: "", complete: false)
        setString("")
        change(state: .Focus, false)
    }

    func completeToken(_ name:String) {
        tokenState = .from(query: name, complete: true)
        self.setString("")
    }

    func completeEmojiToken(_ tag: EmojiTag) {
        self.tokenState = .emojiTag(tag: tag)
        self.change(state: .Focus, true)

        self.searchInteractions?.textModified(.init(state: self.state, request: self.query, responder: true))
    }

    func cancelEmojiToken(animated: Bool) {
        self.tokenState = .none
        self.change(state: .Focus, animated)
        self.searchInteractions?.textModified(.init(state: self.state, request: self.query, responder: true))
    }

    let tokenPromise:ValuePromise<TokenSearchState> = ValuePromise(.none, ignoreRepeated: true)

    var tokenState:TokenSearchState = .none {
        didSet {
            updateLocalizationAndTheme(theme: theme)
            tokenPromise.set(tokenState)
            self.needsLayout = true
        }
    }
}
