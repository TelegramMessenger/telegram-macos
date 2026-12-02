import AppKit
import ColorPalette
import LoomCore
@testable import LoomUI
import TGUIKit

enum FireTimersScene: LabScene {
    static let name = "firetimer"
    static let summary = "TGUIKit FireTimerControl vs Loom FireTimer (E-053, K-030): the invite link row's 50 pt ring with its 36 pt state disc, and the bare ring at the view-once voice (45 pt), sponsored video (36 pt) and round video (250 pt, 4 pt line) sizes. Frozen variants stop both sides at creation (legacy update + stop, Loom paused), so the ring is compared without the legacy sparks"

    static let size = NSSize(width: 90, height: 90)

    final class Host: NSView {
        override var isFlipped: Bool { true }
        var timer: FireTimerControl?
        var circle: NSView?
        var link: Link?
    }

    struct Link {
        var left: Double?
        var timeout: Double
        var state: String
    }

    struct Site {
        var name: String
        var side: CGFloat
        var lineWidth: CGFloat
        var dark: Bool
        var token: String
        var color: (ColorPalette) -> NSColor
    }

    static let sites: [Site] = [
        Site(name: "voice", side: 45, lineWidth: 2, dark: false, token: "accent", color: { $0.accent }),
        Site(name: "ad", side: 36, lineWidth: 2, dark: true, token: "#FFFFFF", color: { _ in .white }),
        Site(name: "video", side: 250, lineWidth: 4, dark: true, token: "#FFFFFF", color: { _ in .white }),
    ]

    static let shares: [Double] = [1, 0.995, 0.99, 0.75, 0.5, 0.3, 0.1, 0.02, 0]
    static let frozenTimeout: Double = 1000
    static let countdown: Double = 20
    static let span: Double = countdown * 0.99
    static let dark = NSColor(srgbRed: 26 / 255, green: 26 / 255, blue: 26 / 255, alpha: 1)

    static func blend(_ from: NSColor, _ to: NSColor, _ progress: CGFloat) -> NSColor {
        let r = (1.0 - progress) * from.redComponent + progress * to.redComponent
        let g = (1.0 - progress) * from.greenComponent + progress * to.greenComponent
        let b = (1.0 - progress) * from.blueComponent + progress * to.blueComponent
        let a = (1.0 - progress) * from.alphaComponent + progress * to.alphaComponent
        return NSColor(deviceRed: r, green: g, blue: b, alpha: a)
    }

    static func legacyColor(_ env: LabEnv, _ link: Link, deadline: Double?) -> NSColor {
        let colors = env.palette
        switch link.state {
        case "revoked": return colors.grayIcon.darker()
        case "expired": return colors.redUI.darker()
        case "permanent": return colors.accent.lighter()
        default: break
        }
        guard let deadline else { return colors.accent.lighter() }
        let current = Int32(CFAbsoluteTimeGetCurrent() + NSTimeIntervalSince1970)
        let dif = Int32(deadline) - current
        var progress = 1 - (CGFloat(dif) / CGFloat(link.timeout))
        if progress <= 0.5 {
            progress /= 0.5
            return blend(colors.greenUI.darker(), colors.peerAvatarOrangeBottom, progress)
        } else {
            progress = (progress - 0.5) / 0.5
            return blend(colors.peerAvatarOrangeBottom, colors.redUI.darker(), progress)
        }
    }

    static func legacy(_ link: Link, frozen: Bool = false) -> (LabEnv) -> NSView {
        { env in
            let host = Host(frame: NSRect(origin: .zero, size: size))
            host.wantsLayer = true
            host.layer?.backgroundColor = env.palette.background.cgColor
            let progress = View(frame: NSRect(x: 20, y: 20, width: 50, height: 50))
            let circle = View(frame: NSMakeRect(7, 7, 36, 36))
            circle.layer?.cornerRadius = 18
            let timer = FireTimerControl(frame: NSMakeRect(0, 0, 50, 50))
            progress.addSubview(circle)
            progress.addSubview(timer)
            host.addSubview(progress)
            let deadline = link.left.map { Date().timeIntervalSince1970 + $0 }
            let color = legacyColor(env, link, deadline: deadline)
            circle.backgroundColor = color
            if let deadline, link.state == "timed" {
                timer.update(color: color, timeout: link.timeout, deadlineTimestamp: deadline)
                if frozen {
                    timer.stop()
                } else {
                    timer.updateValue = { [weak circle, weak timer] _ in
                        let c = legacyColor(env, link, deadline: deadline)
                        circle?.backgroundColor = c
                        timer?.updateColor(c)
                    }
                }
            } else {
                timer.stop()
                timer.isHidden = true
            }
            host.timer = timer
            host.circle = circle
            host.link = link
            return host
        }
    }

    static func colors(_ state: String) -> String {
        switch state {
        case "revoked": return "[\"grayIcon.darker\"]"
        case "expired": return "[\"red.darker\"]"
        case "permanent": return "[\"accent.lighter\"]"
        default: return "[\"green.darker\", \"avatarOrange\", \"red.darker\"]"
        }
    }

    static func loom(_ link: Link) -> String {
        let deadline = link.state == "timed" ? "deadline" : "0"
        return "VStack(spacing: 0, alignment: .leading) { FireTimer(deadline: \(deadline), timeout: \(link.timeout), colors: \(colors(link.state)), disc: 36, paused: paused).frame(width: 50, height: 50).id(\"timer\") Spacer() }.padding(leading: 20, top: 20).frame(width: \(Int(size.width)), height: \(Int(size.height))).background(.card)"
    }

    static func variant(_ name: String, _ link: Link, particles: Bool = false, frozen: Bool = false) -> LabVariant {
        var v = LabVariant(name: name, size: size, legacy: legacy(link, frozen: frozen), loom: loom(link), decls: "state deadline = 0\nstate paused = \(frozen)")
        v.hideParticles = !particles
        v.loomSetup = { view in
            view.runtime.set("deadline", .double(Date().timeIntervalSince1970 + (link.left ?? 0)))
            view.updateNow()
        }
        v.perfLoomUpdate = ["deadline": .double(Date().timeIntervalSince1970 + (link.left ?? 0) - 1)]
        v.perfLegacyUpdate = { root in
            guard let host = root as? Host, let link = host.link, let left = link.left else { return }
            host.timer?.update(color: host.circle?.layer?.backgroundColor.flatMap { NSColor(cgColor: $0) } ?? .red, timeout: link.timeout, deadlineTimestamp: Date().timeIntervalSince1970 + left - 1)
        }
        return v
    }

    static func waited(_ name: String, _ link: Link, seconds: Double) -> LabVariant {
        var v = variant(name, link)
        v.inputs = [.act(legacy: { _ in pump(seconds) }, loom: { _ in pump(seconds) })]
        return v
    }

    final class SiteHost: NSView {
        override var isFlipped: Bool { true }
        var control: FireTimerControl?
        var deadline: Double = 0
        var timeout: Double = 0
        var env: LabEnv?
    }

    static func siteSize(_ site: Site) -> NSSize { NSSize(width: site.side + 20, height: site.side + 20) }

    static func siteControl(_ site: Site, _ env: LabEnv, deadline: Double, timeout: Double, frozen: Bool) -> FireTimerControl {
        let control = FireTimerControl(frame: NSRect(x: 10, y: 10, width: site.side, height: site.side))
        control.update(color: site.color(env.palette), timeout: timeout, deadlineTimestamp: deadline, lineWidth: site.lineWidth)
        if frozen { control.stop() }
        return control
    }

    static func deadline(_ share: Double?, timeout: Double) -> Double {
        share.map { Date().timeIntervalSince1970 + $0 * timeout } ?? .infinity
    }

    static func siteLegacy(_ site: Site, share: Double?, timeout: Double, frozen: Bool) -> (LabEnv) -> NSView {
        { env in
            let host = SiteHost(frame: NSRect(origin: .zero, size: siteSize(site)))
            host.wantsLayer = true
            host.layer?.backgroundColor = site.dark ? dark.cgColor : env.palette.background.cgColor
            host.deadline = deadline(share, timeout: timeout)
            host.timeout = timeout
            host.env = env
            let control = siteControl(site, env, deadline: host.deadline, timeout: timeout, frozen: frozen)
            host.addSubview(control)
            host.control = control
            return host
        }
    }

    static func siteLoom(_ site: Site, timeout: Double) -> String {
        let s = siteSize(site)
        return "VStack(spacing: 0, alignment: .leading) { FireTimer(deadline: deadline, timeout: \(timeout), colors: [\"\(site.token)\"], lineWidth: \(site.lineWidth), paused: paused).frame(width: \(Int(site.side)), height: \(Int(site.side))).id(\"timer\") Spacer() }.padding(leading: 10, top: 10).frame(width: \(Int(s.width)), height: \(Int(s.height))).background(\(site.dark ? "\"#1A1A1A\"" : ".card"))"
    }

    static func siteVariant(_ name: String, _ site: Site, share: Double?, timeout: Double, frozen: Bool) -> LabVariant {
        var v = LabVariant(name: name, size: siteSize(site), legacy: siteLegacy(site, share: share, timeout: timeout, frozen: frozen), loom: siteLoom(site, timeout: timeout), decls: "state deadline = 0\nstate paused = \(frozen)")
        v.hideParticles = true
        v.loomSetup = { view in
            view.runtime.set("deadline", .double(deadline(share, timeout: timeout)))
            view.updateNow()
        }
        let left = (share ?? 1) * timeout
        v.perfLoomUpdate = ["deadline": .double(Date().timeIntervalSince1970 + left - 1)]
        v.perfLegacyUpdate = { root in
            guard let host = root as? SiteHost, let env = host.env else { return }
            host.control?.update(color: site.color(env.palette), timeout: host.timeout, deadlineTimestamp: Date().timeIntervalSince1970 + left - 1, lineWidth: site.lineWidth)
        }
        return v
    }

    static func countdownVariant(_ site: Site) -> LabVariant {
        var v = siteVariant("\(site.name)-countdown", site, share: 0.99, timeout: countdown, frozen: true)
        v.animate = .act(legacy: { _ in }, loom: { view in
            guard let lv = view as? LoomView else { return }
            lv.runtime.set("deadline", .double(Date().timeIntervalSince1970 + span))
            lv.runtime.set("paused", .bool(false))
        })
        v.animDuration = span
        v.legacyAdvance = { root, t in
            guard let host = root as? SiteHost, let env = host.env else { return t }
            host.control?.removeFromSuperview()
            let control = siteControl(site, env, deadline: deadline((span - t) / countdown, timeout: countdown), timeout: countdown, frozen: true)
            host.addSubview(control)
            host.control = control
            return t
        }
        return v
    }

    static func viewVariant(_ site: Site, share: Double) -> LabVariant {
        var v = LabVariant(name: "\(site.name)-view-\(Int((share * 1000).rounded()))", size: siteSize(site), legacy: siteLegacy(site, share: share, timeout: frozenTimeout, frozen: true), loom: "Rect().fill(\"#00000000\").frame(width: 1, height: 1)", hideParticles: true)
        v.loomWrap = { _, env in
            let host = SiteHost(frame: NSRect(origin: .zero, size: siteSize(site)))
            host.wantsLayer = true
            host.layer?.backgroundColor = site.dark ? dark.cgColor : env.palette.background.cgColor
            let view = LoomFireTimerView(frame: NSRect(x: 10, y: 10, width: site.side, height: site.side))
            view.isPaused = true
            host.addSubview(view)
            view.update(color: site.color(env.palette), timeout: frozenTimeout, deadlineTimestamp: deadline(share, timeout: frozenTimeout), lineWidth: site.lineWidth)
            return host
        }
        return v
    }

    static func siteVariants(_ site: Site) -> [LabVariant] {
        shares.map { siteVariant("\(site.name)-\(Int((($0) * 1000).rounded()))", site, share: $0, timeout: frozenTimeout, frozen: true) }
            + [siteVariant("\(site.name)-idle", site, share: nil, timeout: frozenTimeout, frozen: true), countdownVariant(site), siteVariant("\(site.name)-run", site, share: 0.5, timeout: 60, frozen: false)]
    }

    static func variants() -> [LabVariant] {
        [
            variant("half", Link(left: 300, timeout: 600, state: "timed")),
            variant("start", Link(left: 599.9, timeout: 600, state: "timed")),
            variant("quarter", Link(left: 450, timeout: 600, state: "timed")),
            variant("late", Link(left: 30, timeout: 600, state: "timed")),
            variant("days", Link(left: 86400 * 2, timeout: 86400 * 7, state: "timed")),
            variant("permanent", Link(left: nil, timeout: 0, state: "permanent")),
            variant("revoked", Link(left: nil, timeout: 0, state: "revoked")),
            variant("expired", Link(left: nil, timeout: 0, state: "expired")),
            variant("sparks", Link(left: 300, timeout: 600, state: "timed"), particles: true),
            waited("run3s", Link(left: 15, timeout: 20, state: "timed"), seconds: 3),
            waited("finish", Link(left: 1.5, timeout: 20, state: "timed"), seconds: 3),
            variant("invite-500", Link(left: 300, timeout: 600, state: "timed"), frozen: true),
            variant("invite-start", Link(left: 599.9, timeout: 600, state: "timed"), frozen: true),
            variant("invite-50", Link(left: 30, timeout: 600, state: "timed"), frozen: true),
            variant("invite-days", Link(left: 86400 * 2, timeout: 86400 * 7, state: "timed"), frozen: true),
            variant("invite-end", Link(left: 0, timeout: 600, state: "timed"), frozen: true),
        ] + sites.flatMap(siteVariants) + sites.flatMap { [viewVariant($0, share: 0.75), viewVariant($0, share: 0.3)] }
    }
}
