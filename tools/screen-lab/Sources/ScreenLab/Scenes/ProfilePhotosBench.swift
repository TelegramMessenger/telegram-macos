import AppKit
import ChatUI
import GalleryUI
import InputDataUI
import LoomCore
import LoomUI
import PeerInfoUI
import PeerMediaUI
import Postbox
import SwiftSignalKit
import TGUIKit
import TelegramCore

enum ProfilePhotosBenchScene {
    private static let size = CGSize(width: 600, height: 800)
    private static let frames = 120
    private static let scrollCount = 480

    static let scrollSet = ListBenchSet(
        name: "profilemedia480",
        summary: "480 photos and videos in the embedded profile shared-media grid",
        windowSize: size,
        prepare: {
            guard let (context, _) = seed(photos: scrollCount, includesVideos: true) else {
                fatalError("Could not seed the profile media grid")
            }
            context.window.setContentSize(size)
        },
        legacy: nil,
        loom: {
            guard let context = LabAccount.context,
                  let controller = makeGrid(context: context, peerId: peer.id) else {
                fatalError("Could not open the profile photo grid")
            }
            var appeared = false
            let side = ScreenSide(controller: controller, content: controller, update: {}, ready: {
                if !appeared {
                    appeared = true
                    controller.viewWillAppear(false)
                    controller.viewDidAppear(false)
                }
                guard let view = controller.loomView, !view.hasPendingUpdate,
                      (view.firstScroll()?.maxScrollOffset ?? 0) >= 3600 else { return false }
                return view.runtime.lazyForEaches.first?.children.isEmpty == false
            })
            return ListBenchSide(side: side)
        }
    )

    private static let peer = ChatHistoryLoomBench.user(7_770_097, "Profile", "Photos")

    private static func seed(photos: Int, includesVideos: Bool = false) -> (LabAccountContext, TelegramUser)? {
        LabImageDecoder.install()
        LabAccount.seed([peer])
        LabAccount.open()
        LabChatHooks.install()
        guard let context = LabAccount.context else { return nil }

        let postbox = context.account.postbox
        let ids = Array(1 ... Int32(photos))
        var images: [Int32: TelegramMediaImage] = [:]
        images.reserveCapacity(ids.count)
        for start in stride(from: 0, to: ids.count, by: 16) {
            autoreleasepool {
                let batch = Array(ids[start ..< min(start + 16, ids.count)])
                for (id, image) in ChatOpenLoomBench.benchmarkPhotos(batch, mediaBox: postbox.mediaBox) {
                    images[id] = image
                }
            }
        }
        let spoilered = ProcessInfo.processInfo.environment["PROFILE_PHOTOS_SPOILER"] == "1"
        let flags: StoreMessageFlags = ProcessInfo.processInfo.environment["PROFILE_PHOTOS_PROTECT"] == "1" ? [.Incoming, .CopyProtected] : [.Incoming]
        guard let profileImage = images[1] else { return nil }
        let profilePeer = peer.withUpdatedPhoto(profileImage.representations)
        let messages = ids.compactMap { id -> StoreMessage? in
            guard let image = images[id] else { return nil }
            let media: Media
            if includesVideos, id.isMultiple(of: 4), let preview = image.representations.last {
                let fileId = 9_870_000 + Int64(id)
                media = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: fileId),
                                          partialReference: nil, resource: LocalFileMediaResource(fileId: fileId),
                                          previewRepresentations: [preview], videoThumbnails: [], immediateThumbnailData: nil,
                                          mimeType: "video/mp4", size: 4_800_000,
                                          attributes: [.Video(duration: Double(8 + id % 50), size: preview.dimensions, flags: [],
                                                              preloadSize: nil, coverTime: nil, videoCodec: nil)],
                                          alternativeRepresentations: [])
            } else {
                media = image
            }
            return StoreMessage(id: MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: id),
                                customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil,
                                timestamp: 1_764_331_200 + id, flags: flags, tags: .photoOrVideo,
                                globalTags: [], localTags: [], forwardInfo: nil, authorId: peer.id,
                                text: "", attributes: spoilered ? [MediaSpoilerMessageAttribute()] : [], media: [media])
        }
        guard messages.count == photos else { return nil }
        var committed = false
        let transaction = (postbox.transaction { transaction in
            transaction.updatePeersInternal([profilePeer], update: { _, updated in updated })
            _ = transaction.addMessages(messages, location: .UpperHistoryBlock)
            for space in [MessageHistoryHoleOperationSpace.everywhere, .tag(.photoOrVideo)] {
                transaction.removeHole(peerId: peer.id, threadId: nil, namespace: Namespaces.Message.Cloud, space: space, range: 1 ... Int32.max)
            }
        } |> deliverOnMainQueue).start(next: { committed = true })
        let ready = Measure.spin(until: { committed }, timeout: 10)
        transaction.dispose()
        return ready ? (context, profilePeer) : nil
    }

    private static func makeGrid(context: LabAccountContext, peerId: PeerId) -> LoomScreenController? {
        let interaction = ChatInteraction(chatLocation: .peer(peerId), context: context)
        return PeerMediaPhotosController(context: context, chatInteraction: interaction, threadInfo: nil,
                                         peerId: peerId, tags: .photoOrVideo, isEmbeddedInProfile: true,
                                         page: PeerMediaPhotosPage())
    }

    static func run(photos: Int, opens: Int) -> Bool {
        Bootstrap.install()
        _ = LabLoom.environment
        guard let (context, profilePeer) = seed(photos: photos) else { return false }

        let window = PerfSide.window(size, index: 0)
        context.window.setContentSize(size)
        defer { window.close(); closeGalleryViewer(false) }
        guard let root = window.contentView else { return false }
        Measure.pump(0.5)
        let baseline = Measure.footprintKB()
        let spoilered = ProcessInfo.processInfo.environment["PROFILE_PHOTOS_SPOILER"] == "1"
        print("profilephotos photos=\(photos) spoiler=\(spoilered) viewport=600x800 scale=\(window.backingScaleFactor) scrollFrames=\(frames) baselineBytes=\(Int(baseline * 1024)) heapBytes=\(Measure.heapBytes())")
        Measure.hold()

        let includeProfile = ProcessInfo.processInfo.environment["PROFILE_PHOTOS_INCLUDE_PROFILE"] == "1"
        if includeProfile, !PeerInfoUIHooks.isInstalled {
            PeerInfoUIHooks.install(.placeholder)
        }
        for index in 0 ..< opens {
            let temperature = index == 0 ? "cold" : "warm"
            if includeProfile {
                guard autoreleasepool(invoking: {
                    profile(context: context, peer: profilePeer, window: window, temperature: temperature)
                }) else { return false }
                Measure.pump(0.25)
                print("profilephotos route=profile-closed temperature=\(temperature) footprintBytes=\(Int(Measure.footprintKB() * 1024)) heapBytes=\(Measure.heapBytes())")
                Measure.hold()
            }
            guard autoreleasepool(invoking: {
                grid(context: context, peerId: peer.id, root: root, window: window, temperature: temperature)
            }) else { return false }
            print("profilephotos route=grid-idle temperature=\(temperature) footprintBytes=\(Int(Measure.footprintKB() * 1024)) heapBytes=\(Measure.heapBytes())")
            Measure.hold()
            guard autoreleasepool(invoking: {
                viewer(context: context, peerId: peer.id, temperature: temperature)
            }) else { return false }
            Measure.pump(0.25)
            print("profilephotos route=avatar-viewer-closed temperature=\(temperature) footprintBytes=\(Int(Measure.footprintKB() * 1024)) heapBytes=\(Measure.heapBytes())")
            Measure.hold()
        }
        return true
    }

    private static func profile(context: LabAccountContext, peer: TelegramUser, window: Window, temperature: String) -> Bool {
        let controller = PeerInfoController(context: context, peer: peer)
        let side = ScreenSide(controller: controller, content: controller, update: {})
        side.usesNavigation = true
        defer { PerfSide.close(side) }
        guard PerfSide.show(side, in: window) else { return false }
        var ready = false
        let subscription = controller.ready.get().start(next: { ready = $0 })
        defer { subscription.dispose() }
        guard Measure.spin(until: {
            window.displayIfNeeded()
            return ready
        }, timeout: 15) else { return false }
        print("profilephotos route=profile temperature=\(temperature) footprintBytes=\(Int(Measure.footprintKB() * 1024)) heapBytes=\(Measure.heapBytes())")
        Measure.hold()
        return true
    }

    private static func grid(context: LabAccountContext, peerId: PeerId, root: NSView, window: NSWindow, temperature: String) -> Bool {
        var mounted: LoomScreenController?
        let (open, opened) = Sample.take {
            guard let controller = makeGrid(context: context, peerId: peerId) else { return false }
            mounted = controller
            controller.loadViewIfNeeded(root.bounds)
            controller.view.frame = root.bounds
            controller.viewWillAppear(false)
            root.addSubview(controller.view)
            controller.viewDidAppear(false)
            return Measure.spin(until: {
                window.displayIfNeeded()
                guard let view = controller.loomView, !view.hasPendingUpdate else { return false }
                return view.runtime.lazyForEaches.first?.children.isEmpty == false
            }, timeout: 15)
        }
        defer {
            mounted?.viewWillDisappear(false)
            mounted?.view.removeFromSuperview()
            mounted?.viewDidDisappear(false)
            mounted = nil
            Measure.pump(1.5)
            print("profilephotos route=grid-closed temperature=\(temperature) closedBytes=\(Int(Measure.footprintKB() * 1024)) peakBytes=\(Int(Measure.footprintKB(peak: true) * 1024))")
        }
        guard opened, let view = mounted?.loomView, let list = view.runtime.lazyForEaches.first else {
            print("profilephotos embedded grid timed out")
            return false
        }
        var scroll = list.parent
        while let node = scroll, node.kind != .scroll { scroll = node.parent }
        guard let scroll, scroll.maxScrollOffset > 0 else { return false }
        print("profilephotos route=grid temperature=\(temperature) firstWallMs=\(open.wall) firstMainCPUMs=\(open.main) firstMInstr=\(open.instructions) rows=\(list.lazyRows?.count ?? 0) realized=\(list.children.count) firstBytes=\(Int(Measure.footprintKB() * 1024))")

        Measure.pump(1.0)
        window.displayIfNeeded()
        print("profilephotos route=grid-loaded temperature=\(temperature) loadedBytes=\(Int(Measure.footprintKB() * 1024)) heapBytes=\(Measure.heapBytes()) elements=\(view.runtime.liveElements) layers=\(Measure.layers(view.layer)) views=\(Measure.views(view))")
        Measure.hold()
        let startOffset = scroll.scrollOffset.y
        let step = min(18, (scroll.maxScrollOffset - startOffset) / CGFloat(frames))
        var samples: [Sample] = []
        for _ in 0 ..< frames {
            let (sample, _) = Sample.take {
                view.scroll(scroll, by: step)
                window.displayIfNeeded()
                return true
            }
            samples.append(sample)
            Measure.pump(1.0 / 120)
        }
        guard scroll.scrollOffset.y > startOffset else { return false }
        let instructions = samples.map(\.instructions).sorted()
        let main = samples.map(\.main).sorted()
        let p99 = Int(ceil(Double(samples.count) * 0.99)) - 1
        let overBudget = samples.filter { $0.wall > 1000.0 / 120.0 }.count
        print("profilephotos route=grid-scroll temperature=\(temperature) frames=\(samples.count) stepPt=\(step) p99MainMInstr=\(instructions[p99]) p99MainCPUMs=\(main[p99]) meanMainMInstr=\(instructions.reduce(0, +) / Double(samples.count)) stepsOverBudget=\(overBudget) settledBytes=\(Int(Measure.footprintKB() * 1024))")
        return true
    }

    private static func viewer(context: LabAccountContext, peerId: PeerId, temperature: String) -> Bool {
        defer { closeGalleryViewer(false) }
        let (image, ready) = Sample.take {
            showPhotosGallery(context: context, peerId: peerId, firstStableId: "profile-photo-bench")
            var item: MGalleryPeerPhotoItem?
            guard Measure.spin(until: {
                item = getGalleryViewer()?.pager.selectedItem as? MGalleryPeerPhotoItem
                return item != nil
            }, timeout: 15), let item else { return false }
            var hasImage = false
            let subscription = (item.image.get() |> deliverOnMainQueue).start(next: { preview in
                hasImage = preview.value.image != nil
            })
            defer { subscription.dispose() }
            return Measure.spin(until: {
                getGalleryViewer()?.window.displayIfNeeded()
                return hasImage
            }, timeout: 15)
        }
        print("profilephotos route=avatar-viewer temperature=\(temperature) imageReady=\(ready) firstWallMs=\(image.wall) firstMainCPUMs=\(image.main) firstMInstr=\(image.instructions) openBytes=\(Int(Measure.footprintKB() * 1024))")
        Measure.hold()
        return ready
    }
}
