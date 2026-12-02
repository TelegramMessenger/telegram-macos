import AppKit
import TGUIKit
import GalleryUI
import Postbox
import TelegramCore
import AudioPlayerCore
import AudioPlayerUI
import ChatModeTypes
import InputDataUI
import Localization

enum GalleryVideoScene {
    static func checkNavigation() -> Bool {
        Bootstrap.install()
        LabAccount.open()
        let context = LabAccount.context!
        let window = context.window
        window.setContentSize(NSSize(width: 800, height: 600))
        let resource = LocalFileMediaResource(fileId: 160_900)
        guard let data = NSBitmapImageRep(cgImage: LabLoom.cardIcon).representation(using: .png, properties: [:]) else { return false }
        context.account.postbox.mediaBox.storeResourceData(resource.id, data: data)
        let representation = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 64, height: 42), resource: resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
        let photo = TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: 160_900), representations: [representation], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        let me = LabAccount.me
        let message = Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: me.id, namespace: Namespaces.Message.Cloud, id: 1),
                              globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1_700_000_000,
                              flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: me,
                              text: "", attributes: [], media: [photo], peers: SimpleDictionary([me.id: me]),
                              associatedMessages: .init(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        return NavigationBackendScreenScene.check("gallery") {
            NavigationBackendScreenScene.withNavigation(in: window) { navigation in
                let page = ViewController()
                page.readyOnce()
                navigation.push(page, true, style: .push)
                guard navigation.controller === page, navigation.isLocked else { return false }
                showGalleryMedia(context: context, medias: [photo], parent: message, firstIndex: 0)
                defer { closeGalleryViewer(false) }
                guard Measure.spin(until: { getGalleryViewer()?.pager.selectedItem != nil && !navigation.isLocked }),
                      getGalleryViewer()?.window !== window, navigation.controller === page else { return false }
                closeGalleryViewer(false)
                guard Measure.spin(until: { getGalleryViewer() == nil }), navigation.controller === page else { return false }
                navigation.back(animated: false)
                return navigation.stackCount == 1
            }
        }
    }

    static func checkInlinePlayer() -> Bool {
        Bootstrap.install()
        LabAccount.open()
        let context = LabAccount.context!
        let window = context.window
        window.setContentSize(NSSize(width: 800, height: 600))

        let audio = makeAudioFixture()
        let pageDocument = NavChromeScene.compile("Text(\"Playback page\")")
        let me = LabAccount.me
        func tracks(voice: Bool) -> [Message] {
            (1...2).map { index in
                let id = Int64(490_000 + index + (voice ? 10 : 0))
                let resource = LocalFileMediaResource(fileId: id)
                context.account.postbox.mediaBox.storeResourceData(resource.id, data: audio)
                let file = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: id), partialReference: nil,
                                             resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil,
                                             mimeType: "audio/wav", size: Int64(audio.count),
                                             attributes: [.FileName(fileName: "navigation-fixture.wav"),
                                                          .Audio(isVoice: voice, duration: 12, title: "Track \(index)", performer: "Screen Lab", waveform: nil)],
                                             alternativeRepresentations: [])
                return Message(stableId: UInt32(id), stableVersion: 0, id: MessageId(peerId: me.id, namespace: Namespaces.Message.Cloud, id: Int32(id)),
                               globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1_700_000_000 + Int32(index),
                               flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil,
                               author: me, text: "", attributes: [], media: [file], peers: SimpleDictionary([me.id: me]),
                               associatedMessages: .init(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
            }
        }

        func button(_ label: String, in view: NSView) -> Control? {
            if let control = view as? Control, control.accessibilityLabel() == label { return control }
            for child in view.subviews {
                if let control = button(label, in: child) { return control }
            }
            return nil
        }

        return [false, true].map { voice in
            let messages = tracks(voice: voice)
            return NavigationBackendScreenScene.check(voice ? "voice player" : "music player") {
                NavigationBackendScreenScene.withNavigation(in: window) { navigation in
                    let player = APChatController(context: context, chatLocationInput: .peer(peerId: me.id, threadId: nil),
                                                  mode: .history, index: messages[0].index, streamable: false, volume: 0, messages: messages)
                    var hasPlayback = false
                    let playback = player.playbackPlayer.start(next: { hasPlayback = $0 != nil })
                    let header = NavigationHeader(52) { header, context, existing in
                        let bar = existing ?? InlineAudioPlayerView(header)
                        bar.update(with: context)
                        return (bar, 52)
                    }
                    func failure(_ phase: String) -> Bool {
                        print("inline player \(phase): state \(player.state.status), header \(header.needShown), locked \(navigation.isLocked)")
                        return false
                    }
                    let hooks = AudioPlayerUIHooks.placeholder
                    AudioPlayerUIHooks.install(.init(gotoMessage: hooks.gotoMessage, showChatPlayerList: hooks.showChatPlayerList, showProfilePlayerList: hooks.showProfilePlayerList,
                                                    endInlinePlayer: { [weak header] _, animated in header?.hide(animated) },
                                                    getAudioPlayer: hooks.getAudioPlayer, focusSearch: hooks.focusSearch))
                    defer {
                        playback.dispose()
                        header.hide(false)
                        player.cleanup()
                        AudioPlayerUIHooks.install(.placeholder)
                    }
                    navigation.set(header: header)
                    let page = ViewController()
                    page.readyOnce()
                    navigation.push(page, true, style: .push)
                    guard navigation.isLocked else { return failure("push") }
                    header.show(true, contextObject: InlineAudioPlayerView.ContextObject(controller: player, context: context))
                    player.start()
                    guard Measure.spin(until: { header.needShown && hasPlayback && player.state.status == .playing && !navigation.isLocked }),
                          navigation.controller === page, navigation.barInset == 52, let first = player.currentSong else { return failure("initial playback") }
                    var releases: [() -> Bool] = []
                    for _ in 0..<50 {
                        let returned = autoreleasepool {
                            guard let detail = try? LoomScreenController(.binary(pageDocument), environment: LabLoom.environment) else { return false }
                            navigation.push(detail, false)
                            guard navigation.controller === detail, let view = detail.loomView else { return false }
                            let runtime = view.runtime
                            releases.append { [weak detail, weak view, weak runtime] in detail == nil && view == nil && runtime == nil }
                            navigation.back(animated: false)
                            return navigation.controller === page
                        }
                        guard returned else { return failure("playback page navigation") }
                    }
                    guard Measure.spin(until: { releases.allSatisfy { $0() } }),
                          header.needShown, hasPlayback else { return failure("playback page release") }
                    let bar = header.view
                    guard let pause = button(L.voiceOver.commonPause, in: bar) else { return failure("pause action") }
                    pause.send(event: .Click)
                    guard Measure.spin(until: { player.state.status == .paused && button(L.voiceOver.commonPlay, in: bar) != nil }),
                          let play = button(L.voiceOver.commonPlay, in: bar) else { return failure("pause") }
                    play.send(event: .Click)
                    guard Measure.spin(until: { player.state.status == .playing }),
                          let next = button(L.voiceOver.commonNext, in: bar) else { return failure("resume") }
                    navigation.back()
                    next.send(event: .Click)
                    guard Measure.spin(until: { player.currentSong.map { $0 !== first } == true && !navigation.isLocked }),
                          player.state.status == .playing, header.needShown,
                          let selected = player.currentSong,
                          let close = button(L.voiceOver.commonClose, in: bar) else { return failure("next") }
                    close.send(event: .Click)
                    guard !hasPlayback, selected.state == .stoped, navigation.stackCount == 1, !header.needShown, navigation.barInset == 0 else {
                        return failure("close")
                    }
                    return true
                }
            }
        }.allSatisfy { $0 }
    }

    private static func makeAudioFixture() -> Data {
        let sampleRate: UInt32 = 8_000
        let sampleCount = 12 * sampleRate
        let byteCount = sampleCount * 2
        var audio = Data("RIFF".utf8)
        func append<T: FixedWidthInteger>(_ value: T) {
            var bytes = value.littleEndian
            withUnsafeBytes(of: &bytes) { audio.append(contentsOf: $0) }
        }
        append(UInt32(36) + byteCount)
        audio.append(contentsOf: "WAVEfmt ".utf8)
        append(UInt32(16))
        append(UInt16(1))
        append(UInt16(1))
        append(sampleRate)
        append(sampleRate * 2)
        append(UInt16(2))
        append(UInt16(16))
        audio.append(contentsOf: "data".utf8)
        append(byteCount)
        audio.append(Data(count: Int(byteCount)))
        return audio
    }
}
