import LoomCore
import PhoneNumberIntroFixture

func phoneNumberIntroExamples() -> [ScreenExample] {
    func example(_ name: String, peer: IntroPeer, showsPhone: Bool = true, showsSticker: Bool = true,
                 stickerAvailable: Bool = true) -> ScreenExample {
        ScreenExample(name: name, observedSlots: ["ready", "title"], makeLibrary: { log in
            phoneNumberIntroFixture(peer: peer, showsPhone: showsPhone, showsSticker: showsSticker,
                                    stickerAvailable: stickerAvailable) { title in
                log.effect("navigationTitle", [title.map(Value.string) ?? .null])
            }
        })
    }

    return [
        example("loading", peer: .loading, stickerAvailable: false),
        example("loading-with-illustration", peer: .loading),
        example("non-user-peer", peer: .nonUser),
        example("missing-phone", peer: .user(nil)),
        example("empty-phone", peer: .user("")),
        example("north-american-phone", peer: .user("14155552671")),
        example("international-phone", peer: .user("442079460958"), stickerAvailable: false),
        example("phone-with-leading-zeros", peer: .user("8880001234567")),
        example("phone-hidden", peer: .user("14155552671"), showsPhone: false),
        example("illustration-disabled", peer: .user("14155552671"), showsSticker: false),
        example("unknown-phone", peer: .user("unknown")),
        example("long-phone", peer: .user(String(repeating: "1", count: 4097))),
        example("rtl-phone", peer: .user("\u{200F}١٢٣٤٥٦٧٨٩")),
    ]
}
