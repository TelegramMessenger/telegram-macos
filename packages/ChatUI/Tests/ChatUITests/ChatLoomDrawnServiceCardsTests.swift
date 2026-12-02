import AppKit
import XCTest
import TGUIKit
@testable import ChatUI

final class ChatLoomDrawnServiceCardsTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    private func text(_ string: String, font: NSFont = .normal(.text)) -> TextViewLayout {
        let layout = TextViewLayout(.initialize(string: string, color: .black, font: font), alignment: .center)
        layout.measure(width: .greatestFiniteMagnitude)
        return layout
    }

    func testCenteringMatchesTGUIKitCenterFrameX() {
        XCTAssertEqual(ChatLoomDrawnCard.centeredX(200, in: 600), 200)
        XCTAssertEqual(ChatLoomDrawnCard.centeredX(81, in: 200), CGFloat(roundf(Float(119) / 2)))
        XCTAssertEqual(ChatLoomDrawnCard.centeredX(160, in: 401), CGFloat(roundf(Float(241) / 2)))
    }

    func testViewButtonUsesTextButtonSizeToFitAdditionAndCentredText() throws {
        let button = try XCTUnwrap(ChatLoomDrawnCard.button("View", font: .normal(.text), color: .white, addition: NSMakeSize(20, 12)))
        let size = button.layout.layoutSize
        XCTAssertEqual(button.size, CGSize(width: size.width + 20, height: size.height + 12))
        let frame = button.frame(centeredIn: 200, y: 150)
        XCTAssertEqual(frame.minX, ChatLoomDrawnCard.centeredX(button.size.width, in: 200))
        XCTAssertEqual(frame.minY, 150)
        let origin = button.textOrigin(in: frame)
        XCTAssertEqual(origin.x, frame.minX + round((frame.width - size.width) / 2))
        XCTAssertEqual(origin.y, frame.minY + floor((frame.height - size.height) / 2))
    }

    func testGroupsOffsetRegionsAndInteractiveTextFrames() {
        var card = ChatLoomDrawnCard(kind: .community, families: .serviceCards)
        card.open("row", frame: CGRect(x: 0, y: 0, width: 400, height: 260))
        let service = text("Service")
        card.add(.text(service, CGPoint(x: 10, y: 6)))
        card.open("community", frame: CGRect(x: 100, y: 30, width: 200, height: 200), radius: 20, clips: true, appears: true)
        let body = text("Body")
        card.add(.text(body, CGPoint(x: 5, y: 100)))
        card.role(body, .body, selectable: true)
        card.region("button", CGRect(x: 70, y: 150, width: 60, height: 30))
        XCTAssertEqual(card.regions.first?.frame, CGRect(x: 170, y: 180, width: 60, height: 30))
        let texts = card.interactiveTexts
        XCTAssertEqual(texts.count, 2)
        XCTAssertEqual(texts[1].frame.origin, CGPoint(x: 105, y: 130))
        XCTAssertEqual(texts[1].role, .body)
        XCTAssertTrue(texts[1].selectable)
        XCTAssertFalse(texts[0].selectable)
    }

    func testPhotoAnchorLocatesTheGallerySourceWithoutTakingTheCardTap() {
        var card = ChatLoomDrawnCard(kind: .suggestPhoto, families: .serviceCards)
        card.open("card", frame: CGRect(x: 100, y: 20, width: 200, height: 180))
        let photo = CGRect(x: 50, y: 10, width: 100, height: 100)
        card.anchor("photo", photo)
        card.region("card", CGRect(x: 0, y: 0, width: 200, height: 180))
        let anchors = card.registeredAnchors
        let photoFrame = photo.offsetBy(dx: 100, dy: 20)
        XCTAssertEqual(anchors.first(where: { $0.id == "card:photo" })?.frame, photoFrame)
        let center = CGPoint(x: photoFrame.midX, y: photoFrame.midY)
        XCTAssertEqual(anchors.last(where: { $0.frame.contains(center) })?.id, "card:card")
        XCTAssertTrue(card.regions.allSatisfy { $0.name != "photo" })
    }

    func testStripTextsAreAdmittedButNotInteractive() {
        var card = ChatLoomDrawnCard(kind: .channels, families: .serviceCards)
        card.open("row", frame: CGRect(x: 0, y: 0, width: 400, height: 200))
        let name = text("Channel")
        card.add(.strip(CGRect(x: 0, y: 40, width: 300, height: 100), contentWidth: 420, items: [.text(name, CGPoint(x: 10, y: 64))]))
        XCTAssertEqual(card.texts.count, 1)
        XCTAssertTrue(card.interactiveTexts.isEmpty)
    }

    func testFamiliesAreDistinctAndListedByName() {
        let bits: [ChatLoomBubbleFamilies] = [.serviceCards, .callRows, .activityRows, .emptyPeer]
        XCTAssertEqual(Set(bits.map(\.rawValue)).count, 4)
        XCTAssertTrue(ChatLoomBubbleFamilies.all.isSuperset(of: .cards))
        XCTAssertEqual(ChatLoomBubbleFamilies(list: "serviceCards,emptyPeer"), [.serviceCards, .emptyPeer])
    }
}
