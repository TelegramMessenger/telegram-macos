import Foundation
import PlatformServices; import FoundationUtils
import SwiftSignalKit
import TelegramCore
import TelegramTheme
import TelegramUtils
import InputDataUI
import InputTextView
import LoomCore
import LoomUI
import InlineStickerLayer

extension PeerInfoLoomRowsItem {
    func makeRecord(profileText: PeerInfoProfileRowText? = nil, scale: CGFloat = System.backingScale) -> Value {
        links = []
        var infoLabels: Set<String> = []
        let values = rows.enumerated().map { index, item -> Value in
            var targets: [Any] = []
            defer { links.append(targets) }
            switch item {
            case let row as PeerInfoSectionTextItem: return sectionTextRecord(row, index: index, text: profileText, registrations: &infoLabels, links: &targets)
            case let row as PeerInfoHoursRowItem:
                row.measure(appearance)
                return .record(row.layout.merging(row.record(id: localRowId(index), index: index, kind: "hours")).merging(["revealed": .bool(row.revealed)]))
            case let row as PeerInfoLocationRowItem:
                return .record(row.record(id: localRowId(index), index: index, kind: "location").merging([
                    "name": .string(row.title), "detail": .string(row.location.address), "map": .string(PeerInfoLoomRowsImages.mapName(row) ?? ""),
                ]))
            case let row as UnofficialWarningItem:
                let spoken = String.spokenLabel(row.text.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FFFC}"))))
                return .record(row.record(id: rowId(at: index), index: index, kind: "unofficialWarning").merging(["text": .string(row.text), "spoken": .string(spoken)]))
            case let row as PersonalChannelRowItem: return personalChannelRecord(row, index: index)
            case let row as CommunityInfoRowItem: return communityRecord(row, index: index, scale: scale)
            case let row as TextAndLabelItem: return infoRecord(row, index: index, links: &targets)
            default: return actionRecord(item, index: index)
            }
        }
        profileText?.keepInfoLabels(infoLabels)
        let page: LoomRecord = [
            "hoursIndex": rows.firstIndex { $0 is PeerInfoHoursRowItem }.map(Value.int) ?? .null,
            "plainList": .bool(theme.colors.listBackground == theme.colors.background),
            "rows": .list(values), "key": pageKey.map(Value.string) ?? .null,
            "resizeDuration": .double(0), "width": .double(Double(blockWidth)),
        ]
        return .record(page.merging(appearance?.record ?? ["icon": .string("")]))
    }

    private func infoRecord(_ row: TextAndLabelItem, index: Int, links: inout [Any]) -> Value {
        let value = row.displayedValue, segments = value.segments
        let spans = Self.spans(segments, row: index, links: &links, richText: row.profileRole["kind"] == .string("notes"), prefix: keyPrefix)
        var record: LoomRecord = [
            "id": .string(localRowId(index)), "index": .int(index), "info": .bool(true), "expanded": .bool(row.expanded), "position": row.viewType.documentPosition,
            "label": .string(row.label), "spans": .list(spans), "plain": .string(value.string.trimmingCharacters(in: .whitespacesAndNewlines)), "desc": .string(row.descriptionText ?? ""),
            "gift": .bool(row.gift != nil), "copies": .bool(row.showsCopyButton), "qr": .bool(row.qrCode != nil),
            "isTextSelectable": .bool(row.isTextSelectable), "canCopy": .bool(row.canCopy), "acts": .bool(row.acts), "selectAll": .bool(row.selectsWholeText),
            "profileStyle": .bool(row.profileStyle), "valueTint": .string(Self.hex(Self.inlineStickerTextColor(segments))),
        ]
        for key in ["field", "kind", "tone"] { record[key] = row.profileRole[key] }
        if row.usesBirthdayTextSystem {
            record["kind"] = .string("birthday")
        } else if row.profileRole["kind"] == .string("about") {
            record["hasLaunch"] = .bool(row.launchApp != nil)
            record["launchAppTitle"] = row.launchAppTitle.map(Value.string)
            record["launchOnly"] = .bool(row.isProfileLaunchButtonOnly)
        } else if row.profileRole["kind"] == .string("notes") {
            record["fontSize"] = .double(Double(segments.first?.font?.pointSize ?? .title))
        }
        return .record(record)
    }

    private func sectionTextRecord(_ row: PeerInfoSectionTextItem, index: Int, text: PeerInfoProfileRowText?,
                                   registrations: inout Set<String>, links: inout [Any]) -> Value {
        let textSize = row.layout?.size ?? .zero
        let segments = row.text.segments
        let font = segments.first?.font
        let insets = row.viewType.innerInset
        let id = "info-text/\(index)/section"
        let targets = row.layout?.links.map { ($0.range, keyPrefix + "\(index):\($0.target)") }
        let spans: Value
        if let hosted = text?.infoSpans(id, row: row,
                                        layout: row.layout?.withLinks(targets ?? [], paletteIdentity: 0)) {
            registrations.insert(id)
            links = row.linkValues
            spans = hosted
        } else {
            spans = .list(Self.spans(segments, row: index, links: &links, includeFont: true, richText: row.profileRole["verification"] == .bool(true), prefix: keyPrefix))
        }
        return .record([
            "id": .string(rowId(at: index)),
            "index": .int(index),
            "kind": .string(row.viewType == .textTopItem ? "header" : "footer"),
            "spans": spans,
            "tint": .string(Self.hex(Self.inlineStickerTextColor(segments))),
            "hosted": .bool(true),
            "spoken": .string(row.spokenText),
            "fontSize": .double(Double(font?.pointSize ?? 11.5)),
            "textX": .double(Double(insets.left)),
            "textY": .double(Double(row.viewType == .textBottomItem && LoomSkinHost.token("profileFieldLayout", screen: "peerinfo.root") == 1 ? 10 : row.inset.top + insets.top)),
            "textWidth": .double(Double(textSize.width)),
            "textHeight": .double(Double(textSize.height)),
            "height": .double(Double(row.height)),
            "codeHeaders": Self.codeHeaderRecords(row.codeHeaders),
        ])
    }

    private static func codeHeaderRecords(_ headers: [PeerInfoSectionTextItem.CodeHeader]) -> Value {
        .list(headers.enumerated().map { index, header in
            .record(["id": .int(index), "x": .double(header.frame.minX), "y": .double(header.frame.minY),
                     "width": .double(header.frame.width), "height": .double(header.frame.height)])
        })
    }

    private func personalChannelRecord(_ row: PersonalChannelRowItem, index: Int) -> Value {
        let peer = row.peer._asPeer()
        let status = PremiumStatusControl.controlSize(peer, true, left: false).map { size -> Value in
            .record(["peerId": .string(String(row.peer.id.toInt64())), "width": .double(size.width), "height": .double(size.height)])
        }
        return .record(row.record(id: rowId(at: index), index: index, kind: "personalChannel").merging([
            "count": row.subscribers.map { .int(Int($0)) } ?? .null, "avatar": .record(["image": .string(LoomPeerAvatars.name(row.peer.id))]),
            "name": .string(peer.displayTitle), "status": status ?? .null, "message": row.preview.isEmpty ? .null : row.preview.loomModel(icons: true),
            "spoken": .string(row.spokenPreview), "timestamp": row.date.map(Value.string) ?? .null, "isLoading": .bool(row.isLoading),
        ]))
    }

    private func communityRecord(_ row: CommunityInfoRowItem, index: Int, scale: CGFloat) -> Value {
        .record(row.record(id: rowId(at: index), index: index, kind: "community").merging([
            "chatCount": .int(Int(row.chatCount)), "hiddenLink": .bool(row.hiddenLink), "name": .string(row.peer?._asPeer().displayTitle ?? ""), "scale": .double(scale),
            "avatar": row.peer == nil ? .null : .record(["image": .string(LoomPeerAvatars.name(row.communityId)), "stack": .bool(row.peer.map { if case .community = $0 { true } else { false } } ?? false)]),
            "hasCard": .bool(row.cardLayout != nil),
        ]))
    }

    func rowId(at index: Int) -> String {
        if let verificationId = rows[index].profileRole["rowId"]?.asInt {
            return keyPrefix + "r\(verificationId)"
        }
        return keyPrefix + "r\(legacyActionIds.isEmpty ? index : legacyActionIds[index])"
    }

    private func actionRecord(_ item: PeerInfoRowItem, index: Int) -> Value {
        var record = item.record(id: rowId(at: index), index: index, kind: "action")
        record["contactMode"] = item.profileRole["contactMode"]
        if let key = (item as? PeerInfoActionRowItem)?.identicon {
            record["identicon"] = .record(["sha1": .list(key.sha1.data().map { .int(Int($0)) }), "sha256": .list(key.sha256.data().map { .int(Int($0)) }), "side": .double(24)])
        }
        if !legacyActionIds.isEmpty { record["hasCard"] = .bool(item.cardLayout != nil) }
        return .record(record)
    }

    static func codeBlocks(_ segments: [PeerInfoTextSegment]) -> [(range: NSRange, language: String)] {
        var blocks: [(range: NSRange, language: String)] = []
        var location = 0
        var previous: String?
        for segment in segments {
            let length = segment.text.utf16.count
            if let language = segment.codeLanguage {
                if previous == language, let last = blocks.last, NSMaxRange(last.range) == location {
                    blocks[blocks.count - 1].range.length += length
                } else {
                    blocks.append((NSRange(location: location, length: length), language))
                }
            }
            previous = segment.codeLanguage
            location += length
        }
        return blocks
    }

    static func spans(_ segments: [PeerInfoTextSegment], row: Int, links: inout [Any], includeFont: Bool = false, richText: Bool = false, prefix: String = "") -> [Value] {
        var out: [Value] = []
        let codeBlocks = richText ? Self.codeBlocks(segments) : []
        var location = 0
        for segment in segments {
            defer { location += segment.text.utf16.count }
            var span: [String: Value] = ["text": .string(segment.text)]
            if let color = segment.color {
                span["color"] = .string(hex(color))
            }
            if richText {
                span.merge(richTextFields(segment)) { _, value in value }
                if let block = codeBlocks.firstIndex(where: { NSLocationInRange(location, $0.range) }) {
                    span["pre"] = .record(["index": .int(block), "language": .string(codeBlocks[block].language)])
                }
            } else if includeFont, let font = segment.font {
                span["size"] = .double(Double(font.pointSize))
                if font.isBold {
                    span["weight"] = .string("bold")
                }
            }
            if let link = segment.link {
                span["link"] = .string(prefix + "\(row):\(links.count)")
                links.append(link)
            }
            out.append(.record(span))
        }
        return out
    }

    private static func richTextFields(_ segment: PeerInfoTextSegment) -> [String: Value] {
        var span: [String: Value] = [:]
        if let font = segment.font {
            let size = font.pointSize
            let code = font == .code(size)
            span["size"] = .double(Double(size))
            if code || font == .medium(size) || font == .boldItalic(size) {
                span["weight"] = .string("medium")
            } else if font == .bold(size) || font.isBold {
                span["weight"] = .string("semibold")
            }
            if font.isItalic { span["italic"] = .bool(true) }
            if code || font.isMonospaced { span["mono"] = .bool(true) }
            if segment.monospace { span["code"] = .bool(true) }
        }
        if segment.strike { span["strike"] = .bool(true) }
        if segment.underline { span["underline"] = .bool(true) }
        if segment.spoiler { span["spoiler"] = .bool(true) }
        if let sticker = segment.sticker, let id = InlineStickerItem.loomEmojiId(sticker) {
            span["emoji"] = .string(id)
        }
        if let quote = segment.quote, !quote.isCode {
            var record: [String: Value] = [
                "id": .string(String(quote.id)), "color": .string(hex(PlatformColor(quote.colors.main))),
                "icon": .string("icon.quote"), "space": .double(Double(quote.space)),
            ]
            if let secondary = quote.colors.secondary { record["secondary"] = .string(hex(PlatformColor(secondary))) }
            if let tertiary = quote.colors.tertiary { record["tertiary"] = .string(hex(PlatformColor(tertiary))) }
            span["quote"] = .record(record)
        }
        return span
    }

    static func inlineStickerTextColor(_ segments: [PeerInfoTextSegment]) -> PlatformColor {
        segments.last(where: { !$0.text.isEmpty })?.color ?? theme.colors.text
    }

    private static let hexCache = Atomic<[PlatformColor: String]>(value: [:])

    static func hex(_ color: PlatformColor) -> String {
        if let cached = hexCache.with({ $0[color] }) { return cached }
        let value = color.loomSRGBHex(uppercase: false)
        _ = hexCache.modify { cache in
            var cache = cache.count >= 256 ? [:] : cache
            cache[color] = value
            return cache
        }
        return value
    }
}
