import AppKit
import CoreText
import LoomCore
import LoomUI
import TelegramCore
import TGUIKit

struct StoryChromeMusicContent: Equatable {
    let title: String
    let artist: String
    let label: String
}

struct StoryChromeMusicLayout: Equatable {
    static let height: CGFloat = 24
    static let maxWidth: CGFloat = 280

    var width: CGFloat = 0
    var icon: CGPoint = .zero
    var title: CGPoint = .zero
    var dot: CGPoint = .zero
    var artist: CGPoint = .zero

    static func make(icon: CGSize, title: CGSize, dot: CGSize, artist: CGSize, hasArtist: Bool) -> StoryChromeMusicLayout {
        var layout = StoryChromeMusicLayout()
        let total = 8 + icon.width + 4 + title.width + (hasArtist ? dot.width + artist.width : 0) + 8
        layout.width = min(total, maxWidth)
        layout.icon = CGPoint(x: 8, y: StoryChromeHeaderLayout.centered(height, icon.height))
        layout.title = CGPoint(x: layout.icon.x + icon.width + 4, y: StoryChromeHeaderLayout.centered(height, title.height))
        layout.dot = CGPoint(x: layout.title.x + title.width, y: StoryChromeHeaderLayout.centered(height, dot.height))
        layout.artist = CGPoint(x: layout.dot.x + dot.width, y: StoryChromeHeaderLayout.centered(height, artist.height))
        return layout
    }
}

extension StoryChromeView {
    func setMusic(_ content: StoryChromeMusicContent?) {
        guard content != music else { return }
        music = content
        layoutMusic()
    }

    func setMusicBottom(_ value: CGFloat) {
        guard value != musicBottom else { return }
        musicBottom = value
        layoutMusic()
    }

    func layoutMusic() {
        guard let content = music else {
            put("music", .record(["on": .bool(false)]))
            commit()
            return
        }
        let secondary = NSColor.white.withAlphaComponent(0.7)
        let title = shape(.initialize(string: content.title, color: .white, font: .medium(.small)), width: 150, lineLimit: 1, truncation: .end)
        let dot = shape(.initialize(string: " · ", color: secondary, font: .normal(.small)), width: .greatestFiniteMagnitude, lineLimit: 1, truncation: .end)
        let artist = shape(.initialize(string: content.artist, color: secondary, font: .normal(.small)), width: 100, lineLimit: 1, truncation: .end)
        let hasArtist = !content.artist.isEmpty
        let layout = StoryChromeMusicLayout.make(icon: StoryChromeImages.musicSize, title: title?.size ?? .zero, dot: dot?.size ?? .zero, artist: artist?.size ?? .zero, hasArtist: hasArtist)
        musicFrame = CGRect(x: 12, y: musicBottom - StoryChromeMusicLayout.height, width: layout.width, height: StoryChromeMusicLayout.height)

        var fields: [String: Value] = [:]
        fields["on"] = .bool(true)
        fields["x"] = .double(Double(musicFrame.minX))
        fields["y"] = .double(Double(musicFrame.minY))
        fields["w"] = .double(Double(layout.width))
        fields["h"] = .double(Double(StoryChromeMusicLayout.height))
        fields["label"] = .string(content.label)
        fields["iconX"] = .double(Double(layout.icon.x))
        fields["iconY"] = .double(Double(layout.icon.y))
        fields["iconW"] = .double(Double(StoryChromeImages.musicSize.width))
        fields["iconH"] = .double(Double(StoryChromeImages.musicSize.height))
        fields["titleX"] = .double(Double(layout.title.x))
        fields["titleY"] = .double(Double(layout.title.y))
        fields["titleSpans"] = spans(title, text: content.title, key: "music.title")
        fields["artist"] = .bool(hasArtist)
        fields["dotX"] = .double(Double(layout.dot.x))
        fields["dotY"] = .double(Double(layout.dot.y))
        fields["dotSpans"] = spans(dot, text: " · ", key: "music.dot")
        fields["artistX"] = .double(Double(layout.artist.x))
        fields["artistY"] = .double(Double(layout.artist.y))
        fields["artistSpans"] = spans(hasArtist ? artist : nil, text: content.artist, key: "music.artist")
        put("music", .record(fields))
        commit()
    }
}
