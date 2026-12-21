import Cocoa
import LoomAppKit; import ColorEquality; import FoundationUtils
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
        let ink = appearance
        var values: [Value] = []
        var hoursIndex: Int?
        var infoLabels: Set<String> = []
        func button(_ kind: String) -> Value {
            let size = PeerInfoLoomRowsImages.size(kind)
            return .record(["kind": .string(kind), "w": .double(size.width), "h": .double(size.height)])
        }
        for (index, item) in rows.enumerated() {
            if let section = item as? PeerInfoSectionTextItem {
                var linkValues: [Any] = []
                values.append(sectionTextRecord(section, index: index, text: profileText, registrations: &infoLabels, links: &linkValues))
                links.append(linkValues)
                continue
            }
            if let hours = item as? PeerInfoHoursRowItem {
                hoursIndex = index
                values.append(hoursRecord(hours, index: index, ink: ink))
                links.append([])
                continue
            }
            if let location = item as? PeerInfoLocationRowItem {
                values.append(locationRecord(location, index: index, ink: ink))
                links.append([])
                continue
            }
            if let warning = item as? UnofficialWarningItem {
                let inset = warning.viewType.innerInset
                values.append(.record(["id": .string(rowId(at: index)), "kind": "unofficialWarning", "text": .string(warning.text),
                                       "left": .double(inset.left), "right": .double(inset.right), "top": .double(inset.top), "bottom": .double(inset.bottom)]))
                links.append([])
                continue
            }
            if let channel = item as? PersonalChannelRowItem {
                values.append(personalChannelRecord(channel, index: index, ink: ink))
                links.append([])
                continue
            }
            if let community = item as? CommunityInfoRowItem {
                values.append(communityRecord(community, index: index, scale: scale))
                links.append([])
                continue
            }
            guard let row = item as? TextAndLabelItem else {
                links.append([])
                values.append(actionRecord(item, index: index, ink: ink))
                continue
            }
            var linkValues: [Any] = []
            let value = row.displayedValue
            let segments = value.segments
            let spans = Self.spans(segments, row: index, links: &linkValues, richText: row.profileRole["kind"] == .string("notes"), prefix: keyPrefix)
            links.append(linkValues)
            let qrSize = row.qrCode != nil ? PeerInfoLoomRowsImages.size("qr") : .zero
            let labelColor = PeerInfoLoomRowsItem.hex(ink?.label ?? row.labelColor)
            var record: [String: Value] = [
                "id": .string(localRowId(index)),
                "index": .int(index),
                "info": .bool(true),
                "expanded": .bool(row.expanded),
                "label": .string(row.label),
                "labelColor": .string(labelColor),
                "spans": .list(spans),
                "position": row.viewType.documentPosition,
                "giftButton": row.gift == nil ? .null : button("gift"),
                "copyButton": row.showsCopyButton ? button("copy") : .null,
                "qr": .bool(row.qrCode != nil),
                "isTextSelectable": .bool(row.isTextSelectable),
                "canCopy": .bool(row.canCopy),
                "selectAll": .bool(row.selectsWholeText),
                "plain": .string(value.string.trimmingCharacters(in: .whitespacesAndNewlines)),
                "qrW": .double(Double(qrSize.width)),
                "qrH": .double(Double(qrSize.height)),
                "desc": .string(row.descriptionText ?? ""),
                "descSize": .double(Double(CGFloat.short)),
                "descColor": .string(PeerInfoLoomRowsItem.hex(ink?.label ?? theme.colors.grayText)),
                "profileStyle": .bool(row.profileStyle),
            ]
            record["field"] = row.profileRole["field"]
            record["kind"] = row.profileRole["kind"]
            record["valueTint"] = .string(Self.hex(Self.inlineStickerTextColor(segments)))
            if row.usesBirthdayTextSystem {
                record["kind"] = .string("birthday")
            } else if row.profileRole["kind"] == .string("about") {
                record["hasLaunch"] = .bool(row.launchApp != nil)
                record["launchAppTitle"] = row.launchAppTitle.map(Value.string)
                record["launchOnly"] = .bool(row.isProfileLaunchButtonOnly)
            } else if row.profileRole["kind"] == .string("notes") {
                let font = segments.first?.font
                record["fontSize"] = .double(Double(font?.pointSize ?? .title))
                record["textColor"] = .string(Self.hex(Self.inlineStickerTextColor(segments)))
            }
            values.append(.record(record))
        }
        profileText?.keepInfoLabels(infoLabels)
        return .record([
            "hoursIndex": hoursIndex.map(Value.int) ?? .null,
            "plainList": .bool(theme.colors.listBackground == theme.colors.background),
            "rows": .list(values), "key": pageKey.map(Value.string) ?? .null,
            "separator": .string(PeerInfoLoomRowsItem.hex(ink?.separator ?? theme.colors.border)),
            "icon": .string(ink == nil ? "" : "white"),
            "fill": .string(PeerInfoLoomRowsItem.hex(ink?.fill ?? theme.colors.background)),
            "resizeDuration": .double(0),
            "width": .double(Double(blockWidth)),
        ])
    }

    private func locationRecord(_ row: PeerInfoLocationRowItem, index: Int, ink: PeerInfoCardAppearance?) -> Value {
        let insets = row.viewType.innerInset
        let mapSize = row.arguments?.boundingSize ?? .zero
        return .record([
            "id": .string(localRowId(index)), "index": .int(index), "kind": "location",
            "name": .string(row.title), "detail": .string(row.location.address), "labelColor": .string(Self.hex(ink?.label ?? theme.colors.grayText)),
            "map": .string(PeerInfoLoomRowsImages.mapName(row) ?? ""),
            "mapW": .double(mapSize.width), "mapH": .double(mapSize.height),
            "layoutWidth": .double(row.blockWidth), "rightInset": .double(insets.right),
            "leftInset": .double(insets.left), "topInset": .double(insets.top),
            "pin": .string(PeerInfoLoomRowsImages.locationPinName()),
            "height": .double(row.height), "position": row.viewType.documentPosition,
        ])
    }

    private func hoursRecord(_ row: PeerInfoHoursRowItem, index: Int, ink: PeerInfoCardAppearance?) -> Value {
        row.measure(ink)
        var record = row.layout
        let arrow = theme.icons[row.revealed ? .general_chevron_up : .general_chevron_down].systemSize
        record["id"] = .string(localRowId(index))
        record["index"] = .int(index)
        record["kind"] = "hours"
        record["position"] = row.viewType.documentPosition
        record["arrow"] = .string(PeerInfoLoomRowsImages.hoursName(revealed: row.revealed, tint: ink?.label))
        record["arrowW"] = .double(arrow.width)
        record["arrowH"] = .double(arrow.height)
        record["revealed"] = .bool(row.revealed)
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

    private func personalChannelRecord(_ row: PersonalChannelRowItem, index: Int, ink: PeerInfoCardAppearance?) -> Value {
        let width = row.blockWidth
        let insets = row.viewType.innerInset
        let label = ink?.label ?? theme.colors.listGrayText
        let peer = row.peer._asPeer()
        let status = PremiumStatusControl.controlSize(peer, true, left: false).map { size -> Value in
            .record(["image": .string(PeerInfoLoomRowsImages.personalChannelStatus(row.peer.id)),
                     "width": .double(size.width), "height": .double(size.height)])
        }
        return .record([
            "id": .string(rowId(at: index)), "index": .int(index), "kind": "personalChannel",
            "height": .double(Double(row.height)), "cardY": .double(Double(row.inset.top)),
            "heading": .string(row.headerTitle), "countLabel": row.headerSubscribers.map(Value.string) ?? .null,
            "headerColor": .string(Self.hex(label)), "dateColor": .string(Self.hex(ink?.label ?? theme.colors.grayText)),
            "leftInset": .double(insets.left), "rightInset": .double(insets.right), "layoutWidth": .double(width),
            "avatar": .record(["image": .string(LoomPeerAvatars.name(row.peer.id))]),
            "name": .string(peer.displayTitle),
            "status": status ?? .null,
            "message": row.preview.isEmpty ? .null : row.preview.loomModel(icons: true),
            "previewColor": .string(Self.hex(Self.personalChannelPreviewColor(ink))),
            "timestamp": row.date.map(Value.string) ?? .null,
            "isLoading": .bool(row.isLoading),
        ])
    }

    static func personalChannelPreviewColor(_ ink: PeerInfoCardAppearance?) -> NSColor {
        ink?.label ?? theme.chatList.grayTextColor
    }

    private func communityRecord(_ row: CommunityInfoRowItem, index: Int, scale: CGFloat) -> Value {
        let insets = row.viewType.innerInset
        let arrow = theme.icons[.generalNext].backingSize
        return .record([
            "id": .string(rowId(at: index)),
            "index": .int(index),
            "kind": .string("community"), "chatCount": .int(Int(row.chatCount)), "hiddenLink": .bool(row.hiddenLink),
            "height": .double(Double(row.height)),
            "name": .string(row.title), "detail": .string(row.subtitle), "scale": .double(scale),
            "layoutWidth": .double(row.blockWidth), "leftInset": .double(insets.left), "rightInset": .double(insets.right),
            "avatar": row.peer == nil ? .null : .record([
                "image": .string(LoomPeerAvatars.name(row.communityId)),
                "stack": .bool(row.peer is TelegramCommunity),
            ]),
            "next": .record(["image": .string(PeerInfoLoomRowsImages.communityNext), "width": .double(arrow.width), "height": .double(arrow.height)]),
            "position": row.viewType.documentPosition,
            "hasCard": .bool(row.cardLayout != nil),
        ])
    }

    func rowId(at index: Int) -> String {
        if let verificationId = rows[index].profileRole["rowId"]?.asInt {
            return keyPrefix + "r\(verificationId)"
        }
        return keyPrefix + "r\(legacyActionIds.isEmpty ? index : legacyActionIds[index])"
    }

    private func actionRecord(_ row: PeerInfoRowItem, index: Int, ink: PeerInfoCardAppearance?) -> Value {
        var next: Value = .null
        var details: LoomRecord = [
            "id": .string(rowId(at: index)), "index": .int(index), "kind": "action",
            "enabled": .bool(row.enabled), "height": .double(row.height), "position": row.viewType.documentPosition,
            "isActionRow": .bool(row is PeerInfoActionRowItem)
        ]
        if let row = row as? PeerInfoActionRowItem {
            let insets = row.viewType.innerInset
            details["rightEdge"] = .double(row.blockWidth - insets.right)
            details["titleInset"] = .double(insets.left)
            details["name"] = .string(row.name)
            details["contactMode"] = row.profileRole["contactMode"]
            details["iconWidth"] = row.leadingIconSize.map { .double($0.width) }
            if case .context = row.type { details["contextOnly"] = .bool(true) }
            details["nameSize"] = .double(NSFont.normal(.title).pointSize)
            details["nameColor"] = .string(Self.hex(row.nameColor))
            details["outerInset"] = .double(row.inset.left)
            if case .modern = row.viewType {
                details["titleTopInset"] = .double(insets.top)
                details["titleBottomInset"] = .double(insets.bottom)
            }
            switch row.type {
            case .next, .nextContext, .nextCount, .balance:
                let color = row.customTheme?.grayTextColor ?? theme.colors.grayText
                let arrowSize = theme.icons[.generalNext].backingSize
                next = .record([
                    "image": .string("next"),
                    "width": .double(Double(arrowSize.width)), "height": .double(Double(arrowSize.height)),
                ])
                if case let .nextContext(value) = row.type, !value.isEmpty { details["context"] = .string(value) }
                else if case let .nextCount(count) = row.type { details["contextCount"] = count.map { .int(Int($0)) } ?? .null }
                if details["context"] != nil || details["contextCount"] != nil {
                    details["contextColor"] = .string(Self.hex(color))
                    let background = row.customTheme?.backgroundColor ?? theme.colors.background
                    if background.alphaComponent > 0 { details["contextFill"] = .string(Self.hex(background)) }
                }
                if case let .balance(parts) = row.type, !legacyActionIds.isEmpty {
                    details["balanceColor"] = .string(Self.hex(theme.colors.grayText))
                    details["balance"] = .list(parts.map { part in
                        let size = part.currency.icon.size
                        return .record([
                            "image": .string(part.imageName), "text": .string(part.text),
                            "width": .double(floorToScreenPixels(size.width * 0.75)),
                            "height": .double(floorToScreenPixels(size.height * 0.75)),
                            "spacing": .int(part.currency == .filledTon ? 2 : 1),
                        ])
                    })
                }
                if let fingerprint = identicons[index] {
                    details["identicon"] = .record([
                        "sha1": .list(fingerprint.sha1.data().map { .int(Int($0)) }),
                        "sha256": .list(fingerprint.sha256.data().map { .int(Int($0)) }),
                        "side": .double(24),
                    ])
                }
            case let .selectable(on):
                let checkSize = TelegramThemeHooks.shared.image(.iconCheck).size
                details["check"] = .record([
                    "on": .bool(on),
                    "width": .double(Double(checkSize.width)), "height": .double(Double(checkSize.height)),
                ])
            case .loading:
                details["loading"] = .record([
                    "color": .string(Self.hex(row.customTheme?.secondaryColor ?? theme.colors.grayIcon)),
                ])
            case let .switchable(on):
                details["permissionSwitch"] = .record(["on": .bool(on)])
            default:
                break
            }
            if !legacyActionIds.isEmpty {
                details["leadingInset"] = .double(insets.left)
                if let iconSize = row.leadingIconSize {
                    details["leadingIcon"] = .record([
                        "image": .string(row.provider.map { PeerInfoLoomRowsImages.agentIconName($0, width: iconSize.width) } ?? PeerInfoLoomRowsImages.actionName(legacyActionIds[index]) + (ink == nil ? PeerInfoLoomRowsImages.rasterMarker : "")),
                        "width": .double(Double(iconSize.width)), "height": .double(Double(iconSize.height)),
                    ])
                }
                if let provider = row.provider {
                    details["agentName"] = provider["title"]
                    details["vendor"] = provider["vendor"]
                }
                details["hasCard"] = .bool(row.cardLayout != nil)
            }
        }
        details["next"] = next
        return .record(details)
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
                if font.fontDescriptor.symbolicTraits.contains(.bold) {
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
            let traits = font.fontDescriptor.symbolicTraits
            let code = font == .code(size)
            span["size"] = .double(Double(size))
            if code || font == .medium(size) || font == .boldItalic(size) {
                span["weight"] = .string("medium")
            } else if font == .bold(size) || traits.contains(.bold) {
                span["weight"] = .string("semibold")
            }
            if traits.contains(.italic) { span["italic"] = .bool(true) }
            if code || traits.contains(.monoSpace) { span["mono"] = .bool(true) }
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
                "id": .string(String(quote.id)), "color": .string(hex(quote.colors.main)),
                "icon": .string("icon.quote"), "space": .double(Double(quote.space)),
            ]
            if let secondary = quote.colors.secondary { record["secondary"] = .string(hex(secondary)) }
            if let tertiary = quote.colors.tertiary { record["tertiary"] = .string(hex(tertiary)) }
            span["quote"] = .record(record)
        }
        return span
    }

    static func inlineStickerTextColor(_ segments: [PeerInfoTextSegment]) -> NSColor {
        segments.last(where: { !$0.text.isEmpty })?.color ?? theme.colors.text
    }

    private static let hexCache = Atomic<[NSColor: String]>(value: [:])

    static func hex(_ color: NSColor) -> String {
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
