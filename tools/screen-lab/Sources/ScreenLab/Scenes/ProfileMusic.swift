import AppKit
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import TGUIKit

enum ProfileMusicScene {
    static let scene = ScreenScene(
        name: "profilemusic",
        summary: "Profile music with album artwork, playback progress, playlist and profile tint",
        variants: ["plain", "colored"],
        windowSize: NSSize(width: 380, height: 636),
        legacy: { side($0, redesigned: false) },
        loom: { side($0, redesigned: true) }
    )

    private final class Artwork: LoomImageSource {
        func handles(_ name: String) -> Bool {
            name.hasPrefix("profile-fixture:")
        }

        func appliesTransforms(_ name: String) -> Bool {
            handles(name)
        }

        func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
            loadImage(name, size: size, scale: scale, options: LoomImageOptions(), update: update)
        }

        func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
            let colors: [(UInt32, UInt32, UInt32)] = [(0x101b4c, 0x7794e8, 0xf3ba97), (0x35213d, 0xdb8294, 0xf7c295), (0x0d403f, 0x87a87d, 0xc1d9a5)]
            let side = 512
            let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
            let bitmap = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            if name.hasSuffix("pattern") {
                let star = CGMutablePath()
                star.move(to: CGPoint(x: 256, y: 480))
                star.addQuadCurve(to: CGPoint(x: 480, y: 256), control: CGPoint(x: 281, y: 292))
                star.addQuadCurve(to: CGPoint(x: 256, y: 32), control: CGPoint(x: 281, y: 220))
                star.addQuadCurve(to: CGPoint(x: 32, y: 256), control: CGPoint(x: 231, y: 220))
                star.addQuadCurve(to: CGPoint(x: 256, y: 480), control: CGPoint(x: 231, y: 292))
                bitmap.setFillColor(LoomTheme.rgb(0xffffff))
                bitmap.addPath(star)
                bitmap.fillPath()
            } else {
                let index = Int(name.split(separator: ":").last ?? "") ?? 0
                let (deep, sky, light) = colors[index % colors.count]
                let gradient = CGGradient(colorsSpace: colorSpace, colors: [LoomTheme.rgb(deep), LoomTheme.rgb(sky), LoomTheme.rgb(light)] as CFArray, locations: [0, 0.70, 1])!
                bitmap.drawLinearGradient(gradient, start: CGPoint(x: 20, y: 470), end: CGPoint(x: 425, y: 100), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
                bitmap.setFillColor(LoomTheme.rgb(0xffeadb, 0.88))
                bitmap.fillEllipse(in: CGRect(x: 308, y: 273, width: 78, height: 78))
                for ridge in 0..<4 {
                    let base = CGFloat(40 + 48 * ridge)
                    let path = CGMutablePath()
                    path.move(to: CGPoint(x: -2, y: 0))
                    path.addLine(to: CGPoint(x: -2, y: base + 10))
                    path.addCurve(to: CGPoint(x: 514, y: base + 66), control1: CGPoint(x: 180, y: base + 162), control2: CGPoint(x: 305, y: base - 115))
                    path.addLine(to: CGPoint(x: 514, y: 0))
                    path.closeSubpath()
                    bitmap.setFillColor(LoomTheme.rgb(deep, 0.37))
                    bitmap.addPath(path)
                    bitmap.fillPath()
                }
            }
            let image = bitmap.makeImage()
            update(size == .zero ? image : image.flatMap { LoomImageTransform.apply($0, size: size, scale: scale, options: options) }, false)
            return nil
        }
    }

    private static func side(_ variant: String, redesigned: Bool) -> ScreenSide {
        let titles = ["Blue Hour", "Soft Signal", "After the Rain"]
        let artists = ["The Quiet Coast", "North Loop", "Signal Garden"]
        let lengths = ["03:48", "04:16", "03:12"]
        let colored = variant == "colored"
        let items: [Value] = titles.indices.map { index in
            .record([
                "id": .string("fixture-\(index)"), "index": .int(index),
                "saveId": .string(String(index)), "title": .string(titles[index]),
                "artist": .string(artists[index]), "length": .string(lengths[index]),
                "subtitle": .string(lengths[index] + " • " + artists[index]),
                "artwork": .string("profile-fixture:\(index)")
            ])
        }
        let libraries = LoomLibraries([LoomTelegramLibraries.audioPlaylist])
        libraries.implementSource("audioPlaylist.tracks") { _, _, update in
            update(.record(["items": .list(items), "title": "Mira", "mode": "profile", "movable": false, "anchor": ""]))
            return {}
        }
        var publishPlayback: ((Value) -> Void)?
        let playback: (Int) -> Value = { index in
            .record([
                "trackId": .string("fixture-\(index)"), "playing": .bool(colored), "canPause": .bool(colored),
                "title": .string(titles[index]), "artist": .string(artists[index]), "cover": .string("profile-fixture:\(index)"),
                "progress": 0.37, "played": "01:25", "remaining": "02:23", "volume": 0.72, "ranges": [[0, 0.72]],
                "order": .string(colored ? "random" : "normal"), "repeat": .string(colored ? "one" : "none"),
                "hasBars": true, "previous": true, "next": true, "saveId": .string(String(index))
            ])
        }
        libraries.implementSource("audioPlaylist.playback") { _, _, update in
            publishPlayback = update
            update(playback(0))
            return { publishPlayback = nil }
        }
        libraries.implementSource("audioPlaylist.savedIds") { _, _, update in
            update(colored ? ["0"] : [])
            return {}
        }
        libraries.implementSource("audioPlaylist.scrollPosition") { _, _, update in
            update(0)
            return {}
        }
        let palette: Value = colored ? ["top": "#8764e7", "bottom": "#374581", "pattern": "profile-fixture:pattern"] : .null
        let id = redesigned ? "audio.profileplayer" : "audio.playerlist"
        let content = LoomScreens.make(.bundled(id: id, bundle: LabLoom.bundle("AudioPlayerUI")), environment: LabLoom.environment,
                                       account: nil, state: redesigned ? ["palette": palette] : [:], libraries: libraries, images: Artwork())!
        var index = 0
        return ScreenSide(controller: content, content: content, update: {
            index = (index + 1) % items.count
            publishPlayback?(playback(index))
        })
    }
}
