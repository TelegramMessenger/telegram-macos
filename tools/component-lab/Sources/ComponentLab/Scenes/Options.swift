import AppKit
import ColorPalette
import LoomCore
import LoomUI
import TGUIKit

enum OptionsScene: LabScene {
    static let name = "options"
    static let summary = "TGUIKit OptionsListView (GeneralOptionsRowItem, intro and promo rows) vs the prelude OptionsList (K-012)"

    struct Item {
        let image: String
        let title: String
        let text: String
    }

    static let short = [
        Item(image: "lab.plus.accent", title: "Reach more people", text: "Share the link with friends."),
        Item(image: "lab.check.accent", title: "Earn a commission", text: "Get a share of every subscription."),
        Item(image: "lab.more.accent", title: "Track results", text: "See how many people joined."),
    ]

    static let long = [
        Item(image: "lab.plus.accent", title: "A long option title that has to wrap onto a second line in the list", text: "The description of this option is long enough to wrap over several lines, as the promo screens of channel monetization and the affiliate program do."),
        Item(image: "lab.ring.accent", title: "Short", text: "One line."),
    ]

    final class Host: NSView {
        override var isFlipped: Bool { true }
    }

    static func legacy(_ items: [Item], width: CGFloat, spacing: CGFloat, size: NSSize) -> (LabEnv) -> NSView {
        { env in
            let host = Host(frame: NSRect(origin: .zero, size: size))
            host.wantsLayer = true
            host.layer?.backgroundColor = env.palette.background.cgColor
            let options = items.map { item in
                OptionsListView.Option(image: env.images.image(item.image)!, header: TextViewLayout(.initialize(string: item.title, color: env.palette.text, font: .medium(13))), text: TextViewLayout(.initialize(string: item.text, color: env.palette.grayText, font: .normal(13))), width: width)
            }
            let view = OptionsListView(frame: .zero)
            view.spacing = spacing
            view.update(options: options)
            host.addSubview(view)
            view.setFrameOrigin(NSPoint(x: floor((size.width - view.frame.width) / 2), y: 20))
            return host
        }
    }

    static func loom(_ items: [Item], width: CGFloat, spacing: CGFloat, size: NSSize) -> String {
        func q(_ s: String) -> String { "\"" + s + "\"" }
        let list = items.map { "[\"image\": \(q($0.image)), \"title\": \(q($0.title)), \"text\": \(q($0.text))]" }.joined(separator: ", ")
        let pad = Int(floor((size.width - width) / 2))
        return "VStack(spacing: 0, alignment: .leading) { VStack(spacing: 0) { OptionsList(options: [\(list)], spacing: \(Int(spacing))) }.frame(width: \(Int(width))) Spacer() }.padding(leading: \(pad), top: 20).frame(width: \(Int(size.width)), height: \(Int(size.height))).background(.card)"
    }

    static func variant(_ name: String, _ items: [Item], width: CGFloat, spacing: CGFloat) -> LabVariant {
        let size = NSSize(width: width + 40, height: 400)
        return LabVariant(name: name, size: size, legacy: legacy(items, width: width, spacing: spacing, size: size), loom: loom(items, width: width, spacing: spacing, size: size))
    }

    static func infoImage() -> LabVariant {
        let size = NSSize(width: 340, height: 200)
        let legacy: (LabEnv) -> NSView = { env in
            let host = Host(frame: NSRect(origin: .zero, size: size))
            host.wantsLayer = true
            host.layer?.backgroundColor = env.palette.background.cgColor
            let option = OptionsListView.Option(image: env.images.image("lab.plus.accent")!, header: TextViewLayout(.initialize(string: "Rating level", color: env.palette.text, font: .medium(13))), text: TextViewLayout(.initialize(string: "      Points for gifts and stars.", color: env.palette.grayText, font: .normal(13))), width: 300, infoImage: env.images.image("lab.small.accent"))
            let view = OptionsListView(frame: .zero)
            view.update(options: [option])
            host.addSubview(view)
            view.setFrameOrigin(NSPoint(x: 20, y: 20))
            return host
        }
        let loom = "VStack(spacing: 0, alignment: .leading) { VStack(spacing: 0) { OptionsList(options: [[\"image\": \"lab.plus.accent\", \"title\": \"Rating level\", \"text\": \"      Points for gifts and stars.\", \"infoImage\": \"lab.small.accent\"]]) }.frame(width: 300) Spacer() }.padding(leading: 20, top: 20).frame(width: 340, height: 200).background(.card)"
        return LabVariant(name: "info-image", size: size, legacy: legacy, loom: loom)
    }

    static var listKey = 0

    static func perfVariant() -> LabVariant {
        let size = NSSize(width: 380, height: 200)
        func options(_ env: LabEnv, _ title: String) -> [OptionsListView.Option] {
            short.enumerated().map { i, item in
                OptionsListView.Option(image: env.images.image(item.image)!, header: TextViewLayout(.initialize(string: i == 0 ? title : item.title, color: env.palette.text, font: .medium(13))), text: TextViewLayout(.initialize(string: item.text, color: env.palette.grayText, font: .normal(13))), width: 340)
            }
        }
        let legacy: (LabEnv) -> NSView = { env in
            let host = Host(frame: NSRect(origin: .zero, size: size))
            host.wantsLayer = true
            host.layer?.backgroundColor = env.palette.background.cgColor
            let view = OptionsListView(frame: .zero)
            view.update(options: options(env, short[0].title))
            host.addSubview(view)
            view.setFrameOrigin(NSPoint(x: 20, y: 20))
            objc_setAssociatedObject(host, &listKey, view, .OBJC_ASSOCIATION_RETAIN)
            return host
        }
        func q(_ s: String) -> String { "\"" + s + "\"" }
        let rest = short.dropFirst().map { "[\"image\": \(q($0.image)), \"title\": \(q($0.title)), \"text\": \(q($0.text))]" }.joined(separator: ", ")
        let loom = "VStack(spacing: 0, alignment: .leading) { VStack(spacing: 0) { OptionsList(options: [[\"image\": \(q(short[0].image)), \"title\": title, \"text\": \(q(short[0].text))], \(rest)]) }.frame(width: 340) Spacer() }.padding(leading: 20, top: 20).frame(width: 380, height: 200).background(.card)"
        var v = LabVariant(name: "perf", size: size, legacy: legacy, loom: loom, decls: "state title = \(q(short[0].title))")
        v.perfLegacyUpdate = { host in
            guard let view = objc_getAssociatedObject(host, &listKey) as? OptionsListView else { return }
            view.update(options: options(Runner.env(dark: false), "Reach more people today"))
        }
        v.perfLoomUpdate = ["title": .string("Reach more people today")]
        return v
    }

    static func variants() -> [LabVariant] {
        [
            variant("short", short, width: 340, spacing: 20),
            variant("short-15", short, width: 300, spacing: 15),
            variant("long", long, width: 300, spacing: 16),
            infoImage(),
            perfVariant(),
        ]
    }
}
