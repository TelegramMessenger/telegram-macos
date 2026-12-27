#!/usr/bin/env python3
"""Runs BubbleMerge.swift of the app, with stand-in types for the engine, beside this crate on the same random inputs.

    python3 compare.py [out] --count 100000
"""
import argparse
import random
import re
import subprocess
import tempfile
from pathlib import Path

CRATE = Path(__file__).resolve().parent
PACKAGES = CRATE.parent.parent / "packages"
SOURCES = [PACKAGES / "ChatHistoryModel" / "Sources" / "ChatHistoryRules" / "BubbleMerge.swift"]

# Stand-ins for the types of the engine: only what the rules read. `effectivelyIncoming`, `sourceAuthorInfo` and
# `authorSignatureAttribute` are the engine's own code.
STAND_INS = r'''
public struct PeerId: Hashable {
    public struct Namespace: Hashable { let value: Int }
    public let namespace: Namespace
    public let id: Int
}
public enum Namespaces {
    public enum Peer { public static let CloudChannel = PeerId.Namespace(value: 2) }
    public enum Message {
        public static let allEphemeral: Set<Int32> = [7, 8]
        public static let allWelcomeMessages: Set<Int32> = [9, 10]
    }
}
public enum RepliesPeerIds { public static var current = PeerId(namespace: .init(value: 0), id: 0) }
public let simpleDif: Int32 = 10 * 60
public class Peer { let id: PeerId; init(_ id: PeerId) { self.id = id } }
public final class TelegramChannel: Peer {
    public enum Info {
        public struct Broadcast { public struct Flags: OptionSet { public let rawValue: Int; public init(rawValue: Int) { self.rawValue = rawValue }
            public static let messagesShouldHaveProfiles = Flags(rawValue: 1) }
            let flags: Flags }
        case broadcast(Broadcast), group(Int)
    }
    public struct Flags: OptionSet { public let rawValue: Int; public init(rawValue: Int) { self.rawValue = rawValue }
        public static let isMonoforum = Flags(rawValue: 1) }
    let info: Info
    let flags: Flags
    init(_ id: PeerId, _ info: Info, _ flags: Flags) { self.info = info; self.flags = flags; super.init(id) }
}
public protocol MessageAttribute: AnyObject {}
public final class SourceReferenceMessageAttribute: MessageAttribute { let messageId: MessageId; init(_ p: PeerId) { messageId = MessageId(peerId: p, namespace: 0) } }
public final class SourceAuthorInfoMessageAttribute: MessageAttribute {
    let originalAuthor: PeerId?, originalAuthorName: String?, originalOutgoing: Bool
    init(_ a: PeerId?, _ n: String?, _ o: Bool) { originalAuthor = a; originalAuthorName = n; originalOutgoing = o }
}
public final class AuthorSignatureMessageAttribute: MessageAttribute { let signature: String; init(_ s: String) { signature = s } }
public final class PaidStarsMessageAttribute: MessageAttribute {}
public final class ReplyMarkupMessageAttribute: MessageAttribute {
    public struct Flags: OptionSet { public let rawValue: Int; public init(rawValue: Int) { self.rawValue = rawValue }
        public static let inline = Flags(rawValue: 1) }
    let flags: Flags, rows: [Int]
    init(_ inline: Bool, _ hasRows: Bool) { flags = inline ? .inline : []; rows = hasRows ? [1] : [] }
}
public final class OtherAttribute: MessageAttribute {}
public protocol Media: AnyObject {}
public final class TelegramMediaStory: Media { let isMention: Bool; init(_ m: Bool) { isMention = m } }
public struct VideoFlags: OptionSet { public let rawValue: Int; public init(rawValue: Int) { self.rawValue = rawValue }
    public static let instantRoundVideo = VideoFlags(rawValue: 1) }
public enum TelegramMediaFileAttribute { case Sticker, Video(Int, Int, VideoFlags, Int, Int, Int, Int), Other }
public final class TelegramMediaFile: Media { let attributes: [TelegramMediaFileAttribute]; init(_ a: [TelegramMediaFileAttribute]) { attributes = a } }
public final class TelegramMediaAction: Media {}
public final class TelegramMediaExpiredContent: Media {}
public final class OtherMedia: Media {}
public struct MessageId { let peerId: PeerId; let namespace: Int32 }
public struct MessageFlags: OptionSet { public let rawValue: Int; public init(rawValue: Int) { self.rawValue = rawValue }
    public static let Incoming = MessageFlags(rawValue: 1) }
public struct ForwardFlags: OptionSet { public let rawValue: Int; public init(rawValue: Int) { self.rawValue = rawValue }
    public static let isImported = ForwardFlags(rawValue: 1) }
public struct MessageForwardInfo { let author: Peer?; let authorSignature: String?; let date: Int32; let flags: ForwardFlags }
public final class Message {
    let id: MessageId, timestamp: Int32, flags: MessageFlags, forwardInfo: MessageForwardInfo?, author: Peer?
    let attributes: [MessageAttribute], media: [Media], peers: [PeerId: Peer]
    init(id: MessageId, timestamp: Int32, flags: MessageFlags, forwardInfo: MessageForwardInfo?, author: Peer?,
         attributes: [MessageAttribute], media: [Media], peers: [PeerId: Peer]) {
        self.id = id; self.timestamp = timestamp; self.flags = flags; self.forwardInfo = forwardInfo; self.author = author
        self.attributes = attributes; self.media = media; self.peers = peers
    }
    var sourceAuthorInfo: SourceAuthorInfoMessageAttribute? {
        for attribute in self.attributes { if let attribute = attribute as? SourceAuthorInfoMessageAttribute { return attribute } }
        return nil
    }
    var authorSignatureAttribute: AuthorSignatureMessageAttribute? {
        for attribute in self.attributes { if let attribute = attribute as? AuthorSignatureMessageAttribute { return attribute } }
        return nil
    }
    func effectivelyIncoming(_ accountPeerId: PeerId) -> Bool {
        if self.id.peerId == accountPeerId {
            if let sourceAuthorInfo = self.sourceAuthorInfo {
                if sourceAuthorInfo.originalOutgoing {
                    return false
                } else if let originalAuthor = sourceAuthorInfo.originalAuthor, originalAuthor == accountPeerId {
                    return false
                }
            } else if let forwardInfo = self.forwardInfo {
                if let author = forwardInfo.author, author.id == accountPeerId {
                    return false
                }
            }
            if self.forwardInfo != nil {
                return true
            } else {
                return false
            }
        } else if self.author?.id == accountPeerId {
            if let channel = self.peers[self.id.peerId] as? TelegramChannel, case .broadcast = channel.info {
                return true
            }
            return false
        } else if self.flags.contains(.Incoming) {
            return true
        } else if let channel = self.peers[self.id.peerId] as? TelegramChannel, case .broadcast = channel.info {
            return true
        } else {
            return false
        }
    }
}
let texts = ["", "Anna", "\u{e9}", "e\u{301}", "\u{2126}", "\u{3a9}", "e"]
struct Numbers {
    var words: [Substring], index = 0
    mutating func next() -> Int { index += 1; return Int(words[index - 1])! }
    mutating func flag() -> Bool { next() != 0 }
    mutating func peer() -> PeerId? { let c = next(); return c < 0 ? nil : PeerId(namespace: .init(value: c / 100), id: c % 100) }
    mutating func text() -> String? { let i = next(); return i < 0 ? nil : texts[i] }
}
'''

DRIVER = r'''
func read(_ n: inout Numbers) -> Message {
    let peerId = n.peer()!, namespace = Int32(n.next()), timestamp = Int32(n.next()), incoming = n.flag()
    var forward: MessageForwardInfo?
    if n.flag() {
        let author = n.peer().map(Peer.init), signature = n.text(), date = Int32(n.next())
        forward = MessageForwardInfo(author: author, authorSignature: signature, date: date, flags: n.flag() ? .isImported : [])
    }
    let author = n.peer().map(Peer.init)
    var attributes: [MessageAttribute] = []
    for _ in 0 ..< n.next() {
        switch n.next() {
        case 0: attributes.append(SourceReferenceMessageAttribute(n.peer()!))
        case 1: let a = n.peer(), name = n.text(); attributes.append(SourceAuthorInfoMessageAttribute(a, name, n.flag()))
        case 2: attributes.append(AuthorSignatureMessageAttribute(n.text()!))
        case 3: attributes.append(PaidStarsMessageAttribute())
        case 4: let inline = n.flag(); attributes.append(ReplyMarkupMessageAttribute(inline, n.flag()))
        default: attributes.append(OtherAttribute())
        }
    }
    var media: [Media] = []
    for _ in 0 ..< n.next() {
        switch n.next() {
        case 0: media.append(TelegramMediaStory(n.flag()))
        case 1:
            var file: [TelegramMediaFileAttribute] = []
            for _ in 0 ..< n.next() {
                switch n.next() {
                case 0: file.append(.Sticker)
                case 1: file.append(.Video(0, 0, n.flag() ? .instantRoundVideo : [], 0, 0, 0, 0))
                default: file.append(.Other)
                }
            }
            media.append(TelegramMediaFile(file))
        case 2: media.append(TelegramMediaAction())
        case 3: media.append(TelegramMediaExpiredContent())
        default: media.append(OtherMedia())
        }
    }
    var peers: [PeerId: Peer] = [:]
    for _ in 0 ..< n.next() {
        let id = n.peer()!
        let peer: Peer
        switch n.next() {
        case 0: peer = Peer(id)
        case 1: peer = TelegramChannel(id, .group(0), n.flag() ? .isMonoforum : [])
        case 2: peer = TelegramChannel(id, .broadcast(.init(flags: [])), n.flag() ? .isMonoforum : [])
        default: peer = TelegramChannel(id, .broadcast(.init(flags: .messagesShouldHaveProfiles)), n.flag() ? .isMonoforum : [])
        }
        if peers[id] == nil { peers[id] = peer }
    }
    return Message(id: MessageId(peerId: peerId, namespace: namespace), timestamp: timestamp, flags: incoming ? .Incoming : [],
                   forwardInfo: forward, author: author, attributes: attributes, media: media, peers: peers)
}
while let line = readLine() {
    var n = Numbers(words: line.split(separator: " "))
    let account = n.peer()!
    RepliesPeerIds.current = n.peer()!
    let window = Int32(n.next())
    let rule = BubbleRunRule(window: window, joinsRoundVideos: n.flag())
    let upper = read(&n), lower = read(&n)
    let answers = [shouldMergeBubbles(upper: upper, lower: lower, accountPeerId: account, rule: rule),
                   isSameListAuthor(upper: upper, lower: lower, accountPeerId: account),
                   isSameListAuthor(upper: upper, lower: lower, accountPeerId: nil)]
    print(answers.map { $0 ? "1" : "0" }.joined())
}
'''

# Namespace * 100 + id: two users, two groups or channels.
PEERS = (1, 2, 205, 206)
TIMES = (0, 1, 599, 600, 601, -600, 2**31 - 1, -(2**31))


def one(rng, choices, often):
    """Mostly `often`, so that two messages are alike enough to reach the late rules."""
    return often if rng.random() < 0.85 else rng.choice(choices)


def message(rng, base):
    peer = one(rng, PEERS, base["peer"])
    words = [peer, one(rng, (0, 1, 7, 8, 9, 10), base["namespace"]), one(rng, TIMES, 0), one(rng, (0, 1), base["incoming"])]
    if one(rng, (0, 1), base["forward"]):
        words += [1, one(rng, (-1,) + PEERS, base["original"]), one(rng, range(-1, 7), -1), one(rng, TIMES, 0),
                  one(rng, (0, 1), base["imported"])]
    else:
        words.append(0)
    words.append(one(rng, (-1,) + PEERS, base["author"]))
    attributes = []
    for _ in range(rng.choice((0, 0, 1, 1, 2, 3))):
        kind = rng.randrange(6)
        attributes.append([kind] + {
            0: lambda: [rng.choice(PEERS)],
            1: lambda: [rng.choice((-1,) + PEERS), rng.randrange(-1, 7), one(rng, (1,), 0)],
            2: lambda: [rng.randrange(7)],
            4: lambda: [rng.randrange(2), rng.randrange(2)],
        }.get(kind, list)())
    words += [len(attributes)] + [word for attribute in attributes for word in attribute]
    media = []
    for _ in range(rng.choice((0, 0, 0, 1, 1, 2))):
        kind = rng.randrange(5)
        extra = []
        if kind == 0:
            extra = [rng.randrange(2)]
        elif kind == 1:
            files = [rng.randrange(3) for _ in range(rng.randrange(4))]
            extra = [len(files)]
            for file in files:
                extra += [file] + ([rng.randrange(2)] if file == 1 else [])
        media.append([kind] + extra)
    words += [len(media)] + [word for item in media for word in item]
    peers = [p for p in PEERS if rng.random() < 0.7]
    words.append(len(peers))
    for p in peers:
        kind = base["kind"] if p == base["peer"] and rng.random() < 0.9 else rng.randrange(4)
        words += [p, kind] + ([one(rng, (0, 1), 0)] if kind else [])
    return words


def case(rng):
    peer = rng.choice(PEERS)
    base = {"peer": peer, "namespace": rng.choice((0, 0, 0, 7, 9)), "incoming": rng.randrange(2),
            "forward": rng.random() < 0.3, "imported": rng.randrange(2), "original": rng.choice((-1,) + PEERS),
            "author": rng.choice((-1, peer, peer, 1, 2)), "kind": rng.randrange(4)}
    words = [rng.choice((1, 2, peer)), rng.choice((1, peer, 99)), one(rng, (0, 1, 2**31 - 1, -1), 600), rng.randrange(2)]
    return " ".join(map(str, words + message(rng, base) + message(rng, base)))


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("out", nargs="?")
    parser.add_argument("--count", type=int, default=100000)
    args = parser.parse_args()
    out = Path(args.out or tempfile.mkdtemp())
    out.mkdir(parents=True, exist_ok=True)
    app = "".join(re.sub(r"(?m)^import .*\n", "", source.read_text()) for source in SOURCES)
    (out / "main.swift").write_text(STAND_INS + app + DRIVER)
    subprocess.run(["swiftc", "-O", "-package-name", "compare", str(out / "main.swift"), "-o", str(out / "swift-side")], check=True)
    subprocess.run(["cargo", "build", "--release", "--example", "compare", "--target-dir", str(out / "target")], cwd=CRATE, check=True)
    rng = random.Random(1)
    lines = [case(rng) for _ in range(args.count)]
    text = ("\n".join(lines) + "\n").encode()
    swift, rust = (
        subprocess.run([str(program)], input=text, stdout=subprocess.PIPE, check=True).stdout.decode().split("\n")[:-1]
        for program in (out / "swift-side", out / "target" / "release" / "examples" / "compare")
    )
    different = [i for i, (a, b) in enumerate(zip(swift, rust)) if a != b]
    missing = abs(len(lines) - len(swift)) + abs(len(lines) - len(rust))
    yes = [sum(answer[k] == "1" for answer in swift) for k in range(3)]
    print(f"{len(lines)} cases, {len(different)} differences, {missing} missing; yes answers {yes}")
    for i in different[:3]:
        print(lines[i], "\n swift", swift[i], "rust", rust[i])
    raise SystemExit(1 if different or missing else 0)


if __name__ == "__main__":
    main()
