import XCTest
@testable import HTMLBubblePolicy

final class HTMLMultiplayerConnectionTests: XCTestCase {
    private let host = "game.example"
    private let key = String(repeating: "k", count: 24)

    private func link(_ text: String, forceWatch: Bool = false) -> HTMLMultiplayerLink? {
        HTMLMultiplayerLink(text, host: host, forceWatch: forceWatch)
    }

    private func connected() -> HTMLMultiplayerConnection {
        var connection = HTMLMultiplayerConnection()
        XCTAssertTrue(connection.receive(["type": "state"]).isEmpty)
        return connection
    }

    func testPlayerNamesAreTrimmedAndCutAtACharacter() {
        XCTAssertEqual(HTMLMultiplayerConnection.playerName("  Ada \n"), "Ada")
        XCTAssertEqual(HTMLMultiplayerConnection.playerName(String(repeating: " ", count: 25) + "Ada"), "Ada")
        XCTAssertEqual(HTMLMultiplayerConnection.playerName(" \n "), "Player")
        XCTAssertEqual(HTMLMultiplayerConnection.playerName(String(repeating: "a", count: 24)), String(repeating: "a", count: 24))
        XCTAssertEqual(HTMLMultiplayerConnection.playerName(String(repeating: "a", count: 30)), String(repeating: "a", count: 24))
        XCTAssertEqual(HTMLMultiplayerConnection.playerName(String(repeating: "a", count: 23) + "\u{1F3F0}"), String(repeating: "a", count: 23))
    }

    func testInviteLinks() throws {
        let play = try XCTUnwrap(link(" https://game.example/play/abc-1?key=\(key)\n"))
        XCTAssertEqual(play.game, "abc-1")
        XCTAssertEqual(play.key, key)
        XCTAssertFalse(play.watching)
        XCTAssertEqual(play.path, "api/games/abc-1/join")
        XCTAssertEqual(link("HTTPS://game.example/play/abc-1?key=\(key)"), play)
        XCTAssertEqual(link("https://GAME.EXAMPLE/play/abc-1?key=\(key)"), play)
        XCTAssertEqual(HTMLMultiplayerLink("https://game.example/play/abc-1?key=\(key)", host: "GAME.EXAMPLE", forceWatch: false), play)
        let watch = try XCTUnwrap(link("https://game.example/watch/abc-1?from=chat&key=\(key)"))
        XCTAssertTrue(watch.watching)
        XCTAssertEqual(watch.path, "api/games/abc-1/view?key=\(key)")
        XCTAssertEqual(link("https://game.example/play/abc-1?key=\(key)", forceWatch: true), watch)
        XCTAssertNotNil(link("https://game.example/play/abc?key=" + String(repeating: "k", count: 100)))
        XCTAssertEqual(link("https://game.example/play/abc?key=\(key)&key=" + String(repeating: "z", count: 24))?.key, key)
    }

    func testAKeyIsEscapedInTheWatchRequest() {
        let watch = link("https://game.example/watch/abc?key=\(key)%26x%3D1%20y")
        XCTAssertEqual(watch?.key, key + "&x=1 y")
        XCTAssertEqual(watch?.path, "api/games/abc/view?key=\(key)%26x%3D1%20y")
    }

    func testOtherLinksAreRefused() {
        for text in [
            "",
            "http://game.example/play/abc?key=\(key)",
            "https://other.example/play/abc?key=\(key)",
            "https://game.example/play/abc",
            "https://game.example/play/abc?token=\(key)",
            "https://game.example/play/abc?key=" + String(repeating: "k", count: 23),
            "https://game.example/play/abc?key=" + String(repeating: "k", count: 101),
            "https://game.example/edit/abc?key=\(key)",
            "https://game.example/play?key=\(key)",
            "https://game.example/play/abc/more?key=\(key)",
            "https://game.example/play/a_b?key=\(key)",
            "https://game.example/play/a%2Eb?key=\(key)",
        ] {
            XCTAssertNil(link(text), text)
        }
    }

    func testRetriesWaitLongerAfterEachLostConnection() {
        var connection = HTMLMultiplayerConnection()
        XCTAssertTrue(connection.canRetry(at: 0))
        for (index, wait) in [1.6, 2.56, 4.096, 6.5536, 10.48576, 12, 12].enumerated() {
            let now = Double(index) * 1000
            connection.readFailed(at: now)
            XCTAssertFalse(connection.canRetry(at: now + wait - 0.001), "\(index)")
            XCTAssertTrue(connection.canRetry(at: now + wait + 0.001), "\(index)")
        }
        XCTAssertTrue(connection.receive(["type": "state"]).isEmpty)
        connection.readFailed(at: 9000)
        XCTAssertFalse(connection.canRetry(at: 9001.5))
        XCTAssertTrue(connection.canRetry(at: 9001.7))
    }

    func testAFailedLoadOrWriteWaitsAFixedTime() {
        var connection = connected()
        connection.loadFailed(at: 100)
        XCTAssertTrue(connection.isConnected)
        XCTAssertFalse(connection.canRetry(at: 103.9))
        XCTAssertTrue(connection.canRetry(at: 104))
        connection.writeFailed(at: 200)
        XCTAssertFalse(connection.isConnected)
        XCTAssertFalse(connection.canRetry(at: 201.9))
        XCTAssertTrue(connection.canRetry(at: 202))
        connection.readFailed(at: 300)
        XCTAssertTrue(connection.canRetry(at: 301.7), "a failed write is not a lost connection")
    }

    func testPingsGoOutEveryFiveSecondsWhileConnected() {
        var connection = HTMLMultiplayerConnection()
        XCTAssertFalse(connection.takePing(at: 99))
        XCTAssertTrue(connection.receive(["type": "state"]).isEmpty)
        XCTAssertTrue(connection.takePing(at: 100), "a ping that was not sent does not delay the next one")
        XCTAssertFalse(connection.takePing(at: 104.9))
        XCTAssertTrue(connection.takePing(at: 105))
        XCTAssertFalse(connection.takePing(at: 106))
        connection.readFailed(at: 107)
        XCTAssertFalse(connection.takePing(at: 120))
    }

    func testActionsGetTheServersNamesAndAnIdentifier() throws {
        var connection = HTMLMultiplayerConnection()
        XCTAssertNil(connection.send(["type": "build"], id: "0"))
        connection = connected()
        let build = try XCTUnwrap(connection.send(["type": "build", "x": 3], id: "1"))
        XCTAssertEqual(build["type"] as? String, "build")
        XCTAssertEqual(build["x"] as? Int, 3)
        XCTAssertEqual(build["requestId"] as? String, "1")
        XCTAssertEqual(connection.send(["type": "raid"], id: "2")?["type"] as? String, "attack")
        XCTAssertEqual(connection.send(["type": "reset"], id: "3")?["type"] as? String, "rematch")
    }

    func testUnansweredActionsAreSentAgainAfterAReconnect() {
        var connection = connected()
        for id in ["1", "2", "3"] {
            XCTAssertNotNil(connection.send(["type": "raid"], id: id))
        }
        XCTAssertTrue(connection.receive(["type": "state"]).isEmpty, "a state on a live connection sends nothing again")
        XCTAssertTrue(connection.receive(["type": "ack", "requestId": "1"]).isEmpty)
        XCTAssertTrue(connection.receive(["type": "ack"]).isEmpty)
        XCTAssertTrue(connection.receive(["type": "error", "requestId": "2"]).isEmpty)
        XCTAssertTrue(connection.receive(["type": "news"]).isEmpty)
        connection.readFailed(at: 10)
        let again = connection.receive(["type": "state"])
        XCTAssertEqual(again.map { $0["requestId"] as? String }, ["3"])
        XCTAssertEqual(again.map { $0["type"] as? String }, ["attack"])
        connection.writeFailed(at: 20)
        XCTAssertEqual(connection.receive(["type": "state"]).count, 1)
        XCTAssertTrue(connection.receive(["type": "error"]).isEmpty)
        connection.writeFailed(at: 30)
        XCTAssertTrue(connection.receive(["type": "state"]).isEmpty, "an error without an identifier drops every action")
    }

    func testEightActionsCanWaitForAnAnswer() {
        var connection = connected()
        for index in 0..<8 {
            XCTAssertNotNil(connection.send(["type": "build"], id: "\(index)"))
        }
        XCTAssertNil(connection.send(["type": "build"], id: "8"))
        XCTAssertTrue(connection.receive(["type": "ack", "requestId": "3"]).isEmpty)
        XCTAssertNotNil(connection.send(["type": "build"], id: "8"))
        connection.readFailed(at: 10)
        XCTAssertEqual(connection.receive(["type": "state"]).count, 8)
    }

    func testANewGameStartsWithACleanConnection() {
        var connection = connected()
        XCTAssertNotNil(connection.send(["type": "build"], id: "1"))
        connection.readFailed(at: 100)
        connection.readFailed(at: 100)
        connection.reset()
        XCTAssertTrue(connection.canRetry(at: 0))
        connection.readFailed(at: 100)
        XCTAssertTrue(connection.canRetry(at: 101.7))
        XCTAssertTrue(connection.receive(["type": "state"]).isEmpty)
        connection.reset()
        XCTAssertFalse(connection.isConnected)
    }
}
