#if canImport(AppKit)
import AppKit
#endif
import Foundation
import ColorPalette
import LoomCompiler
import LoomCore
import LoomUI
@testable import TelegramTheme
import TelegramIconsTheme
import Colors; import FoundationUtils
import ThemeSettings
import XCTest

#if !canImport(Darwin)
private func autoreleasepool<Result>(invoking body: () throws -> Result) rethrows -> Result { try body() }
#endif

final class SkinIconsTests: XCTestCase {
    private static let root: URL = {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { url.deleteLastPathComponent() }
        return url
    }()

    let square = #"<svg xmlns="http://www.w3.org/2000/svg" width="20" height="20" viewBox="0 0 20 20"><path d="M0 0h20v20H0z"/></svg>"#
    private let corner = #"<svg xmlns="http://www.w3.org/2000/svg" width="20" height="20" viewBox="0 0 20 20"><path d="M0 0h5v5H0z"/></svg>"#

    override func setUp() {
        super.setUp()
        #if canImport(AppKit)
        let dot = LoomRaster.image(in: CGSize(width: 20, height: 20).bounds, scale: System.backingScale, flipped: false, space: deviceColorSpace, draw: { [size = CGSize(width: 20, height: 20)] context in
            context.clear(size.bounds)
            context.setFillColor(CGColor(gray: 0, alpha: 1))
            context.fill(CGRect(x: 9, y: 9, width: 2, height: 2))
        })!
        let placeholder = NSImage(cgImage: dot, size: NSSize(width: 20, height: 20))
        let picture = { LoomImage(placeholder) }
        #else
        var drawing = LoomPictureDrawing(size: CGSize(width: 20, height: 20), space: deviceColorSpace)
        drawing.fill(CGRect(x: 9, y: 9, width: 2, height: 2), PlatformColor.black.cgColor)
        let dot = drawing.image()!
        let picture = { LoomImage(dot, size: CGSize(width: 20, height: 20)) }
        LoomPictureBackends.current = ThemeInkBackend(tracesPictures: true)
        #endif
        TelegramThemeHooks.install(TelegramThemeHooks(image: { _ in picture() }, icons: { generateIcons(from: $0, bubbled: $1) },
            setDefaultTheme: { _ in }, liteMode: { .standart }, darkAppearance: { theme }))
    }

    override func tearDown() {
        ThemeIconRoles.apply([:], icons: nil)
        #if !os(macOS)
        LoomPictureBackends.current = nil
        #endif
        super.tearDown()
    }

    func set(_ icons: [String: String]) throws -> LoomIconSet {
        let compiled = try LoomSkinIcons.compile([LoomSkinIcons.Layer(id: "test", official: true, icons: icons)])
        XCTAssertEqual(compiled.failures, [:])
        return try LoomIconSet(bytes: try XCTUnwrap(compiled.table))
    }

    private func coverage(_ image: LoomPixelImage) -> CGFloat {
        #if canImport(AppKit)
        let rep = NSBitmapImageRep(cgImage: image)
        var covered = 0
        for x in 0..<rep.pixelsWide {
            for y in 0..<rep.pixelsHigh where (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.5 { covered += 1 }
        }
        return CGFloat(covered) / CGFloat(max(1, rep.pixelsWide * rep.pixelsHigh))
        #else
        let bytes = [UInt8](LoomImage(image).pixels?.premultipliedRGBA ?? Data())
        let covered = stride(from: 3, to: bytes.count, by: 4).filter { bytes[$0] > 127 }.count
        return CGFloat(covered) / CGFloat(max(1, bytes.count / 4))
        #endif
    }

    private func center(_ image: LoomPixelImage) -> [CGFloat] {
        #if canImport(AppKit)
        guard let color = NSBitmapImageRep(cgImage: image).colorAt(x: image.width / 2, y: image.height / 2)?.usingColorSpace(.sRGB) else { return [] }
        return [color.redComponent, color.greenComponent, color.blueComponent]
        #else
        let bytes = [UInt8](LoomImage(image).pixels?.premultipliedRGBA ?? Data())
        let start = (image.height / 2 * image.width + image.width / 2) * 4
        guard bytes.count >= start + 4, bytes[start + 3] > 0 else { return [] }
        return (0 ..< 3).map { CGFloat(bytes[start + $0]) / CGFloat(bytes[start + 3]) }
        #endif
    }

    private func assertCenter(_ image: LoomPixelImage, _ color: PlatformColor, file: StaticString = #filePath, line: UInt = #line) {
        #if canImport(AppKit)
        let swatch = LoomRaster.image(in: CGSize(width: 2, height: 2).bounds, scale: System.backingScale, flipped: false, space: deviceColorSpace, draw: { [size = CGSize(width: 2, height: 2)] context in
            context.clear(size.bounds)
            context.setFillColor(color.cgColor)
            context.fill(size.bounds)
        })!
        #else
        var drawing = LoomPictureDrawing(size: CGSize(width: 2, height: 2), space: deviceColorSpace)
        drawing.fill(drawing.bounds, color.cgColor)
        let swatch = drawing.image()!
        #endif
        let expected = center(swatch)
        let actual = center(image)
        XCTAssertEqual(actual.count, 3, file: file, line: line)
        for (a, b) in zip(actual, expected) { XCTAssertEqual(a, b, accuracy: 3 / 255, file: file, line: line) }
    }

    func testSkinDrawingsResolveBeforeBundledOnesOutsideTheBundledScope() throws {
        let icons = try set(["Icon_SearchField": square])
        XCTAssertNil(TelegramVectorIcons.skin)
        ThemeIconRoles.apply([:], icons: icons)
        let skinned = try XCTUnwrap(icons.image(named: "Icon_SearchField"))
        XCTAssertEqual(TelegramVectorIcons.image(named: "Icon_SearchField"), skinned)
        XCTAssertEqual(TelegramVectorIcons.named("Icon_SearchField"), skinned)
        XCTAssertEqual(TelegramThemeHooks.shared.image(.iconSearchField), skinned)
        XCTAssertNotEqual(TelegramVectorIcons.bundledNamed("Icon_SearchField"), skinned)
        TelegramVectorIcons.bundled {
            XCTAssertNil(TelegramVectorIcons.activeSkin)
            XCTAssertNotEqual(TelegramThemeHooks.shared.image(.iconSearchField), skinned)
            XCTAssertNil(TelegramVectorIcons.skinImage(named: "Icon_SearchField"))
            TelegramVectorIcons.bundled { XCTAssertNil(TelegramVectorIcons.activeSkin) }
            XCTAssertNil(TelegramVectorIcons.activeSkin)
        }
        XCTAssertTrue(TelegramVectorIcons.activeSkin === icons)
        XCTAssertNotEqual(TelegramThemeHooks.shared.image(.iconSearchClear), skinned)
        let other = DispatchQueue(label: "skin-icons-test")
        other.sync { XCTAssertTrue(TelegramVectorIcons.activeSkin === icons) }
    }

    func testThemeKeysAndAssetsTakeTheSkinDrawingWithTheirTintAndRole() throws {
        let icons = try set(["composeNewChat": square, "Icon_ChatAttach": square])
        let palette = dayClassicPalette
        let bundled = generateIcons(from: palette, bubbled: false)
        XCTAssertLessThan(coverage(bundled[.composeNewChat]), 0.5)
        XCTAssertLessThan(coverage(bundled[.chat_input_attach]), 0.5)

        ThemeIconRoles.apply([:], icons: icons)
        let skinned = generateIcons(from: palette, bubbled: false)
        XCTAssertGreaterThan(coverage(skinned[.composeNewChat]), 0.9)
        XCTAssertGreaterThan(coverage(skinned[.chat_input_attach]), 0.9)
        assertCenter(skinned[.composeNewChat], palette.accentIcon)
        XCTAssertEqual(coverage(skinned[.contactsNewContact]), coverage(bundled[.contactsNewContact]))
        XCTAssertLessThan(coverage(skinned[.contactsNewContact]), 0.5)

        ThemeIconRoles.apply(["composeNewChat": "redUI"], icons: icons)
        let roled = generateIcons(from: palette, bubbled: false)
        XCTAssertGreaterThan(coverage(roled[.composeNewChat]), 0.9)
        assertCenter(roled[.composeNewChat], palette.redUI)

        let protected = generateBundledIcons(from: palette, bubbled: false)
        XCTAssertLessThan(coverage(protected[.composeNewChat]), 0.5)
        XCTAssertLessThan(coverage(protected[.chat_input_attach]), 0.5)
        XCTAssertEqual(center(protected[.contactsNewContact]), center(roled[.contactsNewContact]))
    }

    func testAnAssetNameReplacesEveryThemeIconMadeFromItWithEachTint() throws {
        let palette = dayClassicPalette
        let keys: [TelegramIconsTheme.Key] = [.chatChannelViewsOutBubble, .chatChannelViewsInBubble_incoming, .chatChannelViewsInBubble_outgoing, .chatChannelViewsOverlayBubble]
        let bundled = generateIcons(from: palette, bubbled: false)
        for key in keys { XCTAssertLessThan(coverage(bundled[key]), 0.5, "\(key)") }
        ThemeIconRoles.apply([:], icons: try set(["Icon_ChannelViews": square]))
        let skinned = generateIcons(from: palette, bubbled: false)
        for key in keys { XCTAssertGreaterThan(coverage(skinned[key]), 0.9, "\(key)") }
        assertCenter(skinned[.chatChannelViewsOutBubble], palette.grayIcon)
        assertCenter(skinned[.chatChannelViewsInBubble_incoming], palette.grayIconBubble_incoming)
        assertCenter(skinned[.chatChannelViewsInBubble_outgoing], palette.grayIconBubble_outgoing)
    }

    func testAssetNamesAndKeysTakeTheSkinDrawingWhereverTheIconIsFirstDrawn() throws {
        let palette = dayClassicPalette
        ThemeIconRoles.apply([:], icons: try set(["Icon_ChannelViews": square, "composeNewChat": square]))
        let icons = generateIcons(from: palette, bubbled: false)
        TelegramVectorIcons.bundled {
            XCTAssertGreaterThan(coverage(icons[.chatChannelViewsInBubble_incoming]), 0.9)
            XCTAssertGreaterThan(coverage(icons[.composeNewChat]), 0.9)
            XCTAssertNil(TelegramVectorIcons.activeSkin)
        }
        let other = DispatchQueue(label: "skin-icons-first-draw")
        other.sync { XCTAssertGreaterThan(coverage(icons[.chatChannelViewsOutBubble]), 0.9) }
        let protected = generateBundledIcons(from: palette, bubbled: false)
        XCTAssertLessThan(coverage(protected[.chatChannelViewsInBubble_incoming]), 0.5)
        XCTAssertLessThan(coverage(protected[.composeNewChat]), 0.5)
    }

    func testSwitchingSkinsBumpsTheGenerationAndDropsTheOldDrawings() throws {
        let start = ThemeIconRoles.generation
        weak var released: LoomIconSet?
        try autoreleasepool {
            let first = try set(["composeNewChat": square])
            released = first
            ThemeIconRoles.apply([:], icons: first)
            XCTAssertEqual(ThemeIconRoles.generation, start + 1)
            ThemeIconRoles.apply([:], icons: first)
            XCTAssertEqual(ThemeIconRoles.generation, start + 1)
            let icons = generateIcons(from: dayClassicPalette, bubbled: false)
            XCTAssertGreaterThan(coverage(icons[.composeNewChat]), 0.9)
            XCTAssertEqual(first.cachedImages, 1)
            let second = try set(["composeNewChat": corner])
            ThemeIconRoles.apply([:], icons: second)
            XCTAssertEqual(ThemeIconRoles.generation, start + 2)
            let switched = generateIcons(from: dayClassicPalette, bubbled: false)
            XCTAssertEqual(coverage(switched[.composeNewChat]), 0.0625, accuracy: 0.02)
        }
        XCTAssertNil(released)
        ThemeIconRoles.apply([:], icons: nil)
        XCTAssertEqual(ThemeIconRoles.generation, start + 3)
        XCTAssertNil(TelegramVectorIcons.skin)
        XCTAssertLessThan(coverage(generateIcons(from: dayClassicPalette, bubbled: false)[.composeNewChat]), 0.5)
        let empty = LoomIconSet(table: try LoomVectorTable(bytes: try LoomVectorTable.encode([LoomVectorTable.Entry]())))
        ThemeIconRoles.apply([:], icons: empty)
        XCTAssertNil(TelegramVectorIcons.skin)
        XCTAssertEqual(ThemeIconRoles.generation, start + 3)
    }

    func testLookupsWithoutASkinCostWhatTheBundledLookupCosts() throws {
        let names = TelegramVectorIcons.table?.names.prefix(16).map { $0 } ?? []
        guard !names.isEmpty else { return }
        for name in names { _ = TelegramVectorIcons.bundledImage(named: name) }
        var base: [Double] = []
        var lookup: [Double] = []
        for _ in 0..<5 {
            for (side, body) in [(0, { (name: String) in _ = TelegramVectorIcons.bundledImage(named: name) }), (1, { (name: String) in _ = TelegramVectorIcons.image(named: name) })] {
                let start = DispatchTime.now().uptimeNanoseconds
                for _ in 0..<20_000 { for name in names { body(name) } }
                let ns = Double(DispatchTime.now().uptimeNanoseconds - start) / Double(20_000 * names.count)
                if side == 0 { base.append(ns) } else { lookup.append(ns) }
            }
        }
        print("skin-icons lookup ns/op without a skin: bundled min \(base.min()!) skin-aware min \(lookup.min()!)")
        XCTAssertNil(TelegramVectorIcons.skin)
    }

    func testTDesktopDemoSheetDayAndNight() throws {
        let folder = Self.root.appendingPathComponent("skins/tdesktop/icons")
        var sources: [String: String] = [:]
        for file in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) where file.pathExtension == "svg" {
            sources[file.deletingPathExtension().lastPathComponent] = try String(contentsOf: file, encoding: .utf8)
        }
        XCTAssertEqual(sources.keys.sorted(), """
            Icon_ChatAttach Icon_ChatListMention Icon_ChatList_PollBadge Icon_NewMessage Icon_ReactionBadge Icon_SearchField Icon_Sidebar_AllChats Icon_Sidebar_Animal Icon_Sidebar_Book Icon_Sidebar_Bot Icon_Sidebar_Channel Icon_Sidebar_Coin
            Icon_Sidebar_Folder Icon_Sidebar_Game Icon_Sidebar_Group Icon_Sidebar_Home Icon_Sidebar_Lamp Icon_Sidebar_Like Icon_Sidebar_Love Icon_Sidebar_Mask Icon_Sidebar_Music Icon_Sidebar_Paint Icon_Sidebar_Personal Icon_Sidebar_Plane
            Icon_Sidebar_Sport Icon_Sidebar_Star Icon_Sidebar_Student Icon_Sidebar_Telegram Icon_Sidebar_Unmuted Icon_Sidebar_Unread Icon_Sidebar_Wine Icon_Sidebar_Work Icon_TabSettings accountAdd accountAutomation accountCamera
            accountColors accountUsername account_qr call_direction chatActions chat_header_translate_actions drawer_calls drawer_channel drawer_contacts drawer_group drawer_news drawer_night drawer_profile drawer_saved drawer_settings
            drawer_wallet gearshape link profile_birthday profile_id profile_info profile_notes profile_phone profile_username reactions_show_more settingsAppearance settingsAskQuestion settingsBusiness settingsCalls settingsFaq
            settingsFeatures settingsFilters settingsGeneral settingsGift settingsGrams settingsLanguage settingsNotifications settingsPower settingsProxy settingsQr settingsScale settingsSecurity settingsSessions settingsShine
            settingsShortcuts settingsSpark settingsStar settingsStickers settingsStorage settingsStories td_admin_administrators td_admin_bot_commands td_admin_chats td_admin_community td_admin_community_remove td_admin_customize
            td_admin_factcheck td_admin_group_log td_admin_group_reactions td_admin_links_profile td_admin_permissions td_admin_removed_users td_admin_topics td_admin_welcome_message td_audio_panel_close td_audio_player_backward
            td_audio_player_forward td_audio_player_mini_full td_audio_player_mini_half td_audio_player_mini_off td_audio_player_order td_audio_player_pause td_audio_player_play td_audio_player_repeat td_audio_player_repeat_single
            td_audio_player_shuffle td_audio_player_speed td_audio_playlist_pause td_audio_playlist_play td_channel_add td_channel_dropdown td_composer_box_button_close td_composer_input_attach td_composer_input_bot_keyboard
            td_composer_input_bot_keyboard_hide td_composer_input_edit td_composer_input_forward td_composer_input_gift td_composer_input_link_settings td_composer_input_reply_quote td_composer_input_reply_settings
            td_composer_input_scheduled td_composer_input_silent td_composer_input_silent_on td_composer_input_smile_face td_composer_input_video td_composer_input_voice td_device_desktop_mac td_device_desktop_win td_device_linux
            td_device_linux_ubuntu td_device_other td_device_other_large td_device_phone_android td_device_phone_ios td_device_tablet_ios td_device_web_chrome td_device_web_edge td_device_web_firefox td_device_web_other
            td_device_web_other_large td_device_web_safari td_empty_audio td_history_down_arrow td_history_unread_mention td_history_unread_poll_vote td_history_unread_reaction td_menu_add td_menu_add_account td_menu_add_story td_menu_add_to_folder td_menu_archive td_menu_archive_userpic td_menu_article_rich td_menu_auto_delete td_menu_block
            td_menu_boosts td_menu_bot_add td_menu_calendar td_menu_cancel_fee td_menu_chat_bubble td_menu_chat_discuss td_menu_clear td_menu_collapse td_menu_colors td_menu_copy td_menu_craft_start td_menu_delete td_menu_devices
            td_menu_earn td_menu_edit td_menu_expand td_menu_export td_menu_faq td_menu_file td_menu_forward td_menu_groups td_menu_groups_create td_menu_image td_menu_import_theme td_menu_info td_menu_info_notifications
            td_menu_input_replace td_menu_invite td_menu_ip_address td_menu_leave td_menu_link td_menu_lock td_menu_manage td_menu_mute td_menu_mute_for td_menu_mute_for_plain td_menu_name_hide td_menu_name_show td_menu_new_window
            td_menu_payment_address td_menu_phone td_menu_photo_set td_menu_photo_suggest td_menu_pin td_menu_player_check td_menu_profile td_menu_read td_menu_reply td_menu_report td_menu_reschedule td_menu_restart_bot td_menu_save_image
            td_menu_search td_menu_select td_menu_send td_menu_settings td_menu_share td_menu_share2 td_menu_share_off td_menu_share_on td_menu_signed td_menu_sound_enable td_menu_sound_select td_menu_speed_10 td_menu_speed_12
            td_menu_speed_15 td_menu_speed_17 td_menu_speed_20 td_menu_speed_5 td_menu_stars_share td_menu_stats td_menu_stealth td_menu_stickers td_menu_stories_saved_section td_menu_submenu_arrow td_menu_tag_remove td_menu_tag_sell
            td_menu_translate td_menu_unarchive td_menu_unblock td_menu_unmute td_menu_unpin td_menu_unread td_menu_video_chat td_menu_view_replies td_menu_wallet td_pinned_show_all td_profile_add_story td_profile_call td_profile_camera
            td_profile_edit_info td_profile_gift td_profile_join td_profile_leave td_profile_live_stream td_profile_manage td_profile_message td_profile_more td_profile_mute td_profile_report td_profile_row_block td_profile_row_bot
            td_profile_row_channel td_profile_row_common_groups td_profile_row_create_poll td_profile_row_delete td_profile_row_edit td_profile_row_gift_premium td_profile_row_media_audio td_profile_row_media_file td_profile_row_media_gif
            td_profile_row_media_link td_profile_row_media_photo td_profile_row_media_saved td_profile_row_media_stories td_profile_row_media_video td_profile_row_media_voice td_profile_row_share td_profile_row_stories_archive
            td_profile_unmute td_profile_video td_rights_lock td_row_2sv td_row_add_account td_row_audio td_row_block td_row_blur td_row_channel td_row_chat td_row_clear_cache td_row_email td_row_file td_row_gif td_row_groups td_row_network
            td_row_passkey td_row_photo td_row_profile td_row_reactions td_row_sparkle td_row_ttl td_row_video td_sidebar_edit td_sidebar_menu td_top_bar_call td_top_bar_group_call td_top_bar_news_collapse td_top_bar_news_expand
            td_top_bar_profile td_top_bar_search viewer_fast_save viewer_more viewer_rotate viewer_share viewer_zoom_in viewer_zoom_out
            """.split(whereSeparator: \.isWhitespace).map(String.init).sorted())
        let icons = try set(sources)
        for name in sources.keys { XCTAssertNotNil(icons.image(named: name), name) }
    }
}
