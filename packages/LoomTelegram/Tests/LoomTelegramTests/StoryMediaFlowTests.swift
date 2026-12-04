import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

// Legacy behaviour (S-461/S-462, StoryMediaView panels and the StoryMediaController right bar):
// - with at least one story selected and the page on stage, a 50 pt panel slides up from the bottom: a 40 pt glass Pin button 12 pt from the leading edge, a glass Archive (Unarchive in the archive) text button centred, a 40 pt glass Delete button 12 pt from the trailing edge
// - otherwise, when the user manages the peer's stories, an album other than All is picked, it has stories and the page is on stage, the panel holds Add Stories: an accent glass button 40 pt tall, 10 pt from both edges at the top of the panel
// - otherwise no panel; the table's bottom inset is 60 while a panel shows and 0 when none does; the panel slides down when it hides
// - Delete asks "Are you sure you want to delete %d stories?" with a Delete button before deleting
// - the profile theme recolours the button texts and the glass tint
// - the profile's stories tab (not the standalone page) has an album chip strip when the peer has albums: All Stories, each album, and Add Album (with the menu_add sticker on its first frame) while the user manages the peer's stories and has fewer than stories_albums_limit albums; 40 pt tall, centred, at most the width minus 40; a chip is its 14 pt medium title plus 12 pt on each side, and the selected one has a capsule of the title plus 10 x 5 pt filled with the ink at 5 %
// - clicking All or an album shows it in the grid and scrolls the profile so the grid's top shows; clicking Add Album asks for a name and creates the album
// - right click on an album, when the user manages the stories: Add Stories, Share (only with a username), Rename, a separator and a red Delete; Delete asks "Are you sure you want to delete **<title>**?" first, and does nothing while another album change runs; All and Add Album have no menu
// - albums (not All or Add Album) can be dragged to reorder when the user manages the stories and there are at least two; the new order is saved
// - the grid (StoryMonthRowItem rows of one line each, PeerMediaController's main scroll table in the profile): cells of ceil(w) + 2 by ceil(w * 1.36) + 2 with w the column width (at least 100 pt per column for the count, then 90 pt), the image 1 pt narrower, a 1 pt gap under each line; profile rows are clipped to their cells with 20 pt card corners (first line top, last line bottom, and the bottom right of a full line over a shorter last one), standalone rows sit in a min(600, width - 40) block; outer images have 5 pt corners
// - a cell shows the video duration pill, the live photo badge, the seen count over a bottom shadow, and on the user's own stories outside selection the privacy icon (or the pin of a pinned story) over a top shadow; selection shows a checkbox top right
// - a click opens the story viewer, or toggles the story while selecting; scrolling near the end loads more
// - right click on one of the user's own stories outside selection shows its menu: Add to Album (when it has items) with New Album and a separator (under stories_albums_limit) then each album (checked when the story is in it, with its 18 pt preview), and a separator after it; Archive (menu_archive) for a story shown in the profile, otherwise Unarchive (menu_save_to_profile); Pin or Unpin (menu_pin / menu_unpin) by the pinned list; Select (menu_check_selected); a separator; a red Delete (menu_delete); nothing for other peers or while selecting
// - the picks: New Album asks for a name and adds the story to the new album; an album adds the story or removes it when it is there; Archive/Unarchive toggles the profile; Pin/Unpin toggles the pin; Select starts selection with the story; Delete asks before deleting
// - New Album and Rename ask for the album name in an alert (title, info, a field with a 16 character limit, the current title when renaming, Cancel and the action button); an empty name shakes the field and keeps the alert; Return confirms; Cancel closes it without a change
// - the standalone archive starts with the "Only you can see archived stories" card; the user's empty list shows the archive sticker card (with Open Archive outside the archive); an empty album shows "Organize Your Stories" with Add to Album centred in the rest of the page
// - the standalone page's bar has a 70x50 More button (chat actions icon) whose menu lists Archive (not in the archive) and Select or Done (when the list has stories); while selecting it shows a Done text button instead

final class StoryMediaFlowTests: XCTestCase {
    func testSelectionPanelShowsWithASelectionOnStage() throws {
        let flow = try Flow(screen: "stories.media.panel")
        XCTAssertNil(flow.find("selection"))
        XCTAssertEqual(flow.calls, ["showPanel false"])
        flow.updatePanel(selection: [1, 2])
        XCTAssertNotNil(flow.find("selection"))
        XCTAssertEqual(flow.calls.last, "showPanel true")
        LayoutEngine(measurer: FixedMeasurer()).layout(flow.runtime.root, in: CGSize(width: 420, height: 50))
        let pin = try flow.element("pin")
        XCTAssertEqual(pin.frame.minX, 12)
        XCTAssertEqual(pin.frame.width, 40)
        let delete = try flow.element("delete")
        XCTAssertEqual(delete.frame.maxX, 408)
        let archive = try flow.element("archive")
        XCTAssertEqual(archive.frame.midX, 210, accuracy: 0.5)
        XCTAssertEqual(archive.frame.height, 40)
    }

    func testSelectionNeedsTheStage() throws {
        let flow = try Flow(screen: "stories.media.panel")
        flow.updatePanel(selection: [1, 2], onStage: false)
        XCTAssertNil(flow.find("selection"))
        XCTAssertFalse(flow.calls.contains("showPanel true"))
    }

    func testPanelButtonsRunTheLegacyActions() throws {
        let flow = try Flow(screen: "stories.media.panel")
        flow.updatePanel(selection: [1, 2, 3])
        try flow.tap("pin")
        try flow.tap("archive")
        XCTAssertEqual(Array(flow.calls.suffix(2)), ["pinSelected", "archiveSelected"])
        try flow.tap("delete")
        XCTAssertEqual(flow.selectionConfirmation?.text, "Are you sure you want to delete 3 stories?")
        XCTAssertEqual(flow.selectionConfirmation?.button, "Modal.Delete")
        XCTAssertEqual(flow.selectionConfirmation?.ids, [1, 2, 3])
    }

    func testDeleteSelectionSendsTheIdsDescribedInThePrompt() throws {
        let flow = try Flow(screen: "stories.media.panel")
        flow.updatePanel(selection: [51, 52])
        try flow.tap("delete")
        flow.updatePanel(selection: [52, 54, 55])
        XCTAssertEqual(flow.selectionConfirmation?.ids, [51, 52])
        XCTAssertEqual(flow.selectionConfirmation?.text, "Are you sure you want to delete 2 stories?")
    }

    func testDeleteCannotOpenConfirmationDuringPanelSlideOut() throws {
        let flow = try Flow(screen: "stories.media.panel")
        flow.updatePanel(selection: [51, 52])
        flow.updatePanel(selection: [51, 52], onStage: false)
        try flow.tap("delete")
        XCTAssertNil(flow.selectionConfirmation)
    }

    func testArchiveTitleFollowsTheList() throws {
        let flow = try Flow(screen: "stories.media.panel")
        flow.updatePanel(selection: [1])
        XCTAssertEqual(try flow.text(in: "archive"), "StoryMedia.Archive")
        flow.updatePanel(selection: [1], archived: true)
        XCTAssertEqual(try flow.text(in: "archive"), "StoryMedia.Unarchive")
    }

    func testFolderPanelShowsForAnAlbumTheUserManages() throws {
        let flow = try Flow(screen: "stories.media.panel")
        flow.updatePanel(access: true, album: true)
        XCTAssertNotNil(flow.find("folder"))
        XCTAssertEqual(flow.calls.last, "showPanel true")
        try flow.tap("add")
        XCTAssertEqual(flow.calls.last, "addStories")
        flow.updatePanel(access: false, album: true)
        XCTAssertEqual(flow.calls.last, "showPanel false")
        flow.updatePanel(access: true, album: true, hasItems: false)
        XCTAssertEqual(flow.calls.last, "showPanel false")
    }

    func testHiddenPanelKeepsItsContentWhileSlidingOut() throws {
        let flow = try Flow(screen: "stories.media.panel")
        flow.updatePanel(selection: [1, 2])
        flow.updatePanel()
        XCTAssertEqual(flow.calls.last, "showPanel false")
        XCTAssertNotNil(flow.find("selection"))
    }

    func testProfileThemeRecoloursThePanel() throws {
        let flow = try Flow(screen: "stories.media.panel")
        flow.updatePanel(selection: [1], ink: "#ff0000ff")
        let archive = try flow.element("archive")
        var color: String?
        archive.forEachDescendant { element in
            if element.kind == .text, color == nil { color = element.style.foreground?.string }
        }
        XCTAssertEqual(color, "#ff0000ff")
    }

    func testBarMenuListsTheLegacyItems() throws {
        let flow = try Flow(screen: "stories.media.bar")
        try flow.tap("more")
        XCTAssertEqual(flow.menu.map { $0.title }, ["StoryMedia.Context.Archive", "StoryMedia.Select"])
        XCTAssertEqual(flow.menu.map { $0.icon }, ["menu_archive", "menu_select_multiple"])
        flow.pick("select")
        XCTAssertEqual(flow.calls.last, "toggleSelection")
        try flow.tap("more")
        flow.pick("archive")
        XCTAssertEqual(flow.calls.last, "openArchive")
        flow.updateBar(selecting: false, archived: true, hasItems: true)
        try flow.tap("more")
        XCTAssertEqual(flow.menu.map { $0.title }, ["StoryMedia.Select"])
        flow.updateBar(selecting: false, archived: false, hasItems: false)
        try flow.tap("more")
        XCTAssertEqual(flow.menu.map { $0.title }, ["StoryMedia.Context.Archive"])
    }

    func testBarShowsDoneWhileSelecting() throws {
        let flow = try Flow(screen: "stories.media.bar")
        XCTAssertNil(flow.find("done"))
        flow.updateBar(selecting: true, archived: false, hasItems: true)
        XCTAssertNil(flow.find("more"))
        XCTAssertEqual(try flow.text(in: "done"), "Navigation.Done")
        try flow.tap("done")
        XCTAssertEqual(flow.calls.last, "toggleSelection")
    }

    func testAlbumStripListsTheChipsInOrder() throws {
        let flow = try Flow(screen: "stories.media.albums")
        flow.updateAlbums(Self.albums(selected: -1))
        XCTAssertEqual(flow.chipIds, ["chip.-1", "chip.5", "chip.7", "chip.-2"])
        XCTAssertEqual(try flow.text(in: "chip.-1"), "StoryMedia.Album.All")
        XCTAssertEqual(try flow.text(in: "chip.5"), "Trips")
        XCTAssertNotNil(flow.find("selection.-1"))
        XCTAssertNil(flow.find("selection.5"))
        var spans: Value?
        try flow.element("chip.-2").forEachDescendant { element in
            if element.kind == .text, spans == nil { spans = element.style.spans }
        }
        guard case let .list(list)? = spans, case let .record(first)? = list.first else { return XCTFail("the Add chip has no spans") }
        XCTAssertEqual(first["emoji"]?.text, "lottie:menu_add:still")
        flow.updateAlbums(Self.albums(selected: 7))
        XCTAssertNil(flow.find("selection.-1"))
        XCTAssertNotNil(flow.find("selection.7"))
    }

    func testAlbumStripLayout() throws {
        let flow = try Flow(screen: "stories.media.albums")
        flow.updateAlbums(Self.albums(selected: -1))
        LayoutEngine(measurer: FixedMeasurer()).layout(flow.runtime.root, in: CGSize(width: 2000, height: 40))
        let all = try flow.element("chip.-1")
        let add = try flow.element("chip.-2")
        XCTAssertEqual(all.frame.height, 40)
        let strip = try flow.element("albums")
        XCTAssertEqual(strip.frame.width, add.frame.maxX - all.frame.minX, accuracy: 0.5)
        XCTAssertEqual(strip.frame.minX, 2000 - strip.frame.maxX, accuracy: 1)
        LayoutEngine(measurer: FixedMeasurer()).layout(flow.runtime.root, in: CGSize(width: 200, height: 40))
        XCTAssertEqual(try flow.element("albums").frame.minX, 20)
        XCTAssertEqual(try flow.element("albums").frame.width, 160)
        let selection = try flow.element("selection.-1")
        XCTAssertEqual(selection.frame.width, all.frame.width - 4, accuracy: 0.5)
    }

    func testAlbumClicksSelectOrCreate() throws {
        let flow = try Flow(screen: "stories.media.albums")
        flow.updateAlbums(Self.albums(selected: -1))
        try flow.tap("chip.5")
        try flow.tap("chip.-1")
        try flow.tap("chip.-2")
        XCTAssertEqual(flow.calls, ["selectAlbum 5", "selectAlbum -1", "newAlbum"])
    }

    func testAlbumMenuListsTheLegacyItems() throws {
        let flow = try Flow(screen: "stories.media.albums")
        flow.updateAlbums(Self.albums(selected: -1, shareable: true))
        try flow.rightClick("chip.5")
        XCTAssertEqual(flow.menu.filter { !$0.separator }.map { $0.title }, ["StoryMedia.Album.ContextMenu.AddStories", "Modal.Share", "StoryMedia.Album.ContextMenu.Rename", "StoryMedia.Album.ContextMenu.Delete"])
        XCTAssertEqual(flow.menu.filter { !$0.separator }.map { $0.icon }, ["menu_add", "menu_share", "menu_edit", "menu_delete"])
        XCTAssertEqual(flow.menu.map { $0.separator }, [false, false, false, true, false])
        XCTAssertEqual(flow.menu.last?.destructive, true)
        flow.pick(.list([.string("add"), .int(5)]))
        try flow.rightClick("chip.5")
        flow.pick(.list([.string("share"), .int(5)]))
        try flow.rightClick("chip.7")
        flow.pick(.list([.string("rename"), .int(7)]))
        XCTAssertEqual(flow.calls, ["addToAlbum 5", "shareAlbum 5", "renameAlbum 7"])
        flow.updateAlbums(Self.albums(selected: -1, shareable: false))
        try flow.rightClick("chip.5")
        XCTAssertFalse(flow.menu.map { $0.title }.contains("Modal.Share"))
    }

    func testAlbumMenuNeedsAnAlbumAndAccess() throws {
        let flow = try Flow(screen: "stories.media.albums")
        flow.updateAlbums(Self.albums(selected: -1))
        try flow.rightClick("chip.-1")
        try flow.rightClick("chip.-2")
        XCTAssertTrue(flow.menu.isEmpty)
        flow.updateAlbums(Self.albums(selected: -1, access: false))
        try flow.rightClick("chip.5")
        XCTAssertTrue(flow.menu.isEmpty)
    }

    func testAlbumDeleteAsksFirst() throws {
        let flow = try Flow(screen: "stories.media.albums")
        flow.updateAlbums(Self.albums(selected: -1))
        flow.token = nil
        try flow.rightClick("chip.5")
        flow.pick(.list([.string("delete"), .int(5)]))
        XCTAssertNil(flow.confirm, "no confirmation while another album change runs")
        flow.token = "t1"
        try flow.rightClick("chip.5")
        flow.pick(.list([.string("delete"), .int(5)]))
        XCTAssertEqual(flow.confirm?.text, "StoryMedia.Album.ContextMenu.Delete.Confirm")
        XCTAssertEqual(flow.confirm?.button, "")
        XCTAssertFalse(flow.calls.contains { $0.hasPrefix("deleteAlbum") })
        flow.agree()
        XCTAssertEqual(flow.calls.last, "deleteAlbum 5 t1")
    }

    func testOnlyAlbumsMoveAndTheOrderIsSaved() throws {
        let flow = try Flow(screen: "stories.media.albums")
        flow.updateAlbums(Self.albums(selected: -1))
        XCTAssertTrue(try flow.element("chip.-1").style.moveDisabled)
        XCTAssertTrue(try flow.element("chip.-2").style.moveDisabled)
        XCTAssertFalse(try flow.element("chip.5").style.moveDisabled)
        XCTAssertFalse(try flow.element("chip.7").style.moveDisabled)
        try flow.move(1, 2)
        XCTAssertEqual(flow.calls.last, "reorderAlbums 5 7")
        XCTAssertEqual(flow.chipIds, ["chip.-1", "chip.7", "chip.5", "chip.-2"])
        flow.updateAlbums(Self.albums(selected: -1, access: false))
        XCTAssertTrue(try flow.element("chip.5").style.moveDisabled)
        flow.updateAlbums(.record(["chips": .list([Self.chip(-1, "all", selected: true), Self.chip(5, "album", title: "Trips"), Self.chip(-2, "add")]), "access": .bool(true), "reorder": .bool(false), "shareable": .bool(false), "ink": .string("text"), "fill": .string("text@0.05")]))
        XCTAssertTrue(try flow.element("chip.5").style.moveDisabled)
    }

    func testAlbumStripTakesTheProfileInk() throws {
        let flow = try Flow(screen: "stories.media.albums")
        var record = Self.albums(selected: -1)
        if case var .record(fields) = record {
            fields["ink"] = .string("#ff0000ff")
            fields["fill"] = .string("#ff00000d")
            record = .record(fields)
        }
        flow.updateAlbums(record)
        var color: String?
        try flow.element("chip.5").forEachDescendant { element in
            if element.kind == .text, color == nil { color = element.style.foreground?.string }
        }
        XCTAssertEqual(color, "#ff0000ff")
        XCTAssertEqual(try flow.element("selection.-1").style.background?.string, "#ff00000d")
    }

    static func chip(_ id: Int, _ kind: String, title: String = "", selected: Bool = false) -> Value {
        .record(["id": .int(id), "kind": .string(kind), "title": .string(title), "selected": .bool(selected)])
    }

    static func albums(selected: Int, access: Bool = true, shareable: Bool = false) -> Value {
        .record([
            "chips": .list([chip(-1, "all", selected: selected == -1), chip(5, "album", title: "Trips", selected: selected == 5), chip(7, "album", title: "Pets", selected: selected == 7)] + (access ? [chip(-2, "add")] : [])),
            "access": .bool(access),
            "reorder": .bool(access),
            "shareable": .bool(shareable),
            "ink": .string("text"),
            "fill": .string("text@0.05"),
        ])
    }

    static func story(_ id: String, views: String = "", privacy: Value = .null, duration: String = "") -> Value {
        .record(["id": .string(id), "art": .string("storyTile:\(id)"), "duration": .string(duration), "streamable": .bool(false), "live": .bool(false), "views": .string(views), "privacy": privacy, "tl": .double(0), "tr": .double(0), "bl": .double(0), "br": .double(0), "date": .string("Nov 21"), "seenCount": .null, "spokenDuration": .null])
    }

    static func grid(rows: [[Value]], selected: [String]? = nil, empty: String = "", showArchiveHeader: Bool = false, standalone: Bool = false, selectedImage: Value = .null) -> Value {
        var selection: [String: Value] = [:]
        for id in selected ?? [] { selection[id] = .bool(true) }
        return .record([
            "standalone": .bool(standalone), "transparent": .bool(false), "albums": .bool(false), "showArchiveHeader": .bool(showArchiveHeader), "top": .double(0), "bottom": .double(0),
            "empty": .string(empty), "selecting": .bool(selected != nil), "selected": .record(LoomRecord(selection)), "selectedImage": selectedImage,
            "block": .double(600), "left": .double(0), "tileWidth": .double(149), "tileHeight": .double(201), "radius": .double(20),
            "ink": .string("text"), "gray": .string("secondary"), "accent": .string("accent"), "fill": .string("card"), "accentText": .string("accentText"),
            "rows": .list(rows.enumerated().map { index, items in
                .record(["id": .string("row.\(index)"), "width": .double(Double(items.count * 149 - 1)), "height": .double(201), "tl": .double(20), "tr": .double(20), "bl": .double(0), "br": .double(0), "items": .list(items)])
            }),
        ])
    }

    func testGridLaysOutRowsOfCells() throws {
        let flow = try Flow(screen: "stories.media.grid")
        flow.updateGrid(Self.grid(rows: [[Self.story("a"), Self.story("b"), Self.story("c"), Self.story("d")], [Self.story("e")]]))
        flow.layout()
        let a = try flow.element("a")
        let b = try flow.element("b")
        let e = try flow.element("e")
        XCTAssertEqual(a.frame.width, 149)
        XCTAssertEqual(a.frame.height, 201)
        XCTAssertEqual(b.frame.minX - a.frame.minX, 149)
        XCTAssertEqual(flow.root(of: e).minY - flow.root(of: a).minY, 202)
        XCTAssertEqual(try flow.element("art.a").frame.width, 148)
    }

    func testGridCellOverlays() throws {
        let flow = try Flow(screen: "stories.media.grid")
        flow.updateGrid(Self.grid(rows: [[Self.story("a", views: "1.2K", privacy: .string("icon.storyMediaPinned"), duration: "00:19"), Self.story("b", privacy: .string("")), Self.story("c")]]))
        flow.layout()
        XCTAssertEqual(flow.texts(in: "a"), ["00:19", "1.2K"])
        XCTAssertEqual(flow.images(in: "a"), ["storyTile:a", "icon.storySearchViews", "icon.storyMediaPinned"])
        XCTAssertEqual(flow.images(in: "b"), ["storyTile:b"])
        XCTAssertEqual(flow.images(in: "c"), ["storyTile:c"])
    }

    func testGridClicksOpenOrToggle() throws {
        let flow = try Flow(screen: "stories.media.grid")
        flow.updateGrid(Self.grid(rows: [[Self.story("a"), Self.story("b")]]))
        flow.layout()
        try flow.tap("a")
        XCTAssertEqual(flow.calls.last, "openStory a")
        try flow.rightClick("b")
        XCTAssertEqual(flow.calls.last, "storyMenu b")
        flow.updateGrid(Self.grid(rows: [[Self.story("a"), Self.story("b")]], selected: ["b"]))
        flow.layout()
        try flow.tap("a")
        XCTAssertEqual(flow.calls.last, "toggleStory a")
        XCTAssertTrue(flow.runtime.handle("scrollEnd"))
        _ = flow.runtime.flush()
        XCTAssertEqual(flow.calls.last, "loadMore")
    }

    func testGridRendersProfileArtworkOnlyForTheSelectedMark() throws {
        let flow = try Flow(screen: "stories.media.grid")
        let rows = [[Self.story("a"), Self.story("b")]]
        let profileImage = "picked:1"
        func checkbox(in element: Element) -> Element? {
            if !element.style.checkmark.isEmpty { return element }
            return element.children.lazy.compactMap { checkbox(in: $0) }.first
        }

        flow.updateGrid(Self.grid(rows: rows, selected: ["b"], selectedImage: .string(profileImage)))
        flow.layout()

        let unchecked = try XCTUnwrap(checkbox(in: flow.element("a")))
        let checked = try XCTUnwrap(checkbox(in: flow.element("b")))
        XCTAssertEqual(unchecked.style.image, "icon.chatGroupToggleUnselected")
        XCTAssertEqual(unchecked.style.value, 0)
        XCTAssertEqual(checked.style.checkmark, profileImage)
        XCTAssertEqual(checked.style.value, 1)

        flow.updateGrid(Self.grid(rows: rows, selected: ["b"], selectedImage: .string("picked:2")))
        flow.layout()
        let updatedChecked = try XCTUnwrap(checkbox(in: flow.element("b")))
        XCTAssertEqual(updatedChecked.style.checkmark, "picked:2")
        XCTAssertEqual(updatedChecked.style.value, 1)

        flow.updateGrid(Self.grid(rows: rows, selected: ["b"]))
        flow.layout()
        let defaultChecked = try XCTUnwrap(checkbox(in: flow.element("b")))
        XCTAssertEqual(defaultChecked.style.checkmark, "icon.chatGroupToggleSelected")
    }

    func testGridEmptyStates() throws {
        let flow = try Flow(screen: "stories.media.grid")
        flow.updateGrid(Self.grid(rows: [], empty: "self"))
        XCTAssertNotNil(flow.find("sticker"))
        try flow.tap("openArchive")
        XCTAssertEqual(flow.calls.last, "openArchive")
        flow.updateGrid(Self.grid(rows: [], empty: "archive"))
        XCTAssertNotNil(flow.find("sticker"))
        XCTAssertNil(flow.find("openArchive"))
        flow.updateGrid(Self.grid(rows: [], empty: "album"))
        XCTAssertNil(flow.find("sticker"))
        try flow.tap("addStories")
        XCTAssertEqual(flow.calls.last, "addStories")
        flow.updateGrid(Self.grid(rows: []))
        XCTAssertNil(flow.find("empty"))
    }

    func testArchiveHeaderShowsAboveTheGrid() throws {
        let flow = try Flow(screen: "stories.media.grid")
        flow.updateGrid(Self.grid(rows: [[Self.story("a")]], showArchiveHeader: true, standalone: true))
        XCTAssertEqual(try flow.text(in: "header"), "Only you can see archived stories unless you choose to post them to your profile.")
    }

    func testStoryMenuItems() throws {
        let flow = try Flow(screen: "stories.media.grid")
        flow.showStoryMenu(Self.storyMenu(newAlbum: true, albums: [(1, "Trips", true, "storyAlbumPreview:1_5"), (2, "Pets", false, "")], inProfile: true, pinned: false))
        XCTAssertEqual(flow.menu.map { $0.separator ? "-" : $0.title }, ["StoryMedia.Album.ContextMenu.AddToAlbum", "-", "StoryMedia.Archive", "Message.Context.Pin", "Message.Context.Select", "-", "Message.Context.Delete"])
        XCTAssertEqual(flow.menu.filter { !$0.separator }.map { $0.icon ?? "" }, ["menu_add_to_folder", "menu_archive", "menu_pin", "menu_check_selected", "menu_delete"])
        XCTAssertEqual(flow.menu.map { $0.destructive }, [false, false, false, false, false, false, true])
        let albums = flow.menu[0].submenu
        XCTAssertEqual(albums.map { $0.separator ? "-" : $0.title }, ["StoryMedia.Album.ContextMenu.NewAlbum", "-", "Trips", "Pets"])
        XCTAssertEqual(albums[0].icon, "menu_folder_add")
        XCTAssertEqual(albums.map { $0.checked }, [false, false, true, false])
        XCTAssertEqual(albums.map { $0.image }, ["", "", "storyAlbumPreview:1_5", ""])
        XCTAssertNil(albums[2].icon)
    }

    func testStoryMenuVariants() throws {
        let flow = try Flow(screen: "stories.media.grid")
        flow.showStoryMenu(Self.storyMenu(newAlbum: false, albums: [], inProfile: false, pinned: true))
        XCTAssertEqual(flow.menu.map { $0.separator ? "-" : $0.title }, ["StoryMedia.Unarchive", "Message.Context.Unpin", "Message.Context.Select", "-", "Message.Context.Delete"])
        XCTAssertEqual(flow.menu.filter { !$0.separator }.map { $0.icon ?? "" }, ["menu_save_to_profile", "menu_unpin", "menu_check_selected", "menu_delete"])
        flow.showStoryMenu(Self.storyMenu(newAlbum: false, albums: [(3, "Food", false, "")], inProfile: true, pinned: false))
        XCTAssertEqual(flow.menu[0].submenu.map { $0.title }, ["Food"])
        flow.showStoryMenu(Self.storyMenu(newAlbum: true, albums: [], inProfile: true, pinned: false))
        XCTAssertEqual(flow.menu[0].submenu.map { $0.separator ? "-" : $0.title }, ["StoryMedia.Album.ContextMenu.NewAlbum", "-"])
    }

    func testStoryMenuPicksRunTheLegacyActions() throws {
        let flow = try Flow(screen: "stories.media.grid")
        let menu = Self.storyMenu(newAlbum: true, albums: [(1, "Trips", true, "")], inProfile: true, pinned: false)
        flow.showStoryMenu(menu)
        flow.pick(flow.menu[0].submenu[0].reply)
        XCTAssertEqual(flow.calls.last, "storyAction new b")
        flow.showStoryMenu(menu)
        flow.pick(flow.menu[0].submenu[2].reply)
        XCTAssertEqual(flow.calls.last, "storyAction album b 1")
        for (index, action) in [(2, "archive"), (3, "pin"), (4, "select"), (6, "delete")] {
            flow.showStoryMenu(menu)
            flow.pick(flow.menu[index].reply)
            XCTAssertEqual(flow.calls.last, "storyAction \(action) b")
        }
    }

    func testAlbumNamePrompt() throws {
        let flow = try Flow(screen: "stories.media.albumname")
        flow.layout(width: 350)
        try flow.tap("primary")
        XCTAssertEqual(flow.calls.last, "shake name")
        XCTAssertFalse(flow.calls.contains { $0.hasPrefix("done") })
        try flow.type("Trips", into: "name")
        XCTAssertTrue(flow.runtime.handle("submit", [.string("name")]))
        _ = flow.runtime.flush()
        XCTAssertEqual(flow.calls.last, "done Trips")
        try flow.tap("primary")
        XCTAssertEqual(flow.calls.filter { $0.hasPrefix("done") }.count, 1)
    }

    func testAlbumNamePromptCancel() throws {
        let flow = try Flow(screen: "stories.media.albumname")
        flow.layout(width: 350)
        try flow.type("Trips", into: "name")
        try flow.tap("secondary")
        XCTAssertEqual(flow.calls.last, "done ")
        XCTAssertFalse(flow.calls.contains("done Trips"))
    }

    static func storyMenu(newAlbum: Bool, albums: [(Int, String, Bool, String)], inProfile: Bool, pinned: Bool) -> Value {
        .record([
            "id": .string("b"),
            "newAlbum": .bool(newAlbum),
            "albums": .list(albums.map { .record(["id": .int($0.0), "title": .string($0.1), "contains": .bool($0.2), "image": .string($0.3)]) }),
            "inProfile": .bool(inProfile),
            "pinned": .bool(pinned),
        ])
    }

    func testSourcesDisposeWithTheScreen() throws {
        var cancellations = 0
        var flow: Flow? = try Flow(screen: "stories.media.panel", onCancel: { cancellations += 1 })
        XCTAssertNotNil(flow?.runtime)
        flow = nil
        XCTAssertEqual(cancellations, 1)
    }

    private final class Flow {
        let runtime: LoomRuntime
        private let stub: Stub

        var calls: [String] { stub.calls }
        var menu: [LoomMenuItem] { stub.menu }
        var confirm: (text: String, button: String)? { stub.confirm }
        var selectionConfirmation: (ids: [Int], text: String, button: String)? { stub.selectionConfirmation }
        var token: String? {
            get { stub.token }
            set { stub.token = newValue }
        }
        var chipIds: [String] {
            var ids: [String] = []
            runtime.root.forEachDescendant { element in
                if element.style.id.hasPrefix("chip.") { ids.append(element.style.id) }
            }
            return ids
        }

        init(screen: String, onCancel: @escaping () -> Void = {}) throws {
            let stub = Stub()
            self.stub = stub
            let libraries = LoomTelegramLibraries.registry()
            libraries.implementSource("storyMedia.panel") { _, _, update in
                stub.panel = update
                update(Self.panel(selection: [], archived: false, onStage: true, access: false, album: false, hasItems: true, ink: "text"))
                return onCancel
            }
            libraries.implementSource("storyMedia.bar") { _, _, update in
                stub.bar = update
                update(Self.bar(selecting: false, archived: false, hasItems: true))
                return onCancel
            }
            for name in ["pinSelected", "archiveSelected", "addStories", "openArchive", "toggleSelection"] {
                libraries.implementAction("storyMedia.\(name)") { _, _ in stub.calls.append(name) }
            }
            libraries.implementAction("storyMedia.confirmDeleteSelection") { args, _ in
                stub.selectionConfirmation = (args[0].asList?.compactMap(\.asInt) ?? [], args[1].text, args[2].text)
            }
            libraries.implementSource("storyMedia.albums") { _, _, update in
                stub.albums = update
                return onCancel
            }
            libraries.implementSource("storyMedia.grid") { _, _, update in
                stub.grid = update
                return onCancel
            }
            for name in ["openStory", "toggleStory", "storyMenu"] {
                libraries.implementAction("storyMedia.\(name)") { args, _ in stub.calls.append("\(name) \(args[0].text)") }
            }
            libraries.implementAction("storyMedia.loadMore") { _, _ in stub.calls.append("loadMore") }
            libraries.implementAction("storyMedia.storyAction") { args, _ in stub.calls.append("storyAction " + args.map { $0.asInt.map(String.init) ?? $0.text }.joined(separator: " ")) }
            libraries.implementAction("ui.shake") { args, _ in stub.calls.append("shake \(args[0].text)") }
            libraries.implementAction("ui.done") { args, _ in stub.calls.append("done \(args.first?.text ?? "")") }
            for name in ["selectAlbum", "addToAlbum", "shareAlbum", "renameAlbum"] {
                libraries.implementAction("storyMedia.\(name)") { args, _ in stub.calls.append("\(name) \(args[0].asInt ?? 0)") }
            }
            libraries.implementAction("storyMedia.newAlbum") { _, _ in stub.calls.append("newAlbum") }
            libraries.implementAction("storyMedia.prepareDelete") { args, call in
                guard let token = stub.token else { return }
                call.send(args[0].text, [args[1], .string(token)])
            }
            libraries.implementAction("storyMedia.deleteAlbum") { args, _ in stub.calls.append("deleteAlbum \(args[0].asInt ?? 0) \(args[1].text)") }
            libraries.implementAction("storyMedia.reorderAlbums") { args, _ in stub.calls.append("reorderAlbums \(args[0].asInt ?? 0) \(args[1].asInt ?? 0)") }
            libraries.implementAction("storyMedia.showPanel") { args, _ in stub.calls.append("showPanel \(args[0].isTruthy)") }
            libraries.implementAction("ui.menu") { args, call in
                stub.menu = LoomMenuItem.parse(args[1])
                stub.reply = { call.send(args[0].text, [$0]) }
            }
            libraries.implementAction("ui.confirm") { args, call in
                stub.confirm = (args[2].text, args[3].text)
                stub.agree = { call.send(args[0].text, []) }
            }
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let url = root.appendingPathComponent("StoriesUI/Sources/StoriesUI/Loom/\(screen).loom")
            let document = try LoomCompiler.compile(String(contentsOf: url, encoding: .utf8), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
            let environment = DefaultEnvironment(strings: ["StoryMedia.DeleteConfirm_other": "Are you sure you want to delete %d stories?", "StoryMedia.ArchiveText": "Only you can see archived stories unless you choose to post them to your profile."])
            runtime = LoomRuntime(document: try Document(data: document.encoded()), environment: environment, lazy: screen != "stories.media.grid", libraries: libraries, trust: .app)
            runtime.activateSources()
            _ = runtime.flush()
        }

        static func panel(selection: [Int], archived: Bool, onStage: Bool, access: Bool, album: Bool, hasItems: Bool, ink: String) -> Value {
            .record(["selection": .list(selection.map(Value.int)), "archived": .bool(archived), "onStage": .bool(onStage), "access": .bool(access), "album": .bool(album), "hasItems": .bool(hasItems), "ink": .string(ink), "tint": .null, "addTint": .string("accent")])
        }

        static func bar(selecting: Bool, archived: Bool, hasItems: Bool) -> Value {
            .record(["selecting": .bool(selecting), "archived": .bool(archived), "hasItems": .bool(hasItems)])
        }

        func updatePanel(selection: [Int] = [], archived: Bool = false, onStage: Bool = true, access: Bool = false, album: Bool = false, hasItems: Bool = true, ink: String = "text") {
            stub.panel?(Self.panel(selection: selection, archived: archived, onStage: onStage, access: access, album: album, hasItems: hasItems, ink: ink))
            _ = runtime.flush()
        }

        func updateBar(selecting: Bool, archived: Bool, hasItems: Bool) {
            stub.bar?(Self.bar(selecting: selecting, archived: archived, hasItems: hasItems))
            _ = runtime.flush()
        }

        func updateAlbums(_ value: Value) {
            stub.albums?(value)
            _ = runtime.flush()
        }

        func updateGrid(_ value: Value) {
            stub.grid?(value)
            _ = runtime.flush()
        }

        func root(of element: Element) -> CGRect {
            var frame = element.frame
            var current = element.parent
            while let parent = current {
                frame = frame.offsetBy(dx: parent.frame.minX, dy: parent.frame.minY)
                current = parent.parent
            }
            return frame
        }

        func texts(in id: String) -> [String] {
            var texts: [String] = []
            func walk(_ element: Element) {
                if element.kind == .text { texts.append(element.style.text) }
                element.children.forEach(walk)
            }
            find(id).map(walk)
            return texts
        }

        func images(in id: String) -> [String] {
            var images: [String] = []
            func walk(_ element: Element) {
                if element.kind == .image { images.append(element.style.image) }
                element.children.forEach(walk)
            }
            find(id).map(walk)
            return images
        }

        func showStoryMenu(_ menu: Value) {
            stub.menu = []
            XCTAssertTrue(runtime.handle("storyMenu", [menu]))
            _ = runtime.flush()
        }

        func type(_ text: String, into id: String) throws {
            var field: Element?
            try element(id).forEachDescendant { element in
                if field == nil, element.style.binding != nil { field = element }
            }
            let element = try XCTUnwrap(field ?? find(id).flatMap { $0.style.binding != nil ? $0 : nil })
            runtime.writeBinding(element, .string(text))
            _ = runtime.flush()
        }

        func rightClick(_ id: String) throws {
            stub.menu = []
            let element = try element(id)
            runtime.perform(action: try XCTUnwrap(element.style.onMenu), on: element)
            _ = runtime.flush()
        }

        func move(_ from: Int, _ to: Int) throws {
            var loop: Element?
            runtime.root.forEachDescendant { element in
                if loop == nil, element.style.onMove != nil { loop = element }
            }
            let element = try XCTUnwrap(loop)
            runtime.perform(action: try XCTUnwrap(element.style.onMove), on: element, arguments: [.int(from), .int(to)])
            _ = runtime.flush()
        }

        func pick(_ reply: Value) {
            func all(_ items: [LoomMenuItem]) -> [LoomMenuItem] { items.flatMap { [$0] + all($0.submenu) } }
            guard all(stub.menu).contains(where: { $0.reply == reply && !$0.separator && $0.submenu.isEmpty }) else {
                XCTFail("no menu item \(reply)")
                return
            }
            stub.reply?(reply)
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            _ = runtime.flush()
        }

        func find(_ id: String) -> Element? {
            var found: Element?
            runtime.root.forEachDescendant { element in
                if found == nil, element.style.id == id { found = element }
            }
            return found ?? descendant(runtime.root, id: id)
        }

        private func descendant(_ element: Element, id: String) -> Element? {
            if element.style.id == id { return element }
            for child in element.children {
                if let match = descendant(child, id: id) { return match }
            }
            return nil
        }

        func layout(width: CGFloat = 600) {
            _ = runtime.flush()
            LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: CGSize(width: width, height: 800))
        }

        func element(_ id: String) throws -> Element {
            return try XCTUnwrap(find(id))
        }

        func text(in id: String) throws -> String? {
            var text: String?
            try element(id).forEachDescendant { element in
                if text == nil, element.kind == .text { text = element.style.text }
            }
            return text
        }

        func tap(_ id: String) throws {
            let element = try element(id)
            runtime.perform(action: try XCTUnwrap(element.style.onTap), on: element)
            _ = runtime.flush()
        }

        func pick(_ id: String) {
            guard let item = stub.menu.first(where: { $0.reply == .string(id) }) else {
                XCTFail("no menu item \(id)")
                return
            }
            stub.reply?(item.reply)
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            _ = runtime.flush()
        }

        func agree() {
            stub.agree?()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            _ = runtime.flush()
        }

        private final class Stub {
            var panel: ((Value) -> Void)?
            var bar: ((Value) -> Void)?
            var albums: ((Value) -> Void)?
            var grid: ((Value) -> Void)?
            var token: String? = "token"
            var calls: [String] = []
            var menu: [LoomMenuItem] = []
            var reply: ((Value) -> Void)?
            var confirm: (text: String, button: String)?
            var agree: (() -> Void)?
            var selectionConfirmation: (ids: [Int], text: String, button: String)?
        }
    }
}
