import ClientSecurity
import ClientSession
import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore

setvbuf(stdout, nil, _IONBF, 0)

let arguments = CommandLine.arguments
func option(_ name: String) -> String? {
    return arguments.firstIndex(of: name).flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
}

let started = Date()
func report(_ text: String) {
    print(String(format: "%7.2f ", Date().timeIntervalSince(started)) + text)
}

guard let root = option("--root") else {
    print("usage: ClientProbe --root folder [--phone number] [--code digits] [--send text] [--timeout seconds]")
    exit(2)
}

try FileManager.default.createDirectory(atPath: root + "/logs", withIntermediateDirectories: true)
Logger.setSharedLogger(Logger(rootPath: root, basePath: root + "/logs"))
Logger.shared.logToConsole = false
Logger.shared.logToFile = true

let session = try ClientSession(vault: ClientVault(root: root), testing: true, version: "12.0", device: "Portable client")
let phone = option("--phone")
let code = option("--code")
var requested = false
let disposables = DisposableSet()

func fail(_ text: String) -> Never {
    report("failed: " + text)
    exit(1)
}

func signIn(_ account: UnauthorizedAccount) {
    guard let phone else {
        report("waiting for a phone number")
        return
    }
    if requested {
        return
    }
    requested = true
    report("sending the code request")
    disposables.add((session.sendCode(account: account, phone: phone) |> deliverOnMainQueue).start(next: { account in
        guard let account else {
            report("signed in by a stored token")
            return
        }
        disposables.add((session.sentCode(account: account) |> deliverOnMainQueue).start(next: { sent in
            report("code requested: \(sent.type), \(sent.length) digits, DC \(sent.datacenter)")
            DispatchQueue.main.asyncAfter(deadline: .now() + (option("--pause").flatMap(Double.init) ?? 0)) {
                enter(code ?? String(repeating: String(sent.datacenter), count: sent.length), account)
            }
        }))
    }, error: { fail("phone \($0)") }))
}

func enter(_ code: String, _ account: UnauthorizedAccount) {
    disposables.add((session.signIn(account: account, code: code) |> deliverOnMainQueue).start(next: { result in
        switch result {
        case .loggedIn:
            report("code accepted")
        case .signUp:
            report("new number, signing up")
            disposables.add((session.signUp(account: account, first: "Portable", last: "Client") |> deliverOnMainQueue).start(error: { fail("sign up \($0)") }, completed: { report("signed up") }))
        }
    }, error: { fail("code \($0)") }))
}

func show(_ account: Account) {
    report("account \(account.peerId.id._internalGetInt64Value()) is open")
    disposables.add((account.network.connectionStatus |> deliverOnMainQueue).start(next: { report("connection \($0)") }))
    disposables.add((account.viewTracker.tailChatListView(groupId: .root, count: 20) |> deliverOnMainQueue).start(next: { view, _ in
        report("chat list has \(view.entries.count) entries")
        for entry in view.entries.reversed() {
            if case let .MessageEntry(entry) = entry {
                report("  \(entry.renderedPeer.chatMainPeer?.debugDisplayTitle ?? "?"): \(entry.messages.first?.text.prefix(60) ?? "")")
            }
        }
    }))
    if let text = option("--send") {
        let message = EnqueueMessage.message(text: text, attributes: [], inlineStickers: [:], mediaReference: nil, threadId: nil, replyToMessageId: nil, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])
        disposables.add((enqueueMessages(account: account, peerId: account.peerId, messages: [message]) |> deliverOnMainQueue).start(next: { ids in
            guard let id = ids.first.flatMap({ $0 }) else {
                fail("the message was not queued")
            }
            report("queued \(id)")
            disposables.add((account.pendingMessageManager.pendingMessageStatus(id) |> deliverOnMainQueue).start(next: { status, error in
                report("message status \(status.map { "\($0)" } ?? "sent") \(error.map { "\($0)" } ?? "")")
            }))
        }))
    }
}

disposables.add((session.state.get() |> deliverOnMainQueue).start(next: { state in
    switch state {
    case .loading:
        report("loading")
    case let .signIn(account):
        report("sign in needed")
        signIn(account)
    case let .ready(account):
        show(account)
    }
}))
session.start()
DispatchQueue.main.asyncAfter(deadline: .now() + (option("--timeout").flatMap(Double.init) ?? 30)) {
    report("done")
    exit(0)
}
dispatchMain()
