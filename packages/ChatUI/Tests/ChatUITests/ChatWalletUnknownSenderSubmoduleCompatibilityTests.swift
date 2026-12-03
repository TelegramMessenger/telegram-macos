import XCTest
import Foundation
import Postbox
import TelegramCore
import TelegramUtils
@testable import ChatUI

final class ChatWalletUnknownSenderSubmoduleCompatibilityTests: XCTestCase {
    private func repositoryRoot() -> URL {
        return URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    private func source(_ path: String) throws -> String {
        return try String(contentsOf: repositoryRoot().appendingPathComponent(path), encoding: .utf8)
    }

    private func collapsed(_ text: String) -> String {
        return text.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func block(_ text: String, from start: String, to end: String, file: StaticString = #filePath, line: UInt = #line) throws -> String {
        let lower = try XCTUnwrap(text.range(of: start), start, file: file, line: line)
        let upper = try XCTUnwrap(text.range(of: end, range: lower.upperBound ..< text.endIndex), end, file: file, line: line)
        return String(text[lower.lowerBound ..< upper.lowerBound])
    }

    private func captures(_ pattern: String, in text: String, file: StaticString = #filePath, line: UInt = #line) throws -> [String] {
        let regex = try NSRegularExpression(pattern: pattern)
        let matches = regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
        return try matches.map { match in
            try String(text[XCTUnwrap(Range(match.range(at: 1), in: text), pattern, file: file, line: line)])
        }
    }

    private func submoduleStrings() throws -> [String: String] {
        let data = try Data(contentsOf: repositoryRoot().appendingPathComponent("submodules/telegram-ios/Telegram/Telegram-iOS/en.lproj/Localizable.strings"))
        return try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String])
    }

    private func macStrings() throws -> [String: String] {
        return try XCTUnwrap(NSDictionary(contentsOf: repositoryRoot().appendingPathComponent("Telegram-Mac/en.lproj/Localizable.strings")) as? [String: String])
    }

    private var chatServiceItem: String {
        get throws { try ["ChatServicePayloads.swift", "ChatServiceContent.swift", "ChatServiceContent+Members.swift", "ChatServiceContent+Chat.swift", "ChatServiceContent+Bots.swift", "ChatServiceContent+Calls.swift", "ChatServiceContent+Topics.swift", "ChatServiceContent+Payments.swift", "ChatServiceContent+Gifts.swift", "ChatServiceContent+Wallet.swift", "ChatWalletTransferView.swift"].map { try source("packages/ChatUI/Sources/ChatUI/" + $0) }.joined(separator: "\n") }
    }

    func testUnknownSenderTextsMatchSubmoduleStrings() throws {
        let strings = try submoduleStrings()
        let mac = try macStrings()
        let item = try block(chatServiceItem, from: "case let .gramTransfer(amount, peerAddress, transactionId, comment, commentEncrypted, onrampProviderName):", to: "        default:")

        XCTAssertEqual(item.components(separatedBy: "text = L.chat.serviceItemGramTransferUnknown(amountText)").count - 1, 1)
        let chatText = try XCTUnwrap(mac["Chat.ServiceItem.GramTransferUnknown"])
        XCTAssertEqual(chatText.replacingOccurrences(of: "%1$@", with: "%@"), strings["Notification.GramTransferUnknown"])

        XCTAssertEqual(item.components(separatedBy: "attributedString.append(string: L.chat.serviceItemGramTransferFiat(fiatText)").count - 1, 1)
        let fiatSuffix = try XCTUnwrap(mac["Chat.ServiceItem.GramTransferFiat"])
        let withFiat = chatText + fiatSuffix.replacingOccurrences(of: "%1$@", with: "%2$@")
        XCTAssertEqual(withFiat, strings["Notification.GramTransferUnknown.WithFiat"])

        XCTAssertEqual(item.components(separatedBy: "name: isUnknownSender ? L.chat.serviceItemUnknownUser : peerName,").count - 1, 1)
        XCTAssertEqual(mac["Chat.ServiceItem.UnknownUser"]?.uppercased(), strings["Notification.GramTransfer.UnknownUser"])

        let textUtils = try source("packages/MessageTextUtils/Sources/MessageTextUtils/ServiceText/PaymentServiceText.swift")
        let listItem = try block(textUtils, from: "case let .gramTransfer(amount, _, _, _, _, _):", to: "case let .walletTonConnectRequest(")
        XCTAssertEqual(listItem.components(separatedBy: "text = L.chat.serviceGramTransferUnknown(amountText)").count - 1, 1)
        XCTAssertEqual(mac["Chat.Service.GramTransferUnknown"]?.replacingOccurrences(of: "%1$@", with: "%@"), strings["Notification.GramTransferUnknown"])
    }

    func testSubmoduleStillTreatsTheServiceChatAsUnknownSender() throws {
        let serviceStrings = collapsed(try source("submodules/telegram-ios/submodules/TelegramStringFormatting/Sources/ServiceMessageStrings.swift"))
        XCTAssertTrue(serviceStrings.contains(collapsed("""
            if message.effectivelyIncoming(accountPeerId) {
                if message.id.peerId.isTelegramNotifications {
                    if let onrampProviderName, !onrampProviderName.isEmpty {
                        text = strings.Notification_GramTransferReceived(amountText).string
                    } else {
                        text = strings.Notification_GramTransferUnknown(amountText).string
                    }
                } else {
                    text = strings.Notification_GramTransfer(compactAuthorName, amountText).string
                }
            } else {
            """)))

        let bubble = collapsed(try source("submodules/telegram-ios/submodules/TelegramUI/Components/Chat/ChatMessageTransferBubbleContentNode/Sources/ChatMessageTransferBubbleContentNode.swift"))
        for line in [
            "let peerName = item.message.id.peerId.isTelegramNotifications ? (topUpProviderName?.uppercased() ?? item.presentationData.strings.Notification_GramTransfer_UnknownUser) :",
            "? (message.id.peerId.isTelegramNotifications ? (topUpProviderName != nil ? strings.Notification_GramTransferReceived_WithFiat(amountText, fiatValue) : strings.Notification_GramTransferUnknown_WithFiat(amountText, fiatValue)) : strings.Notification_GramTransfer_WithFiat(peerName, amountText, fiatValue))",
            ": strings.Notification_GramTransfer_WithFiatYou(peerName, amountText, fiatValue)",
            "? (message.id.peerId.isTelegramNotifications ? (topUpProviderName != nil ? strings.Notification_GramTransferReceived(amountText) : strings.Notification_GramTransferUnknown(amountText)) : strings.Notification_GramTransfer(peerName, amountText))",
            ": strings.Notification_GramTransferYou(peerName, amountText)"
        ] {
            XCTAssertTrue(bubble.contains(collapsed(line)), line)
        }

        let controller = collapsed(try source("submodules/telegram-ios/submodules/TelegramUI/Sources/ChatController.swift"))
        XCTAssertTrue(controller.contains(collapsed("""
            enginePeer.id.namespace == Namespaces.Peer.CloudUser,
               !enginePeer.id.isTelegramNotifications {
                peer = .user(enginePeer, address: peerAddress, domain: nil)
            } else if !peerAddress.isEmpty {
                peer = .address(peerAddress, domain: nil)
            } else {
                peer = .unsupported
            }
            """)))

        let peerUtils = collapsed(try source("submodules/telegram-ios/submodules/TelegramCore/Sources/Utils/PeerUtils.swift"))
        XCTAssertTrue(peerUtils.contains(collapsed("""
            var isTelegramNotifications: Bool {
                if self.namespace == Namespaces.Peer.CloudUser {
                    if self.id._internalGetInt64Value() == 777000 {
                        return true
                    }
                }
                return false
            }
            """)))
    }

    func testServiceChatChecksMatchSubmodule() throws {
        let wellKnown = try source("packages/TelegramUtils/Sources/TelegramUtils/WellKnownPeerIds.swift")
        XCTAssertTrue(wellKnown.contains("public let servicePeerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(777000))"))

        let item = collapsed(try block(chatServiceItem, from: "case let .gramTransfer(amount, peerAddress, transactionId, comment, commentEncrypted, onrampProviderName):", to: "        default:"))
        for line in [
            "let isUnknownSender = message.id.peerId == servicePeerId",
            "if isIncoming, let provider { text = L.chat.serviceItemBoughtViaProvider(amountText, provider) } else if isIncoming && isUnknownSender { text = L.chat.serviceItemGramTransferUnknown(amountText) } else if isIncoming { text = L.chat.serviceItemGramTransfer(peerName, amountText) } else { text = L.chat.serviceItemGramTransferYou(peerName, amountText) }"
        ] {
            XCTAssertTrue(item.contains(collapsed(line)), line)
        }

        let textUtils = collapsed(try source("packages/MessageTextUtils/Sources/MessageTextUtils/ServiceText/PaymentServiceText.swift"))
        XCTAssertTrue(textUtils.contains(collapsed("""
            if authorId == accountPeerId {
                text = L.chat.serviceGramTransferYou(peer.compactDisplayTitle, amountText)
            } else if message.id.peerId == servicePeerId {
                text = L.chat.serviceGramTransferUnknown(amountText)
            } else {
                text = L.chat.serviceGramTransfer(authorName, amountText)
            }
            """)))

        func user(_ id: Int64) -> TelegramUser {
            TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id)), accessHash: nil, firstName: "User", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        }
        func recipient(_ chatPeer: TelegramUser, address: String) -> ChatWalletSendRecipient? {
            chatWalletTransferRecipient(chatPeer: chatPeer, accountPeerId: user(1).id, peerAddress: address, normalizeAddress: { $0.isEmpty ? nil : $0 })
        }
        let address = "UQBvW8Z5huBkMJYdnfAEM5JqTNkuWX3diqYENkWsIL0XggGG"
        XCTAssertEqual(user(777000).id, servicePeerId)
        if case let .address(sent)? = recipient(user(777000), address: address) {
            XCTAssertEqual(sent, address)
        } else {
            XCTFail("the service chat is an address-only sender, as .address in the submodule's ChatController")
        }
        XCTAssertNil(recipient(user(777000), address: ""), "the service chat without an address has no recipient, as .unsupported in the submodule")
        if case let .peer(peer)? = recipient(user(2), address: address) {
            XCTAssertEqual(peer.id, user(2).id)
        } else {
            XCTFail("another user is sent to as the user, as .user in the submodule's ChatController")
        }
    }

    func testCardAddressColorMatchesSubmodule() throws {
        let bubble = try source("submodules/telegram-ios/submodules/TelegramUI/Components/Chat/ChatMessageTransferBubbleContentNode/Sources/ChatMessageTransferBubbleContentNode.swift")
        let addressArguments = try block(bubble, from: "let addressLayoutArguments = TextNodeLayoutArguments(", to: "let (addressLayout, addressApply)")
        let submoduleColor = try captures("textColor: UIColor\\(rgb: 0x([0-9a-fA-F]+)\\)", in: addressArguments)

        let card = try source("packages/WalletUI/Sources/WalletUI/WalletCardView.swift")
        let actualColor = try captures("let addressLayout = TextViewLayout\\(\\.initialize\\(string: addressText, color: NSColor\\(rgb: 0x([0-9a-fA-F]+)\\)", in: card)

        XCTAssertEqual(submoduleColor.count, 1)
        XCTAssertEqual(actualColor.count, 1)
        XCTAssertEqual(actualColor.first?.lowercased(), submoduleColor.first?.lowercased())
    }
}
