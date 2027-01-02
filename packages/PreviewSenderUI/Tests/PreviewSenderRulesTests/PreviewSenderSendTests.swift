import Foundation
import LoomApp
import XCTest
@testable import PreviewSenderRules

final class PreviewSenderSendTests: PreviewSenderDocumentTests {
    private func check(_ count: Int, caption: Bool = false, grouped: Bool = false, slow: PreviewSenderDelivery.SlowMode? = nil, typed: Int = 0, text: Bool = false, price: Int64? = nil, balance: Int64? = nil, parts: Int = 1) -> PreviewSenderDelivery {
        policy.delivery(.init(mode: .media, isCollage: grouped), count: count, firstTakesCaption: caption, slowMode: slow, typedLength: typed, hasText: text, price: price, balance: balance, commentParts: parts)!
    }

    private func refusal(_ check: PreviewSenderDelivery, ready: Bool = true, boosts: Int32? = nil, waiting: Set<Int> = [], bans: [Int?: String] = [:], lifted: Set<Int?> = []) -> PreviewSenderDelivery.Refusal? {
        check.refusal(isReady: ready, boosts: boosts, archive: { waiting.contains($0) ? .waiting : .ready }) { item, boosts in
            boosts != nil && lifted.contains(item) ? nil : bans[item]
        }
    }

    func testTheFirstReasonWinsInEveryCombination() {
        var seen = 0
        for count in [0, 1, 2, 10, 11] {
            for slow in [nil, .active, .locked] as [PreviewSenderDelivery.SlowMode?] {
                for waiting in Set([nil, 0, count - 1]) where waiting.map({ (0 ..< count).contains($0) }) ?? true {
                    for bits in 0 ..< 64 {
                        let flags = (0 ..< 6).map { bits >> $0 & 1 == 1 }, last = count - 1
                        let (ready, grouped, caption, typed, textBan, fileBan) = (flags[0], flags[1], flags[2], flags[3], flags[4], flags[5] && count > 0)
                        let hasCaption = count == 1 ? caption : count > 1 && grouped, apart = count > 0 && !grouped && !hasCaption && typed
                        var bans: [Int?: String] = [:], banned: [Int?] = []
                        if textBan { bans[nil] = "text" }
                        if textBan, apart { banned.append(nil) }
                        if fileBan {
                            bans[last] = "file"
                            banned.append(last)
                        }
                        let reasons: [(Bool, PreviewSenderDelivery.Refusal)] = [
                            (!ready, .preparing), (slow == .locked, .slowMode), (slow == .active && typed && (!hasCaption || count == 11), .captionInSlowMode),
                            (waiting != nil, .archive(waiting ?? 0, .waiting)), (!banned.isEmpty, .banned(textBan && apart ? "text" : "file", items: banned, boosts: nil))
                        ]
                        let result = refusal(check(count, caption: caption, grouped: grouped, slow: slow, typed: typed ? 3 : 0, text: typed), ready: ready, waiting: waiting.map { [$0] } ?? [], bans: bans)
                        XCTAssertEqual(result, reasons.first { $0.0 }?.1, "\(count) \(flags) \(String(describing: slow)) \(String(describing: waiting))")
                        seen += 1
                    }
                }
            }
        }
        XCTAssertGreaterThan(seen, 2000)
    }

    func testSpacesCountForSlowModeButAreNotSentApart() {
        XCTAssertEqual(refusal(check(2, slow: .active, typed: 1)), .captionInSlowMode)
        XCTAssertFalse(check(2, typed: 2).sendsTextApart)
        XCTAssertNil(refusal(check(2, slow: .active)))
    }

    func testAnArchiveStopsBeforeTheFilesAreAskedAndAFailedOneComesFirst() {
        for state in [PreviewSenderArchiveState.waiting, .failed, .tooLarge] {
            var asked: [Int?] = []
            let result = check(4, text: true).refusal(isReady: true, boosts: 3, archive: { $0 == 2 ? state : .ready }) { item, _ in
                asked.append(item)
                return "no"
            }
            XCTAssertEqual(result, .archive(2, state))
            let mixed = check(4, text: true).refusal(isReady: true, boosts: nil, archive: { $0 == 3 ? state : .waiting }) { _, _ in nil }
            XCTAssertEqual(mixed, .archive(state == .waiting ? 0 : 3, state))
            XCTAssertEqual(asked, [])
            XCTAssertNil(check(4).refusal(isReady: true, boosts: nil, archive: { $0 == 2 ? .packing : .ready }) { _, _ in nil })
        }
    }

    func testBoostsHelpOnlyWhenTheyLiftEveryBan() {
        let files = check(3, typed: 1, text: true), bans: [Int?: String] = [nil: "text", 0: "photo", 2: "video"], items: [Int?] = [nil, 0, 2]
        XCTAssertEqual(refusal(files, boosts: 4, bans: bans, lifted: [nil, 0, 2]), .banned("text", items: items, boosts: 4))
        for missing in items { XCTAssertEqual(refusal(files, boosts: 4, bans: bans, lifted: Set(items).subtracting([missing])), .banned("text", items: items, boosts: nil)) }
        for boosts in [nil, 0, -1] as [Int32?] { XCTAssertEqual(refusal(files, boosts: boosts, bans: bans, lifted: [nil, 0, 2]), .banned("text", items: items, boosts: nil)) }
        XCTAssertEqual(refusal(files, boosts: 1, bans: [2: "video", 1: "photo"], lifted: [1, 2]), .banned("photo", items: [1, 2], boosts: 1))
    }

    func testTheAnswersAreTheOnesOfTheDocument() throws {
        let text = try Self.source("media.preview_sender.loom")
        let answers: [(PreviewSenderDelivery.Refusal, [Value])] = [
            (.preparing, ["sourceInvalid", ""]), (.archive(0, .failed), ["archiveFailed", ""]), (.archive(0, .tooLarge), ["archiveTooLarge", ""]), (.captionInSlowMode, ["slowModeMultiple", ""]), (.banned("no", items: [1], boosts: nil), ["permissionError", "no"]), (.banned("no", items: [1], boosts: 7), ["boostNeeded", "7"])
        ]
        for (refusal, answer) in answers {
            XCTAssertEqual(refusal.answer, answer)
            XCTAssertTrue(text.contains("status == \"\(answer[0].asString ?? "")\""), "\(answer)")
        }
        XCTAssertEqual([PreviewSenderDelivery.Refusal.slowMode, .archive(3, .waiting)].map(\.answer), [["blocked", ""], ["blocked", ""]])
    }

    func testTextApartIsPaidAsAMessage() {
        func price(_ check: PreviewSenderDelivery) -> [Value]? { check.payment.map { [$0["messages"]!, $0["stars"]!] } }
        XCTAssertEqual(price(check(3, price: 5, balance: 1000)), [3, 15])
        XCTAssertEqual(price(check(3, text: true, price: 5, balance: 1000)), [4, 20])
        XCTAssertEqual(price(check(3, grouped: true, text: true, price: 5, balance: 1000)), [3, 15])
        XCTAssertEqual(price(check(1, caption: true, text: true, price: 5, balance: 1000)), [1, 5])
        XCTAssertEqual(price(check(1, text: true, price: 5, balance: 1000)), [2, 10])
        XCTAssertEqual(price(check(3, price: 2_000_000_000, balance: 1000)), [3, 6_000_000_000])
        XCTAssertNil(price(check(0, text: true, price: 5, balance: 1000)))
        XCTAssertNil(price(check(3, balance: 1000)))
        XCTAssertEqual(price(check(3, price: 5)), [3, 15])
    }

    func testTheBalanceMayBeSpentToTheLastStar() {
        for (balance, isCovered) in [(-1, false), (0, false), (19, false), (20, true), (21, true), (nil, true)] as [(Int64?, Bool)] {
            XCTAssertEqual(check(3, text: true, price: 5, balance: balance).payment?["covered"], .bool(isCovered), "\(balance as Any)")
        }
        XCTAssertEqual(check(3, text: true, price: 5, parts: 2).payment?["stars"], 25)
        XCTAssertEqual(check(2, price: 0, balance: 0).payment?["covered"], true)
    }

    func testADeliveryRefusesAPlanThatDoesNotFit() {
        func plan(_ size: Int, album: Bool = true, count: Int = 23, isPaid: Bool = true) -> [Range<Int>]? {
            PreviewSenderDelivery(["album": .bool(album), "leading": false, "stride": .int(size), "separate": false, "blocked": ""], count: count, isPaid: isPaid)?.parts.map(\.items)
        }
        XCTAssertEqual(plan(10), [0 ..< 10, 10 ..< 20, 20 ..< 23])
        XCTAssertEqual(plan(7)?.map(\.count), [7, 7, 7, 2])
        XCTAssertEqual([plan(23, isPaid: false), plan(23, album: false)], [[0 ..< 23], [0 ..< 23]])
        XCTAssertEqual([plan(0), plan(-1), plan(11), plan(10, isPaid: false), plan(22, album: false), plan(10, count: -1)], [nil, nil, nil, nil, nil, nil])
        XCTAssertNil(PreviewSenderDelivery(["album": true, "stride": 10, "separate": false, "blocked": ""], count: 3, isPaid: true))
        XCTAssertNil(PreviewSenderDelivery(.null, count: 3, isPaid: false))
    }

    func testTheMenuOverridesSpoilersOnlyWhereTheyFit() {
        let files = ["a", "b", "c"].map { URL(fileURLWithPath: "/tmp/\($0).jpg") }
        var state = PreviewSenderSendingState(mode: .media)
        state.setSpoiler(true, for: files[1])
        func hidden(_ hide: Bool?, count: Int = 3) -> [Bool] { state.spoilers(files, count: count, hide: hide) { $0 != 2 } }
        XCTAssertEqual(hidden(nil), [false, true, false])
        XCTAssertEqual(hidden(true), [true, true, false])
        XCTAssertEqual(hidden(false), [false, false, false])
        XCTAssertEqual(hidden(true, count: 2), [])
        state.setPrice(10)
        XCTAssertEqual(hidden(true), [])
        state.setPrice(nil)
        state.mode = .file
        XCTAssertEqual(hidden(true), [])
    }

    func testASendWaitsForTheRenderAndRunsOnce() {
        var wait = PreviewSenderRenderWait(), sent = 0, asked = 0
        XCTAssertNil(wait.takeSend { asked += 1; return true })
        wait.start()
        wait.hold { sent += 1 }
        XCTAssertTrue(wait.isRendering && wait.holdsSend)
        XCTAssertNil(wait.takeSend { asked += 1; return true })
        XCTAssertEqual(asked, 0)
        XCTAssertTrue(wait.finish())
        XCTAssertFalse(wait.finish() || wait.isRendering)
        XCTAssertNil(wait.takeSend { false })
        XCTAssertTrue(wait.holdsSend)
        wait.takeSend { true }?()
        XCTAssertNil(wait.takeSend { true })
        XCTAssertEqual(sent, 1)
        XCTAssertFalse(wait.holdsSend)
    }

    func testCancelIsOfferedOnlyWhileRendering() {
        var wait = PreviewSenderRenderWait(), cancelled = 0
        XCTAssertFalse(wait.offerCancel { cancelled += 1 })
        XCTAssertNil(wait.cancel)
        wait.start()
        XCTAssertTrue(wait.offerCancel { cancelled += 1 })
        wait.cancel?()
        XCTAssertEqual(cancelled, 1)
        wait.start()
        XCTAssertNil(wait.cancel)
        XCTAssertTrue(wait.offerCancel {} && wait.finish())
        XCTAssertNil(wait.cancel)
    }

    func testARenderThatFailsDropsTheSend() {
        var wait = PreviewSenderRenderWait(), sent: [Int] = []
        XCTAssertFalse(wait.dropSend())
        wait.hold { sent.append(1) }
        wait.hold { sent.append(2) }
        wait.takeSend { true }?()
        XCTAssertEqual(sent, [2])
        wait.hold { sent.append(3) }
        XCTAssertTrue(wait.dropSend())
        XCTAssertFalse(wait.dropSend())
        XCTAssertNil(wait.takeSend { true })
    }
}
