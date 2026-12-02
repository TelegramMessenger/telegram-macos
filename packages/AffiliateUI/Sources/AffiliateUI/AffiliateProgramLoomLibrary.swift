import Cocoa
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import ShortPeerRow
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import TGUIKit

public enum AffiliateProgramLoomLibrary {
    private final class Request {
        let disposable = MetaDisposable()

        deinit {
            disposable.dispose()
        }
    }

    static func make(context: any AccountContextProtocol, peerId: PeerId, program: AffiliateProgram, joined: @escaping (AffiliateProgram) -> Void) -> (libraries: LoomLibraries, images: LoomPeerAvatars) {
        let request = Request()
        let avatars = LoomPeerAvatars(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages, placeholderFont: { _ in .avatar(20) })
        let libraries = LoomLibraries([LoomTelegramLibraries.affiliateProgram])
        libraries.implementSource("affiliateProgram.programPreview") { _, _, update in
            let bot = program.peer._asPeer()
            let monthlyUsers = (bot as? TelegramUser)?.subscriberCount
            let disposable = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)) |> deliverOnMainQueue).startStrict(next: { enginePeer in
                let peer = enginePeer?._asPeer()
                avatars.update([bot] + (peer.map { [$0] } ?? []))
                update(.record([
                    "hasPeer": .bool(peer != nil),
                    "botName": .string(bot.displayTitle),
                    "botAvatar": .string(LoomPeerAvatars.name(bot.id)),
                    "peerAvatar": .string(peer.map { LoomPeerAvatars.name($0.id) } ?? ""),
                    "commission": .int(Int(program.commission)),
                    "duration": program.duration == .max ? .null : .int(Int(program.duration)),
                    "monthlyUsers": monthlyUsers.map { .int(Int($0)) } ?? .null,
                    "revenue": .string(program.revenue.stringValue),
                ]))
            })
            return { disposable.dispose() }
        }
        libraries.implementAction("affiliateProgram.join") { args, call in
            guard let event = args.first?.asString,
                  let view = call.origin as? NSView,
                  let screen = LoomScreenController.owner(of: view) else { return }
            let window = (view.window as? Window) ?? context.window
            var delivered = false
            let reply: (String) -> Void = { status in
                guard !delivered else { return }
                delivered = true
                call.send(event, [.string(status)])
            }
            let signal = context.engine.peers.connectStarRefBot(id: peerId, botId: program.peer.id)
                |> take(1)
                |> deliverOnMainQueue
            request.disposable.set((showModalProgress(signal: signal, for: window) |> afterDisposed { [weak screen] in
                Queue.mainQueue().async {
                    if screen != nil { reply("cancelled") }
                }
            }).start(next: { value in
                joined(AffiliateProgram(
                    peer: value.peer,
                    commission: value.commissionPermille,
                    commission2: 0,
                    duration: value.durationMonths ?? .max,
                    date: 0,
                    revenue: .zero,
                    connected: .init(url: value.url, revenue: value.revenue, participants: value.participants)
                ))
                reply("connected")
            }, error: { _ in
                reply("failed")
            }, completed: {
                reply("cancelled")
            }))
        }
        return (libraries, avatars)
    }

    public static func badge(background: NSColor) -> CGImage? {
        generateImage(NSMakeSize(35, 35), contextGenerator: { size, ctx in
            ctx.clear(size.bounds)
            ctx.setFillColor(background.cgColor)
            ctx.round(size, size.width / 2)
            ctx.fill(size.bounds)
            let image = TelegramThemeHooks.shared.image(.iconAffiliateBadge).precomposed()
            ctx.draw(image, in: size.bounds.focus(image.systemSize))
        })
    }
}
