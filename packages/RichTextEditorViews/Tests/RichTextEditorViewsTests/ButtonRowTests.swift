import Foundation
import LoomCore
import XCTest
@testable import RichTextEditorViews
import RichTextEditorCore

@available(macOS 12, *)
final class ButtonRowTests: AppKitTestCase {
    private let mapper = AttributedStringMapper()
    private let metrics = RichTextButtonMetrics.default

    func testButtonWeightOverridesRoundTrip() {
        var copy = RichTextButtonMetrics.default
        XCTAssertEqual(copy.inlineFontWeight, .medium)
        XCTAssertEqual(copy.blockFontWeight, .semibold)
        copy.inlineFontWeight = .init(rawValue: 0.125)
        XCTAssertEqual(copy.inlineFontWeight.rawValue, 0.125)
        XCTAssertEqual(copy.blockFontWeight, .semibold)
        XCTAssertNotEqual(copy, RichTextButtonMetrics.default)
        copy.inlineFontWeight = .medium
        copy.blockFontWeight = .bold
        XCTAssertEqual(copy.blockFontWeight, .bold)
        XCTAssertNotEqual(copy, RichTextButtonMetrics.default)
        copy.blockFontWeight = .semibold
        XCTAssertEqual(copy, RichTextButtonMetrics.default)
    }

    private func button(_ label: String, action: ButtonAction = .url("https://example.com")) -> ButtonRef {
        ButtonRef(label: [TextRun(text: label)], action: action)
    }

    private func pack(_ buttons: [ButtonRef], alignment: ButtonRowAlignment, width: CGFloat, isRTL: Bool = false)
        -> (attachments: [ButtonTextAttachment], frames: [CGRect], totalHeight: CGFloat) {
        richTextPackButtonRow(buttons: buttons, alignment: alignment, availableWidth: width,
                              metrics: metrics, isRTL: isRTL) { [mapper] b, maxWidth, padding in
            mapper.buttonAttachment(button: b, isBlockPill: true, maxWidth: maxWidth, horizontalPadding: padding)
        }
    }

    private func rowCanvas(_ blocks: [Block]) -> DocumentCanvasSession {
        makeCanvas(blocks, width: 400, height: 400)
    }

    func test_packingAlignmentRTLWrappingTruncationBadgesAndArtwork() throws {
        for title in ["Open", "Test 👻", "", "Long clipped label with several letters"] {
            let a = mapper.buttonAttachment(button: button(title), isBlockPill: true, maxWidth: 120)
            XCTAssertGreaterThan(a.size.width, 0)
            XCTAssertGreaterThan(a.size.height, 0)
        }

        XCTAssertTrue(pack([], alignment: .justify, width: 300).frames.isEmpty)
        XCTAssertTrue(pack([button("A")], alignment: .justify, width: 0).frames.isEmpty)

        let just = pack([button("A"), button("B"), button("C")], alignment: .justify, width: 306)
        let expW = (306 - metrics.blockSpacing * 2) / 3
        XCTAssertEqual(just.frames.count, 3)
        XCTAssertEqual(just.frames[1].minX, expW + metrics.blockSpacing, accuracy: 0.5)
        XCTAssertEqual(just.totalHeight, metrics.blockRowHeight)
        for f in just.frames { XCTAssertEqual(f.width, expW, accuracy: 0.5); XCTAssertEqual(f.height, metrics.blockRowHeight) }

        let wrap = pack((0..<9).map { button("B\($0)") }, alignment: .justify, width: 400)
        XCTAssertEqual(wrap.frames[8].minY, metrics.blockRowHeight + metrics.blockSpacing)
        XCTAssertEqual(wrap.frames[8].width, 400, accuracy: 0.5)
        XCTAssertEqual(wrap.totalHeight, metrics.blockRowHeight * 2 + metrics.blockSpacing)

        let degen = pack((0..<8).map { button("B\($0)") }, alignment: .justify, width: 24)
        XCTAssertTrue(degen.frames.allSatisfy { $0.maxX <= 24.5 })

        let center = pack([button("A"), button("B")], alignment: .center, width: 400)
        let rowW = center.frames[0].width + metrics.blockSpacing + center.frames[1].width
        XCTAssertEqual(center.frames[0].minX, (400 - rowW) / 2, accuracy: 0.5)
        XCTAssertEqual(center.frames[0].width, center.attachments[0].size.width + max(0, metrics.blockIconReserve - center.attachments[0].horizontalPadding) * 2, accuracy: 0.5)

        let ltr = pack([button("First"), button("Second")], alignment: .left, width: 400)
        let rtl = pack([button("First"), button("Second")], alignment: .left, width: 400, isRTL: true)
        XCTAssertLessThan(ltr.frames[0].minX, ltr.frames[1].minX)
        XCTAssertGreaterThan(rtl.frames[0].minX, rtl.frames[1].minX)
        XCTAssertEqual(rtl.frames[0].maxX, 400, accuracy: 0.5)

        let trunc = pack([button(String(repeating: "M", count: 40), action: .disabled)], alignment: .justify, width: 120)
        XCTAssertTrue(trunc.attachments[0].isTruncated)
        XCTAssertEqual(trunc.attachments[0].horizontalPadding, metrics.blockMinimumHorizontalPadding)

        for (label, action, expected) in [
            ("A", ButtonAction.url("https://x.y"), 28.0),
            ("G", .url("🎁"), 0.0),
            ("G", .url("👩‍💻"), 0.0),
            ("G", .url("🎁🎁"), 28.0),
            ("G", .url("1"), 28.0),
            ("C", .copyText("s"), 28.0),
            ("Later", .disabled, 0.0),
            ("Open", .disabled, 28.0),
            ("Profile", .disabled, 30.0),
            ("X", .unsupported(kind: "replyMarkupButtonAction", payload: ""), metrics.blockIconReserve),
        ] {
            XCTAssertEqual(richTextButtonBadgeReserve(button(label, action: action), metrics: metrics), expected)
        }
    }

    func test_boxGeometryRoundTripFragmentsAndInlineMapperStyles() throws {
        let empty = ButtonRowBox(row: ButtonRowBlock(id: BlockID.generate()), mapper: mapper, width: 300)
        XCTAssertEqual(empty.nodeSize, 3); XCTAssertEqual(empty.height, metrics.blockRowHeight)
        let two = ButtonRowBox(row: ButtonRowBlock(id: BlockID.generate(), buttons: [button("A"), button("B")]), mapper: mapper, width: 300)
        two.nodeStart = 10; two.frame = CGRect(x: 0, y: 0, width: 300, height: two.height)
        XCTAssertTrue((two.nodeSize, two.textLength) == (4, 0)); XCTAssertTrue(two.leafRegions().isEmpty)
        let second = two.pillCanvasRect(1)!
        XCTAssertEqual(two.closestPosition(toCanvasPoint: CGPoint(x: second.midX, y: second.midY)), 12)
        XCTAssertEqual(two.closestPosition(toCanvasPoint: CGPoint(x: -50, y: -50)), 11)

        let row = ButtonRowBlock(id: BlockID.generate(),
                                 buttons: [ButtonRef(label: [TextRun(text: "Open")], action: .url("https://x.y"), color: .danger, isLink: false),
                                           ButtonRef(label: [TextRun(text: "Later")], action: .disabled)], alignment: .center)
        let vOut = DocumentCanvasSession()
        vOut.setOutgoingBlocks([.paragraph(ParagraphBlock(id: BlockID.generate(), runs: [TextRun(text: "Hi")])), .buttonRow(row)], width: 400)
        guard case let .buttonRow(back) = vOut.outgoingBlocks()[1] else { return XCTFail() }
        XCTAssertEqual(back, row)

        let unsupported = ButtonAction.unsupported(kind: "replyMarkupButtonAction", payload: "blob")
        let frag: [Block] = [.buttonRow(ButtonRowBlock(id: BlockID.generate(), buttons: [ButtonRef(label: [TextRun(text: "Do")], action: unsupported)]))]
        for (downgrade, expected) in [(false, unsupported), (true, ButtonAction.disabled)] {
            let v = rowCanvas([para("p", "Hi")])
            v.setCaret(global: v.boxes[0].textStart + 2)
            v.insertFragment(frag, downgradeUnsupportedActions: downgrade)
            XCTAssertEqual((v.boxes.first { $0 is ButtonRowBox } as? ButtonRowBox)?.buttons.first?.action, expected)
        }

        var ca = CharacterAttributes(); ca.button = ButtonRef(label: [TextRun(text: "Tap")], action: .copyText("secret"))
        let attrs = mapper.attributes(for: ca, style: .body)
        let inline = try XCTUnwrap(ButtonTextAttachment.attribute(attrs[.attachment]))
        XCTAssertEqual(mapper.characterAttributes(from: attrs).button, ca.button)
        XCTAssertEqual(inline.label.firstFont, LoomFont.systemFont(ofSize: metrics.inlineFontSize, weight: .medium))
        XCTAssertEqual(mapper.buttonAttachment(button: ca.button!, isBlockPill: true, maxWidth: nil).label.firstFont,
                       LoomFont.systemFont(ofSize: metrics.blockFontSize, weight: .semibold))

        var linkCa = CharacterAttributes(); linkCa.button = ButtonRef(label: [TextRun(text: "Tap")], action: .url("https://t.me"), isLink: true)
        let linkAtt = try XCTUnwrap(ButtonTextAttachment.attribute(mapper.attributes(for: linkCa, style: .body)[.attachment]))
        XCTAssertEqual(linkAtt.horizontalPadding, 0); XCTAssertEqual(linkAtt.colors.fill, .clear)
        XCTAssertEqual(linkAtt.colors.label, mapper.appearance.linkColor)
        XCTAssertEqual(linkAtt.label.firstFont?.pointSize, mapper.styleSheet.font(for: .body, attributes: CharacterAttributes()).pointSize)

        let emojiBtn = ButtonRef(label: [TextRun(text: "🎁")], action: .url("https://t.me"))
        XCTAssertEqual(mapper.buttonAttachment(button: emojiBtn, isBlockPill: false, maxWidth: nil).label.firstFont!.pointSize, metrics.inlineFontSize * 0.75, accuracy: 0.01)
        XCTAssertEqual(mapper.buttonAttachment(button: emojiBtn, isBlockPill: true, maxWidth: nil).label.firstFont!.pointSize, metrics.blockFontSize)

        var eAttrs = CharacterAttributes(); eAttrs.emoji = EmojiRef(id: "42", instanceID: "i1")
        let withCE = mapper.buttonAttachment(button: ButtonRef(label: [TextRun(text: "Go "), TextRun(text: "\u{FFFC}", attributes: eAttrs)], action: .url("https://t.me")), isBlockPill: true, maxWidth: nil)
        let plainCE = mapper.buttonAttachment(button: ButtonRef(label: [TextRun(text: "Go ")], action: .url("https://t.me")), isBlockPill: true, maxWidth: nil)
        let pillFont = LoomFont.systemFont(ofSize: metrics.blockFontSize, weight: .semibold)
        XCTAssertEqual(withCE.size.width - plainCE.size.width, pillFont.ascender - pillFont.descender, accuracy: 0.5)
        XCTAssertEqual(withCE.label.size.width, withCE.size.width - withCE.horizontalPadding * 2, accuracy: 1.0)
    }

    func testPastedButtonsHaveIndependentEmojiInTheirLabels() throws {
        var emoji = CharacterAttributes(), inline = CharacterAttributes()
        emoji.emoji = EmojiRef(id: "42", instanceID: "original")
        let button = ButtonRef(label: [TextRun(text: "\u{FFFC}", attributes: emoji)], action: .url("https://t.me"))
        inline.button = button
        let canvas = rowCanvas([para("p")])
        canvas.setCaret(global: canvas.boxes[0].textStart)
        canvas.insertFragment([.paragraph(ParagraphBlock(id: .generate(), runs: [TextRun(text: "\u{FFFC}", attributes: inline)])),
                               .buttonRow(ButtonRowBlock(id: .generate(), buttons: [button]))])
        let first = try XCTUnwrap(canvas.currentParagraphs().first?.runs.first?.attributes.button?.label.first?.attributes.emoji)
        let second = try XCTUnwrap((canvas.boxes.last as? ButtonRowBox)?.buttons.first?.label.first?.attributes.emoji)
        XCTAssertEqual([first.id, second.id], ["42", "42"])
        XCTAssertEqual(Set([first.instanceID, second.instanceID, "original"]).count, 3)
    }

    func test_deletionNavigationCaretAndStacking() {
        let v1 = rowCanvas([para("p", "Hi"), .buttonRow(ButtonRowBlock(id: BlockID("r"), buttons: [button("A"), button("B")]))])
        let b1 = v1.boxes[1] as! ButtonRowBox
        v1.setCaret(global: b1.nodeStart); v1.performDeleteBackward()
        XCTAssertEqual(v1.boxes.count, 2); XCTAssertEqual(v1.head, v1.boxes[0].textStart + 2)
        v1.setCaret(global: b1.nodeStart + 2); v1.performDeleteBackward()
        XCTAssertEqual((v1.boxes[1] as! ButtonRowBox).buttons.map(\.labelText), ["A"])
        v1.performDeleteBackward()
        XCTAssertEqual(v1.boxes.count, 1); XCTAssertEqual(v1.head, v1.boxes[0].textStart + 2)

        let vOnly = rowCanvas([.buttonRow(ButtonRowBlock(id: BlockID("r"), buttons: [button("A")]))])
        vOnly.setCaret(global: vOnly.boxes[0].nodeStart + 1); vOnly.performDeleteBackward()
        XCTAssertEqual(vOnly.boxes.count, 1); XCTAssertTrue(vOnly.boxes[0] is BlockBox)
        vOnly.view.insertText("x", replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertEqual((vOnly.boxes[0] as! BlockBox).textLength, 1)

        let vAdj = rowCanvas([para("p", "Hi"), .buttonRow(ButtonRowBlock(id: BlockID("r1"), buttons: [button("A")])), .buttonRow(ButtonRowBlock(id: BlockID("r2"), buttons: [button("B")]))])
        vAdj.setCaret(global: vAdj.boxes[1].nodeStart + 1); vAdj.performDeleteBackward()
        XCTAssertEqual(vAdj.boxes.count, 2); XCTAssertEqual(vAdj.head, vAdj.boxes[0].textStart + 2)
        vAdj.performDeleteBackward()
        XCTAssertEqual((vAdj.boxes[0] as! BlockBox).textLength, 1)
        XCTAssertEqual((vAdj.boxes.last as? ButtonRowBox)?.buttons.map(\.labelText), ["B"])

        let vAll = rowCanvas([para("p", "Hi"), .buttonRow(ButtonRowBlock(id: BlockID("r"), buttons: [button("A")]))])
        vAll.selectAllText(); vAll.performDeleteBackward()
        XCTAssertFalse(vAll.boxes.contains { $0 is ButtonRowBox })

        let vNav = rowCanvas([para("p1", "Hi"), .buttonRow(ButtonRowBlock(id: BlockID("r1"), buttons: [button("A1"), button("A2")])),
                              .buttonRow(ButtonRowBlock(id: BlockID("r2"), buttons: [button("B1"), button("B2")])), para("p2", "Yo")])
        let ra = vNav.boxes[1] as! ButtonRowBox, rb = vNav.boxes[2] as! ButtonRowBox
        let p1End = vNav.boxes[0].textStart + 2
        let stops = [p1End, ra.nodeStart + 1, ra.nodeStart + 2, rb.nodeStart + 1, rb.nodeStart + 2, vNav.boxes[3].textStart]
        for (from, to) in zip(stops, stops.dropFirst()) {
            XCTAssertEqual(vNav.nextTextPosition(after: from), to)
            XCTAssertEqual(vNav.prevTextPosition(before: to), from)
        }
        XCTAssertEqual(rb.frame.minY - ra.frame.maxY, 8, accuracy: 0.5)
        let pillRect = ra.pillCanvasRect(0)!
        let caretRect = vNav.caretRect(forGlobal: ra.nodeStart + 1)
        XCTAssertEqual(caretRect.minX, pillRect.maxX + 1, accuracy: 0.5)
        XCTAssertEqual(caretRect.height, pillRect.height, accuracy: 0.5)
        XCTAssertEqual(vNav.verticalPosition(from: rb.nodeStart + 1, down: true), vNav.boxes[3].textStart)
        XCTAssertEqual(vNav.verticalPosition(from: ra.nodeStart + 1, down: false), p1End)
        XCTAssertNotNil(vNav.buttonRowPill(at: vNav.verticalPosition(from: vNav.boxes[0].textStart, down: true)))

        let vTrail = rowCanvas([para("p", "Up"), .buttonRow(ButtonRowBlock(id: BlockID("r"), buttons: [button("A")]))])
        let tPill = vTrail.boxes[1].nodeStart + 1
        XCTAssertEqual(vTrail.verticalPosition(from: tPill, down: true), tPill)

        let vMed = makeCanvas([.core(para("p", "Hi")), .core(.buttonRow(ButtonRowBlock(id: BlockID("r"), buttons: [button("A")]))), .media(MediaBlock(id: BlockID("img"), kind: .image, mediaID: "x"))], width: 400)
        XCTAssertEqual(vMed.nextTextPosition(after: vMed.boxes[1].nodeStart + 1), vMed.boxes[2].nodeStart)
        let back = vMed.prevTextPosition(before: vMed.boxes[2].nodeStart)
        XCTAssertEqual(back, vMed.boxes[1].nodeStart + 1); XCTAssertTrue(vMed.isRenderablePosition(back))
    }

    func test_insertCommandsGuardsInlineButtonsTypingAndSheets() {
        let filled = ButtonRef(label: [TextRun(text: "Go")], action: .url("https://t.me"), color: .primary)
        for button in [nil, filled] {
            let view = rowCanvas([para("p")])
            view.setCaret(global: view.boxes[0].textStart)
            if let button { view.insertButtonRow(with: button) } else { view.insertButtonRow() }
            guard let row = view.boxes[0] as? ButtonRowBox else { return XCTFail() }
            XCTAssertTrue((row.buttons.count, row.alignment, view.head) == (1, .justify, row.nodeStart + 1))
            if let button { XCTAssertEqual(row.buttons, [button]) }
        }

        let vMid = rowCanvas([para("p", "HelloWorld")])
        vMid.setCaret(global: vMid.boxes[0].textStart + 5); vMid.insertButtonRow()
        XCTAssertEqual(vMid.boxes.count, 3)
        XCTAssertEqual((vMid.boxes[0] as? BlockBox)?.currentParagraph().text, "Hello")
        XCTAssertEqual((vMid.boxes[2] as? BlockBox)?.currentParagraph().text, "World")

        for (offset, index) in [(2, 1), (0, 0)] {
            let view = rowCanvas([para("p", "Hi")])
            let undo = withUndo(view) { view.setCaret(global: view.boxes[0].textStart + offset); view.insertButtonRow() }
            XCTAssertTrue(view.boxes.count == 2 && view.boxes[index] is ButtonRowBox)
            undo.undo()
            XCTAssertEqual(view.boxes.count, 1)
        }

        let vCode = rowCanvas([codeBlock("c", language: nil, "let x = 1")])
        vCode.setCaret(global: vCode.boxes[0].textStart + 3)
        XCTAssertFalse(vCode.canInsertButtonRow); XCTAssertFalse(vCode.canInsertInlineButton)
        vCode.insertInlineButton(with: filled)
        vCode.selectedGlobalRange = (vCode.boxes[0].textStart + 4, vCode.boxes[0].textStart + 5)
        XCTAssertFalse(vCode.canInsertInlineButton); vCode.insertInlineButton(with: filled)
        guard case .code(let code)? = vCode.currentBlocks().first else { return XCTFail() }
        XCTAssertEqual(code.runs.first?.text, "let x = 1")

        let vTab = rowCanvas([.table(TableBlock(id: BlockID("t"), columns: [ColumnSpec(width: 120)], rows: [Row(id: BlockID("r"), isHeader: true, cells: [cell("c", "T")])]))])
        vTab.setCaret(global: (vTab.boxes[0] as! TableBlockBox).cellTextStart(row: 0, column: 0)!)
        XCTAssertFalse(vTab.canInsertButtonRow); vTab.insertButtonRow(); XCTAssertEqual(vTab.boxes.count, 1)

        let vInl = rowCanvas([para("p", "Click here please")])
        let start = vInl.boxes[0].textStart
        vInl.selectedGlobalRange = (start + 6, start + 10)
        vInl.insertInlineButton(with: ButtonRef(label: [TextRun(text: "here")], action: .url("")))
        XCTAssertEqual((vInl.boxes[0] as! BlockBox).currentParagraph().text, "Click \u{FFFC} please")
        let atomPos = vInl.head - 1
        var updated = ButtonRef(label: [TextRun(text: "there")], action: .url("https://t.me")); updated.color = .danger
        vInl.replaceInlineButton(at: atomPos, with: updated)
        XCTAssertEqual((vInl.boxes[0] as! BlockBox).currentParagraph().runs.first { $0.attributes.button != nil }?.attributes.button, updated)
        vInl.replaceInlineButton(at: atomPos, with: nil)
        XCTAssertEqual((vInl.boxes[0] as! BlockBox).currentParagraph().text, "Click  please")
        vInl.setCaret(global: start + 5); XCTAssertTrue(vInl.canInsertInlineButton)
        vInl.insertInlineButton(with: filled)
        XCTAssertEqual((vInl.boxes[0] as! BlockBox).currentParagraph().runs.first { $0.attributes.button != nil }?.attributes.button, filled)

        let vRow = rowCanvas([para("p", "Hi"), .buttonRow(ButtonRowBlock(id: BlockID("row"), buttons: [button("A")]))])
        let rBox = vRow.boxes[1] as! ButtonRowBox
        XCTAssertFalse(rBox.showsMenuAffordance)
        let plainW = rBox.pillFrames[0].width
        var captured: ((ButtonRef?) -> Void)?
        vRow.buttonEditRequested = { _, _, cb in captured = cb }
        XCTAssertTrue(rBox.showsMenuAffordance); XCTAssertLessThan(rBox.pillFrames[0].width, plainW)
        XCTAssertTrue(rBox.hitsMenuButton(atCanvasPoint: CGPoint(x: rBox.frame.minX + rBox.menuButtonFrame.midX, y: rBox.frame.minY + rBox.menuButtonFrame.midY)))
        vRow.requestNewButton(forRow: BlockID("row")); captured?(nil)
        XCTAssertEqual(rBox.buttons.map(\.labelText), ["A"])
        vRow.requestNewButton(forRow: BlockID("row")); captured?(ButtonRef(label: [TextRun(text: "B")], action: .url("https://t.me")))
        XCTAssertEqual(rBox.buttons.map(\.labelText), ["A", "B"])
        vRow.setButtonRowAlignment(rowID: BlockID("row"), .center); XCTAssertEqual(rBox.alignment, .center)
        vRow.setCaret(global: rBox.nodeStart + 1); vRow.insertParagraphBreak()
        XCTAssertEqual((vRow.boxes[2] as? BlockBox)?.currentParagraph().text, "")
        vRow.setCaret(global: rBox.nodeStart + 1); vRow.commitText("x")
        XCTAssertEqual((vRow.boxes[2] as? BlockBox)?.currentParagraph().text, "x")
        vRow.deleteButtonRow(rowID: BlockID("row")); XCTAssertFalse(vRow.boxes.contains { $0 is ButtonRowBox })

        let vId = rowCanvas([.buttonRow(ButtonRowBlock(id: BlockID("row"), buttons: [button("A"), button("B")]))])
        var idCap: ((ButtonRef?) -> Void)?
        vId.buttonEditRequested = { clicked, _, cb in XCTAssertEqual(clicked.labelText, "B"); idCap = cb }
        let idBox = vId.boxes[0] as! ButtonRowBox
        let pillB = idBox.pillCanvasRect(1)!
        XCTAssertTrue(vId.handleButtonClickIfNeeded(at: CGPoint(x: pillB.midX, y: pillB.midY)))
        vId.editing { vId.deleteButtonPill(row: idBox, index: 0) }
        let b2 = ButtonRef(label: [TextRun(text: "B2")], action: .url("https://t.me"))
        idCap?(b2)
        XCTAssertEqual(idBox.buttons, [b2])
    }
}
