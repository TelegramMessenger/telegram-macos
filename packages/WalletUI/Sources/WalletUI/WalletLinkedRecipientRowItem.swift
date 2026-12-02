import Cocoa
import TGUIKit
import TelegramTheme
import TelegramCore
import Localization
import LoomUI

let walletRecipientAvatarSize: CGFloat = 36
let walletRecipientTextInset: CGFloat = 60
let walletRecipientTitleSpacing: CGFloat = 2
let walletRecipientUsernameSpacing: CGFloat = 6
let walletRecipientInfoSize: CGFloat = 44
let walletRecipientScrambleAlphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789")
let walletRecipientScrambleFlipDuration: Double = 0.14
let walletRecipientScrambleSweepDuration: Double = 0.4
let walletRecipientScrambleSettleDuration: Double = 0.546
var walletRecipientNameFont: NSFont { .medium(.title) }
var walletRecipientUsernameFont: NSFont { .normal(.text) }
var walletRecipientAddressFont: NSFont { .menlo(11.5) }
let walletRecipientAddressKerning = ("0" as NSString).size(withAttributes: [.font: walletRecipientAddressFont]).width * 0.08
let walletRecipientAddressAttributes: [NSAttributedString.Key: Any] = [.font: walletRecipientAddressFont, .kern: walletRecipientAddressKerning]

func walletRecipientDisplaysPlaceholder(address: String?, hasPeer: Bool, isLoading: Bool) -> Bool {
    return hasPeer && (isLoading || (address ?? "").isEmpty)
}

func walletRecipientAddressText(address: String?, hasPeer: Bool, isLoading: Bool) -> String {
    if walletRecipientDisplaysPlaceholder(address: address, hasPeer: hasPeer, isLoading: isLoading) {
        return String(repeating: "0", count: walletAddressLength)
    }
    return address ?? "—"
}

struct WalletLinkedRecipientLayout {
    static let horizontalInset: CGFloat = 20
    static let avatarSize = walletRecipientAvatarSize
    static let infoSize = walletRecipientInfoSize
    static let infoTrailing: CGFloat = 6
    static let textInset = walletRecipientTextInset

    let peer: EnginePeer?
    let address: String?
    let isLoading: Bool
    let width: CGFloat
    private(set) var nameLayout: WalletPassiveText
    private(set) var usernameLayout: WalletPassiveText?
    private(set) var addressLayout = WalletPassiveText(NSAttributedString(), maximumNumberOfLines: nil)

    init(environment: WalletUIEnvironment, peer: EnginePeer?, address: String?, isLoading: Bool, width: CGFloat) {
        self.peer = peer
        self.address = address
        self.isLoading = isLoading
        self.width = width
        let name = peer.map { environment.peerTitle($0._asPeer(), compact: false) } ?? L.wallet.linkedRecipientRowItemGramWallet
        nameLayout = WalletPassiveText(.initialize(string: name, color: theme.colors.text, font: walletRecipientNameFont), maximumNumberOfLines: 1)
        if let username = peer?.addressName, !username.isEmpty {
            usernameLayout = WalletPassiveText(.initialize(string: "@\(username)", color: theme.colors.grayText, font: walletRecipientUsernameFont), maximumNumberOfLines: 1)
        }
        let textWidth = max(1, width - Self.horizontalInset * 2 - walletRecipientTextInset - 42)
        usernameLayout?.measure(width: floor(textWidth * 0.45))
        let usernameWidth = usernameLayout.map { $0.layoutSize.width + walletRecipientUsernameSpacing } ?? 0
        nameLayout.measure(width: max(1, textWidth - usernameWidth))
        let groupsPerLine = (1 ... 6).last { count in
            let sample = Array(repeating: "0000", count: count).joined(separator: " ")
            return ceil((sample as NSString).size(withAttributes: walletRecipientAddressAttributes).width) <= textWidth
        } ?? 1
        let grid = NSMutableAttributedString(attributedString: walletAddressGrid(walletRecipientAddressText(address: address, hasPeer: peer != nil, isLoading: isLoading), font: walletRecipientAddressFont, columnCount: groupsPerLine))
        grid.addAttribute(.kern, value: walletRecipientAddressKerning, range: NSMakeRange(0, grid.length))
        addressLayout = makeAddressLayout(grid)
    }

    func makeAddressLayout(_ text: NSAttributedString) -> WalletPassiveText {
        var layout = WalletPassiveText(text, maximumNumberOfLines: nil)
        layout.measure(width: .greatestFiniteMagnitude)
        return layout
    }

    private static var scale: CGFloat {
        return NSScreen.main?.backingScaleFactor ?? 2
    }

    var canOpenInfo: Bool {
        return !isLoading && address != nil
    }

    var titleHeight: CGFloat {
        return max(17, nameLayout.layoutSize.height, usernameLayout?.layoutSize.height ?? 0)
    }

    var textHeight: CGFloat {
        return titleHeight + walletRecipientTitleSpacing + addressLayout.layoutSize.height
    }

    var height: CGFloat {
        return max(60, textHeight + 12)
    }

    var textY: CGFloat {
        return floorToScreenPixels(Self.scale, (height - textHeight) / 2)
    }

    var avatarFrame: CGRect {
        return CGRect(x: 16, y: floorToScreenPixels(Self.scale, (height - Self.avatarSize) / 2), width: Self.avatarSize, height: Self.avatarSize)
    }

    var nameFrame: CGRect {
        return CGRect(origin: CGPoint(x: Self.textInset, y: textY), size: nameLayout.layoutSize)
    }

    var usernameFrame: CGRect? {
        guard let usernameLayout else {
            return nil
        }
        let baselineOffset = floorToScreenPixels(Self.scale, walletRecipientNameFont.ascender) - floorToScreenPixels(Self.scale, walletRecipientUsernameFont.ascender)
        return CGRect(origin: CGPoint(x: nameFrame.maxX + walletRecipientUsernameSpacing, y: textY + baselineOffset), size: usernameLayout.layoutSize)
    }

    var addressFrame: CGRect {
        return CGRect(origin: CGPoint(x: Self.textInset, y: textY + 1 + titleHeight + walletRecipientTitleSpacing), size: addressLayout.layoutSize)
    }

    var accessibilityName: String {
        return TGUIKitAccessibility.spokenText(nameLayout.attributedString)
    }

    var accessibilityValue: String {
        let parts = [usernameLayout.map(\.attributedString).map(TGUIKitAccessibility.spokenText), isLoading ? Optional(L.voiceOver.commonLoading) : address].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.joined(separator: ", ")
    }
}

func walletRecipientOpeningK(_ time: Double) -> CGFloat {
    let omega = 2.0 * Double.pi / 0.52
    let wd = omega * sqrt(1.0 - 0.36 * 0.36)
    return CGFloat(exp(-0.36 * omega * time) * (cos(wd * time) + 0.36 * omega / wd * sin(wd * time)))
}

func walletRecipientOpeningTransform(time: Double, layer: CALayer) -> CATransform3D {
    let k = walletRecipientOpeningK(time)
    return walletAmountCenteredTransform(CATransform3DScale(CATransform3DMakeTranslation(0, 26 * k, 0), 1 - 0.07 * k, 1 - 0.07 * k, 1), layer: layer)
}

struct WalletRecipientAddressRenderStep: Equatable {
    let tick: Int
    let revealStep: Int
}

enum WalletRecipientAddressPhase {
    case loading
    case revealing
    case ready
}

struct WalletRecipientAddressScramble {
    private struct Source: Equatable {
        let peerId: EnginePeer.Id?
        let address: String?
        let isLoading: Bool
    }

    private(set) var phase: WalletRecipientAddressPhase = .ready
    private(set) var animationElapsed: Double = 0
    private(set) var revealElapsed: Double = 0
    private var source: Source?

    mutating func update(peerId: EnginePeer.Id?, address: String?, isLoading: Bool, isOpening: Bool = false) {
        let source = Source(peerId: peerId, address: address, isLoading: isLoading)
        guard self.source != source else {
            return
        }
        let continuesLoading = self.source != nil && self.source?.peerId == peerId && phase == .loading
        if !continuesLoading {
            animationElapsed = 0
        }
        revealElapsed = 0
        if walletRecipientDisplaysPlaceholder(address: address, hasPeer: peerId != nil, isLoading: isLoading) {
            phase = .loading
        } else if peerId != nil && continuesLoading && !isOpening {
            phase = .revealing
        } else {
            phase = .ready
        }
        self.source = source
    }

    mutating func advance(by delta: Double, isOpening: Bool = false) {
        animationElapsed += delta
        if phase == .revealing && !isOpening {
            revealElapsed += delta
            if revealElapsed >= walletRecipientScrambleSettleDuration {
                phase = .ready
            }
        }
    }

    mutating func skipReveal() {
        if phase == .revealing {
            phase = .ready
        }
    }

    mutating func beginScramble() {
        source = nil
        phase = .loading
        animationElapsed = 0
        revealElapsed = 0
    }

    mutating func beginReveal() {
        guard phase == .loading else {
            return
        }
        phase = .revealing
        revealElapsed = 0
    }

    func renderStep(_ text: String) -> WalletRecipientAddressRenderStep {
        let total = text.filter { $0 != "\n" }.count
        return WalletRecipientAddressRenderStep(
            tick: phase == .ready ? -1 : Int(animationElapsed / walletRecipientScrambleFlipDuration),
            revealStep: phase == .revealing ? Int(revealElapsed / walletRecipientScrambleSweepDuration * Double(max(total - 1, 1))) : -1
        )
    }

    func displayedCharacters(_ text: String) -> [(character: Character, isSettled: Bool)] {
        let total = text.filter { $0 != "\n" }.count
        let tick = Int(animationElapsed / walletRecipientScrambleFlipDuration)
        var place = 0
        var result: [(character: Character, isSettled: Bool)] = []
        for character in text {
            if character == "\n" {
                result.append((character, true))
                continue
            }
            if character == " " || phase == .ready {
                result.append((character, true))
            } else if phase == .revealing && revealElapsed >= walletRecipientScrambleSweepDuration * Double(place) / Double(max(total - 1, 1)) {
                result.append((character, true))
            } else {
                let hash = (place &* 2_654_435_761) ^ (tick &* 40_503)
                result.append((walletRecipientScrambleAlphabet[(hash & 0x7fff_ffff) % walletRecipientScrambleAlphabet.count], false))
            }
            place += 1
        }
        return result
    }
}
