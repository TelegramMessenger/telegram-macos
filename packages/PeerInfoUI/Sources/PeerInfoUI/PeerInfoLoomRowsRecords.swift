import Cocoa
import TGUIKit
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramTheme
import TelegramContext
import TelegramUtils
import InputDataUI
import InputTextView
import LoomCore
import LoomUI
import Localization
import CommunityUI
import InlineStickerLayer
import PremiumStatusUI
import ShortPeerRow

extension PeerInfoLoomRowsItem {
    func makeRecord(profileText: PeerInfoProfileRowText? = nil, scale: CGFloat = System.backingScale) -> Value {
        links = []
        let ink = appearance
        var values: [Value] = []
        var hoursLabels: Set<String> = []
        var hoursIDs: Set<AnyHashable> = []
        var infoLabels: Set<String> = []
        for (index, item) in rows.enumerated() {
            if let section = item as? PeerInfoSectionTextItem {
                var linkValues: [Any] = []
                values.append(sectionTextRecord(section, index: index, text: profileText, registrations: &infoLabels, links: &linkValues))
                links.append(linkValues)
                continue
            }
            if let hours = item as? PeerInfoHoursRowItem {
                hoursIDs.insert(hours.stableId)
                values.append(hoursRecord(hours, index: index, ink: ink, text: profileText, registrationIDs: &hoursLabels))
                links.append([])
                continue
            }
            if item is PeerInfoAddressOnlyRowItem {
                values.append(.record([
                    "id": .string(rowId(at: index)), "index": .int(index), "kind": "addressOnly",
                    "height": .double(Double(item.height)),
                ]))
                links.append([])
                continue
            }
            if let location = item as? PeerInfoLocationRowItem, let profileText {
                values.append(locationRecord(location, index: index, ink: ink, text: profileText))
                links.append([])
                continue
            }
            if let warning = item as? UnofficialWarningItem {
                values.append(warningRecord(warning, index: index, colored: ink != nil, text: profileText))
                links.append([])
                continue
            }
            if let channel = item as? PersonalChannelRowItem, let profileText {
                values.append(personalChannelRecord(channel, index: index, ink: ink, text: profileText))
                links.append([])
                continue
            }
            if let community = item as? CommunityInfoRowItem, let profileText {
                values.append(communityRecord(community, index: index, text: profileText, scale: scale))
                links.append([])
                continue
            }
            guard let row = item as? TextAndLabelItem else {
                links.append([])
                values.append(actionRecord(item, index: index, ink: ink, text: profileText, registrations: &infoLabels))
                continue
            }
            let textId = "info-text/\(index)"
            func register(_ suffix: String, _ source: NSAttributedString, _ layout: LoomHostTextLayout?,
                          shapedSource: NSAttributedString? = nil,
                          targets: [(range: NSRange, target: String)]? = nil) -> Value? {
                let id = textId + "/" + suffix
                if let spans = profileText?.infoSpans(id, source: source, shapedSource: shapedSource, layout: layout,
                                                      width: row.textWidth, links: targets) {
                    infoLabels.insert(id)
                    return spans
                }
                return nil
            }
            var linkValues = row.valueLinks
            let valueTargets = row.valueLayout?.links.map { ($0.range, keyPrefix + "\(index):\($0.target)") }
            let valueSpans = register("value", row.displayedValueText, row.valueLayout,
                                      shapedSource: row.valueLayoutSource, targets: valueTargets)
            if valueSpans == nil { linkValues.removeAll() }
            let spans = valueSpans ?? .list(Self.spans(row.visibleValueText, row: index, links: &linkValues, richText: index == notesIndex, prefix: keyPrefix))
            links.append(linkValues)
            let border: Bool
            if case let .modern(position, _) = row.viewType {
                border = position.border
            } else {
                border = false
            }
            let button: String
            if row.gift != nil {
                button = "gift"
            } else if row.showsCopyButton {
                button = "copy"
            } else {
                button = ""
            }
            let width = blockWidth
            func centerY(_ height: CGFloat) -> CGFloat { round((row.height - height) / 2) }
            let buttonSize = button.isEmpty ? NSSize.zero : PeerInfoLoomRowsImages.size(button)
            let buttonX = width - buttonSize.width - 14
            let qrSize = row.qrCode != nil ? PeerInfoLoomRowsImages.size("qr") : .zero
            let qrX = (button.isEmpty ? width - 14 : buttonX) - qrSize.width - 4
            let more = row.hasMore == true
            let moreSize = row.moreLayout?.size ?? .zero
            let launch = index == aboutIndex ? row.launchApp : nil
            let moreBottom = launch != nil ? row.textY + row.measuredValueSize.height + 1 : row.height - 12 + 3
            let moreText = row.displayedMoreText
            var moreTargets: [(range: NSRange, target: String)] = []
            if more {
                moreText.enumerateAttribute(.link, in: moreText.range) { value, range, _ in
                    if value != nil { moreTargets.append((range, keyPrefix + "more:\(index)")) }
                }
            }
            let moreSpans = register("more", moreText, row.moreLayout, shapedSource: row.moreLayoutSource, targets: moreTargets)
            var rawMoreLinks: [Any] = []
            let moreFallback = more ? Self.spans(moreText, row: index, links: &rawMoreLinks).map { span -> Value in
                guard case var .record(fields) = span, fields["link"] != nil else { return span }
                fields["link"] = .string(keyPrefix + "more:\(index)")
                return .record(fields)
            } : []
            let description = row.displayedDescriptionText
            let descAttributes = description.flatMap { $0.length > 0 ? $0.attributes(at: 0, effectiveRange: nil) : nil }
            let descFont = descAttributes?[.font] as? NSFont
            let descColor = ink?.label ?? (descAttributes?[.foregroundColor] as? NSColor) ?? theme.colors.grayText
            let field = row.accessibilityFieldName
            let action = row.gift != nil ? L.voiceOver.commonGift : L.voiceOver.commonCopy
            let labelColor = PeerInfoLoomRowsItem.hex(ink?.label ?? (row.label.length > 0 ? row.label.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor : nil) ?? theme.colors.grayText)
            var record: [String: Value] = [
                "id": .string(localRowId(index)),
                "index": .int(index),
                "label": .string(row.label.string),
                "labelColor": .string(labelColor),
                "labelHeight": .double(Double(row.measuredLabelHeight)),
                "spans": spans,
                "textWidth": .double(Double(row.measuredValueSize.width)),
                "textHeight": .double(Double(row.measuredValueSize.height)),
                "height": .double(Double(row.height)),
                "labelY": .double(Double(row.labelY)),
                "textY": .double(Double(row.textY)),
                "border": .bool(border),
                "button": .string(button),
                "qr": .bool(row.qrCode != nil),
                "selectable": .bool(row.isTextSelectable && row.canCopy),
                "selectAll": .bool(row.selectsWholeText),
                "plain": .string(row.displayedValueText.string.trimmingCharacters(in: .whitespacesAndNewlines)),
                "buttonX": .double(Double(buttonX)),
                "buttonY": .double(Double(centerY(buttonSize.height))),
                "buttonW": .double(Double(buttonSize.width)),
                "buttonH": .double(Double(buttonSize.height)),
                "buttonLabel": .string(field.isEmpty ? action : "\(action), \(field)"),
                "qrX": .double(Double(qrX)),
                "qrY": .double(Double(centerY(qrSize.height))),
                "qrW": .double(Double(qrSize.width)),
                "qrH": .double(Double(qrSize.height)),
                "desc": .string(description?.string ?? ""),
                "descSize": .double(Double(descFont?.pointSize ?? 12)),
                "descColor": .string(PeerInfoLoomRowsItem.hex(descColor)),
                "descX": .double(Double(width - (row.descriptionLayout?.size.width ?? 0) - 14)),
                "descY": .double(12),
                "descW": .double(Double(row.descriptionLayout?.size.width ?? 0)),
                "descH": .double(Double(row.descriptionLayout?.size.height ?? 0)),
                "more": .bool(more),
                "moreSpans": moreSpans ?? .list(moreFallback),
                "moreX": .double(Double(width - moreSize.width - 24)),
                "moreLeadingInset": .double(Double(row.moreLeadingInset)),
                "moreY": .double(Double(moreBottom - moreSize.height)),
                "moreW": .double(Double(moreSize.width + 10)),
                "moreH": .double(Double(moreSize.height)),
                "shadowX": .double(Double(width - 114)),
                "shadowY": .double(Double(moreBottom - 20)),
                "cardRadius": .double(row.profileStyle ? Double(row.cardLayout?.cornerRadius ?? PeerInfoCardAppearance.cardLayout.cornerRadius) : 20),
                "cardContinuous": .bool(row.cardLayout == PeerInfoCardAppearance.ownProfileCardLayout),
            ]
            if let labelSpans = register("label", row.displayedLabelText, row.labelLayout) {
                record["labelSpans"] = labelSpans
                record["labelWidth"] = .double(Double(row.labelLayout?.size.width ?? 0))
            }
            if let description, let descSpans = register("description", description, row.descriptionLayout) {
                record["descSpans"] = descSpans
            }
            if row.canCopy, !row.codeHeaders.isEmpty {
                record["codeHeaders"] = Self.codeHeaderRecords(row.codeHeaders)
            }
            record["valueTint"] = .string(Self.hex(Self.inlineStickerTextColor(row.displayedValueText)))
            if row.usesBirthdayTextSystem {
                record["kind"] = .string("birthday")
                record["accessibilityLabel"] = .string(field)
            } else if index == aboutIndex {
                record["kind"] = .string("about")
                record["hasMenu"] = .bool(row.canCopy)
                record["launchTitle"] = .string(launch == nil ? "" : (row.launchAppTitle ?? L.botInfo.openApp))
                record["launchOnly"] = .bool(row.isProfileLaunchButtonOnly)
            } else if index == notesIndex {
                let text = row.displayedValueText
                let font = text.length > 0 ? text.attribute(.font, at: 0, effectiveRange: nil) as? NSFont : nil
                record["kind"] = .string("notes")
                record["hasMenu"] = .bool(row.canCopy)
                record["fontSize"] = .double(Double(font?.pointSize ?? .title))
                record["textColor"] = .string(Self.hex(Self.inlineStickerTextColor(text)))
            } else if index == peerIdIndex {
                record["kind"] = .string("peerId")
                record["hasMenu"] = .bool(row.canCopy)
            } else if index == topicAddressIndex {
                record["kind"] = .string("topicAddress")
            }
            values.append(.record(record))
        }
        profileText?.keepHoursLabels(hoursLabels, for: hoursIDs)
        if warningRow == nil { profileText?.clearWarning() }
        profileText?.keepInfoLabels(infoLabels)
        return .record([
            "rows": .list(pageKey.map { key in values.map { Self.carding($0, key) } } ?? values),
            "separator": .string(PeerInfoLoomRowsItem.hex(ink?.separator ?? theme.colors.border)),
            "icon": .string(ink == nil ? "" : "white"),
            "fill": .string(PeerInfoLoomRowsItem.hex(ink?.fill ?? theme.colors.background)),
            "resizeDuration": .double(0),
            "width": .double(Double(blockWidth)),
        ])
    }

    private static func carding(_ row: Value, _ key: String) -> Value {
        guard case var .record(fields) = row else { return row }
        fields["card"] = .string(key)
        return .record(fields)
    }

    private func locationRecord(_ row: PeerInfoLocationRowItem, index: Int, ink: PeerInfoCardAppearance?, text: PeerInfoProfileRowText) -> Value {
        let insets = row.viewType.innerInset
        let mapSize = row.arguments?.boundingSize ?? .zero
        let captions = text.locationRecords(row, titleColor: ink?.label ?? theme.colors.grayText,
                                            addressColor: ink == nil ? theme.colors.text : .white)
        let pinSize: CGFloat = 25
        let mapX: Double = Double(row.blockWidth - mapSize.width - insets.right)
        let mapY: Double = Double(round((row.height - mapSize.height) / 2))
        let mapW: Double = Double(mapSize.width)
        let mapH: Double = Double(mapSize.height)
        let pinX: Double = Double(round((mapSize.width - pinSize) / 2))
        let pinY: Double = Double(round((mapSize.height - pinSize) / 2))
        let pin: Double = Double(pinSize)
        let rowHeight: Double = Double(row.height)
        let id: String = localRowId(index)
        let map: String = PeerInfoLoomRowsImages.mapName(row) ?? ""
        let pressColor: String = ink == nil ? "" : Self.cardPressColor
        let accessibilityLabel: String = row.accessibilityLabel ?? ""
        let accessibilityValue: String = row.accessibilityValue ?? ""
        return .record([
            "id": .string(id), "index": .int(index), "kind": "location",
            "title": captions.title,
            "address": captions.address,
            "map": .string(map),
            "mapX": .double(mapX),
            "mapY": .double(mapY),
            "mapW": .double(mapW), "mapH": .double(mapH),
            "pin": .string(PeerInfoLoomRowsImages.locationPinName()),
            "pinX": .double(pinX),
            "pinY": .double(pinY),
            "pinSize": .double(pin),
            "height": .double(rowHeight), "border": .bool(row.hasBorder),
            "pressColor": .string(pressColor),
            "accessibilityLabel": .string(accessibilityLabel),
            "accessibilityValue": .string(accessibilityValue),
            "cardRadius": .double(Double(row.cardLayout?.cornerRadius ?? PeerInfoCardAppearance.cardLayout.cornerRadius)),
            "cardContinuous": .bool(row.cardLayout == PeerInfoCardAppearance.ownProfileCardLayout),
        ])
    }

    private func hoursRecord(_ row: PeerInfoHoursRowItem, index: Int, ink: PeerInfoCardAppearance?, text: PeerInfoProfileRowText?, registrationIDs: inout Set<String>) -> Value {
        let insets = row.viewType.innerInset
        let right = row.blockWidth - insets.right
        let rightColumn = right - row.chevronInset
        let label = ink?.label ?? theme.colors.grayText
        let status = ink.map { row.isOpen ? NSColor.white : $0.label }
        let accent: NSColor = ink == nil ? theme.colors.accent : .white
        let arrow = row.revealed ? theme.icons.general_chevron_up : theme.icons.general_chevron_down
        let arrowSize = arrow.systemSize
        let accessibilityLabel = row.accessibilityLabel ?? ""
        let accessibilityValue = row.accessibilityValue ?? ""
        let exposesDays = text?.exposesHoursDays(row) == true
        func accessibilityText(_ caption: PeerInfoHoursCaption) -> Value {
            let spoken = TGUIKitAccessibility.trimmingTrailingChevron(caption.spokenText)
            guard !spoken.isEmpty, !accessibilityLabel.contains(spoken), !accessibilityValue.contains(spoken) else { return .null }
            return .string(spoken)
        }
        func field(_ caption: PeerInfoHoursCaption, key: String, id: Int = 0, x: CGFloat, y: CGFloat, color: NSColor?, exposeAccessibility: Bool = false) -> Value {
            let color = color ?? caption.color
            var value: [String: Value] = [
                "id": .int(id), "text": .string(caption.text), "size": .double(Double(caption.font.pointSize)),
                "color": .string(Self.hex(color)), "x": .double(Double(x)), "y": .double(Double(y)),
                "width": .double(Double(caption.size.width)), "height": .double(Double(caption.size.height)),
            ]
            if let text {
                let tag = "hours/\(index)/\(key)"
                registrationIDs.insert(tag)
                value["spans"] = text.hoursSpans(tag, caption: caption, color: color)
            }
            if exposeAccessibility {
                value["axText"] = accessibilityText(caption)
            }
            return .record(value)
        }
        var dayY: CGFloat = 0
        let days: [Value] = row.days.enumerated().map { dayIndex, day in
            var lineY: CGFloat = 8
            let lines = day.hours.enumerated().map { index, hour in
                let line = field(hour, key: "day/\(dayIndex)/interval/\(index)", id: index, x: rightColumn - insets.left - hour.size.width, y: lineY, color: label, exposeAccessibility: exposesDays)
                lineY += hour.size.height + 4
                return line
            }
            let record: Value = .record([
                "id": .int(dayIndex), "y": .double(Double(dayY)), "height": .double(Double(day.height)),
                "name": field(day.day, key: "day/\(dayIndex)/name", x: 0, y: 8, color: ink == nil ? nil : .white, exposeAccessibility: exposesDays),
                "lines": .list(lines),
            ])
            dayY += day.height
            return record
        }
        let zoneID = text?.hoursZoneID(for: row) ?? 0
        let zoneKey = "zone/\(zoneID)"
        let zone = row.displayZoneText.map { layout -> Value in
            let size = CGSize(width: layout.size.width + 10, height: layout.size.height + 4)
            let x = rightColumn - size.width
            let y = row.summaryBottom + 4
            return .record([
                "id": .int(zoneID),
                "registration": .string("hours/\(index)/\(zoneKey)"),
                "label": field(layout, key: zoneKey, x: 5, y: 2, color: accent),
                "axText": accessibilityText(layout),
                "background": .string(ink == nil ? "accent@0.1" : "white@0.1"),
                "x": .double(Double(x)), "y": .double(Double(y)),
                "width": .double(Double(size.width)), "height": .double(Double(size.height)),
            ])
        }
        let zones = text?.hoursZones(in: row, active: zone) ?? (zone.map { [$0] } ?? [])
        return .record([
            "id": .string(localRowId(index)), "index": .int(index), "kind": "hours",
            "title": field(row.titleLayout, key: "title", x: insets.left, y: insets.top, color: label),
            "status": field(row.statusLayout, key: "status", x: insets.left, y: row.statusY, color: status),
            "today": field(row.todayHoursLayout, key: "today", x: rightColumn - row.todayHoursLayout.size.width, y: row.statusY, color: label),
            "arrow": .string(PeerInfoLoomRowsImages.hoursName(revealed: row.revealed, tint: ink?.label)),
            "arrowX": .double(Double(right - arrowSize.width)),
            "arrowY": .double(Double(row.statusY + (row.statusLayout.size.height - arrowSize.height) / 2)),
            "arrowW": .double(Double(arrowSize.width)), "arrowH": .double(Double(arrowSize.height)),
            "zone": zone ?? .null, "zones": .list(zones),
            "days": .list(days), "daysY": .double(Double(row.basicHeight)),
            "daysX": .double(Double(insets.left)), "daysWidth": .double(Double(max(0, rightColumn - insets.left))),
            "daysHeight": .double(Double(row.height - row.basicHeight - insets.bottom)),
            "height": .double(Double(row.height)), "border": .bool(row.hasBorder),
            "pressColor": .string(ink == nil ? "" : Self.cardPressColor),
            "accessibilityLabel": .string(accessibilityLabel),
            "accessibilityValue": .string(accessibilityValue),
            "cardRadius": .double(Double(row.cardLayout?.cornerRadius ?? PeerInfoCardAppearance.cardLayout.cornerRadius)),
            "cardContinuous": .bool(row.cardLayout == PeerInfoCardAppearance.ownProfileCardLayout),
        ])
    }

    private func sectionTextRecord(_ row: PeerInfoSectionTextItem, index: Int, text: PeerInfoProfileRowText?,
                                   registrations: inout Set<String>, links: inout [Any]) -> Value {
        let textSize = row.layout?.size ?? .zero
        let font = row.source.length > 0 ? row.source.attribute(.font, at: 0, effectiveRange: nil) as? NSFont : nil
        let insets = row.viewType.innerInset
        let id = "info-text/\(index)/section"
        text?.reconcileSectionSelection(row, id: id)
        let targets = row.layout?.links.map { ($0.range, keyPrefix + "\(index):\($0.target)") }
        let spans: Value
        if let hosted = text?.infoSpans(id, source: row.source, shapedSource: row.shapedSource, layout: row.layout,
                                        width: row.textWidth, links: targets) {
            registrations.insert(id)
            links = row.linkValues
            spans = hosted
        } else {
            spans = .list(Self.spans(row.source, row: index, links: &links, includeFont: true, richText: index == verificationIndex, prefix: keyPrefix))
        }
        return .record([
            "id": .string(rowId(at: index)),
            "index": .int(index),
            "kind": .string(row.viewType == .textTopItem ? "header" : "footer"),
            "spans": spans,
            "tint": .string(Self.hex(Self.inlineStickerTextColor(row.source))),
            "hosted": .bool(true),
            "spoken": .string(TGUIKitAccessibility.spokenText(row.source)),
            "fontSize": .double(Double(font?.pointSize ?? 11.5)),
            "textX": .double(Double(insets.left)),
            "textY": .double(Double(row.inset.top + insets.top)),
            "textWidth": .double(Double(textSize.width)),
            "textHeight": .double(Double(textSize.height)),
            "height": .double(Double(row.height)),
            "codeHeaders": Self.codeHeaderRecords(row.codeHeaders),
        ])
    }

    private static func codeHeaderRecords(_ headers: [TextAndLabelItem.CodeHeader]) -> Value {
        .list(headers.enumerated().map { index, header in
            .record(["id": .int(index), "x": .double(header.frame.minX), "y": .double(header.frame.minY),
                     "width": .double(header.frame.width), "height": .double(header.frame.height)])
        })
    }

    private func warningRecord(_ row: UnofficialWarningItem, index: Int, colored: Bool, text: PeerInfoProfileRowText?) -> Value {
        let layout = row.caption(colored: colored)
        let insets = row.viewType.innerInset
        let iconFrame = layout.flatMap(UnofficialWarningItem.iconFrame)
        let fields: [String: Value] = [
            "id": .string(rowId(at: index)), "kind": "unofficialWarning",
            "height": .double(Double(row.height)),
            "spans": layout.flatMap { text?.warningSpans(row, layout: $0, colored: colored) } ?? .list([]),
            "textX": .double(Double(insets.left)), "textY": .double(Double(insets.top)),
            "textWidth": .double(Double(layout?.size.width ?? 0)), "textHeight": .double(Double(layout?.size.height ?? 0)),
            "icon": iconFrame.map { frame in .record([
                "image": .string(PeerInfoLoomRowsImages.warningName(row.iconColor)),
                "x": .double(Double(insets.left + frame.minX)),
                "y": .double(Double(insets.top + frame.minY)),
                "width": .double(Double(frame.width)),
                "height": .double(Double(frame.height)),
            ]) } ?? .null,
        ]
        return .record(fields)
    }

    func resizePersonalChannelMetadata(in record: Value, text: PeerInfoProfileRowText) -> Value? {
        guard let row = personalChannelRow else { return nil }
        return text.resizePersonalChannelMetadata(in: record, row: row, ink: appearance)
    }

    private func personalChannelRecord(_ row: PersonalChannelRowItem, index: Int, ink: PeerInfoCardAppearance?, text: PeerInfoProfileRowText) -> Value {
        let width = row.blockWidth
        let insets = row.viewType.innerInset
        let label = ink?.label ?? theme.colors.listGrayText
        let metadata = text.personalChannelRecords(header: row.headerTitle, subscribers: row.headerSubscribers, width: width,
                                                   insets: insets, color: label)

        let avatar = PersonalChannelRowItem.avatarFrame
        let titleX = PersonalChannelRowItem.titleOrigin.x
        let titleY = PersonalChannelRowItem.titleOrigin.y
        let captions = text.personalChannelCardText(row, ink: ink)
        let peer = row.peer._asPeer()
        let status = PremiumStatusControl.controlSize(peer, true, left: false).map { size -> Value in
            .record([
                "image": .string(PeerInfoLoomRowsImages.personalChannelStatus(row.peer.id)),
                "x": .double(Double(titleX + captions.titleSize.width + 2)), "y": .double(Double(titleY - 1)),
                "width": .double(Double(size.width)), "height": .double(Double(size.height)),
            ])
        }
        let cardHeight = row.height - row.inset.top - row.inset.bottom
        return .record([
            "id": .string(rowId(at: index)), "index": .int(index), "kind": "personalChannel",
            "height": .double(Double(row.height)), "cardY": .double(Double(row.inset.top)),
            "cardHeight": .double(Double(cardHeight)),
            "radius": .double(Double(row.cardLayout?.cornerRadius ?? PeerInfoCardAppearance.cardLayout.cornerRadius)),
            "background": .string(Self.hex(ink == nil ? theme.colors.background : .clear)),
            "pressColor": .string(ink == nil ? Self.hex(theme.colors.grayHighlight) : Self.cardPressColor),
            "header": metadata.header,
            "subscribers": metadata.subscribers,
            "avatar": .record([
                "image": .string(LoomPeerAvatars.name(row.peer.id)),
                "x": .double(Double(avatar.minX)), "y": .double(Double(avatar.minY)),
                "width": .double(Double(avatar.width)), "height": .double(Double(avatar.height)),
            ]),
            "title": captions.title,
            "status": status ?? .null,
            "preview": captions.preview,
            "date": captions.date,
            "loading": row.isLoading && row.message == nil ? .record([
                "textX": .double(72), "textY": .double(32), "textWidth": .double(200),
                "dateX": .double(Double(width - 11 - 50)), "dateY": .double(10), "dateWidth": .double(50),
                "height": .double(13),
            ]) : .null,
        ])
    }

    static func personalChannelPreviewSource(_ row: PersonalChannelRowItem, ink: PeerInfoCardAppearance?) -> NSAttributedString {
        let text = row.preview
        guard let ink else { return text }
        return ink.colorize(text, with: ink.label)
    }

    private func communityRecord(_ row: CommunityInfoRowItem, index: Int, text: PeerInfoProfileRowText, scale: CGFloat) -> Value {
        let insets = row.viewType.innerInset
        let avatarSize: CGFloat = 36
        let avatarY = round((row.height - avatarSize) / 2)
        let textX = insets.left + avatarSize + 10
        let textWidth = row.blockWidth - textX - insets.right - 30
        let fields = text.communityRecords(title: row.title, subtitle: row.subtitle, width: textWidth, height: row.height, x: textX, scale: scale)
        let arrow = theme.icons.generalNext.backingSize
        let stack = PeerInfoLoomRowsImages.communityStackSize
        let radius = Double(row.cardLayout?.cornerRadius ?? PeerInfoCardAppearance.cardLayout.cornerRadius)
        return .record([
            "id": .string(rowId(at: index)),
            "index": .int(index),
            "kind": .string("community"),
            "height": .double(Double(row.height)),
            "title": fields.title,
            "subtitle": fields.subtitle,
            "avatar": row.peer == nil ? .null : .record([
                "image": .string(LoomPeerAvatars.name(row.communityId)),
                "x": .double(Double(insets.left)), "y": .double(Double(avatarY)), "size": .double(Double(avatarSize)),
                "stackWidth": .double(Double(row.peer is TelegramCommunity ? avatarSize * stack.width : 0)),
                "stackHeight": .double(Double(row.peer is TelegramCommunity ? avatarSize * stack.height : 0)),
            ]),
            "next": .record([
                "image": .string(PeerInfoLoomRowsImages.communityNext),
                "x": .double(Double(row.blockWidth - insets.right - arrow.width)),
                "y": .double(Double(round((row.height - arrow.height) / 2))),
                "width": .double(Double(arrow.width)), "height": .double(Double(arrow.height)),
            ]),
            "border": .bool(row.hasBorder),
            "borderX": .double(Double(insets.left)),
            "borderWidth": .double(Double(max(0, row.blockWidth - insets.left - insets.right))),
            "topRadius": .double(row.cardCorners.contains(.topLeft) ? radius : 0),
            "bottomRadius": .double(row.cardCorners.contains(.bottomLeft) ? radius : 0),
            "cardRadius": .double(radius),
            "cardContinuous": .bool(row.cardLayout == PeerInfoCardAppearance.ownProfileCardLayout),
        ])
    }

    func rowId(at index: Int) -> String {
        if index == verificationIndex, let verificationId {
            return keyPrefix + "r\(verificationId)"
        }
        return keyPrefix + "r\(legacyActionIds.isEmpty ? index : legacyActionIds[index])"
    }

    private func actionRecord(_ row: PeerInfoRowItem, index: Int, ink: PeerInfoCardAppearance?, text: PeerInfoProfileRowText?,
                              registrations: inout Set<String>) -> Value {
        var noLinks: [Any] = []
        var title: Value = .list([])
        var top: CGFloat = 11
        var size = NSSize.zero
        var next: Value = .null
        var details: [String: Value] = [:]
        let height = rowHeight(row, index: index)
        if let row = row as? PeerInfoActionRowItem, let measured = actionTitles[index] {
            let insets = row.viewType.innerInset
            let titleID = "info-text/\(index)/action-title"
            if let spans = text?.infoSpans(titleID, source: measured.source, layout: measured.layout, width: measured.width) {
                title = spans
                registrations.insert(titleID)
            } else {
                title = .list(Self.spans(measured.source, row: index, links: &noLinks, includeFont: !legacyActionIds.isEmpty))
            }
            size = measured.layout?.size ?? .zero
            let agent = row as? AgentIconRowItem
            var titleX = insets.left
            if !legacyActionIds.isEmpty, let icon = row.icon {
                titleX += icon.systemSize.width + 10
            }
            if agent?.hostedVendorText != nil {
                top = 5
            } else if case let .modern(_, insets) = row.viewType {
                top = insets.top - 1
            }
            switch row.type {
            case .next, .nextContext, .nextImage:
                let color = row.customTheme?.grayTextColor ?? theme.colors.grayText
                let arrowSize = theme.icons.generalNext.backingSize
                next = .record([
                    "image": .string("next"),
                    "x": .double(Double(row.blockWidth - insets.right - arrowSize.width)),
                    "y": .double(Double(round((height - arrowSize.height) / 2) - 1)),
                    "width": .double(Double(arrowSize.width)), "height": .double(Double(arrowSize.height)),
                ])
                if case let .nextContext(value) = row.type, !value.isEmpty {
                    let width = max(1, row.blockWidth - size.width - insets.right - row.inset.left - 10)
                    let font = NSFont.normal(.title)
                    let source = NSAttributedString.initialize(string: value, color: color, font: font)
                    if let layout = TextSystem.shapeAttributedText(source, maxWidth: width, alignment: .natural, lineLimit: 1) {
                        let x = row.blockWidth - insets.right - arrowSize.width - 6 - layout.size.width
                        let y = round((height - layout.size.height) / 2) - 1
                        var value: LoomRecord = [
                            "text": .string(source.string), "size": .double(font.pointSize), "color": .string(Self.hex(color)),
                            "x": .double(x), "y": .double(y), "width": .double(layout.size.width), "height": .double(layout.size.height),
                        ]
                        let valueID = "info-text/\(index)/action-value"
                        if let spans = text?.infoSpans(valueID, source: source, layout: layout, width: width) {
                            value["spans"] = spans
                            registrations.insert(valueID)
                        }
                        let background = row.customTheme?.backgroundColor ?? theme.colors.background
                        if x < titleX + size.width, background.alphaComponent > 0 {
                            value["background"] = .string(PeerInfoActionText.valueBackgroundName(background))
                        }
                        details["value"] = .record(value)
                    }
                }
                if case let .nextImage(image) = row.type, let name = valueImageNames[index] {
                    let imageSize = image.backingSize
                    let lift: CGFloat = name.hasPrefix(PeerInfoLoomRowsImages.secretKeyPrefix) ? 1 : 2
                    details["valueImage"] = .record([
                        "image": .string(name),
                        "x": .double(Double(row.blockWidth - insets.right - arrowSize.width - 6 - imageSize.width)),
                        "y": .double(Double(round((height - imageSize.height) / 2) - lift)),
                        "width": .double(Double(imageSize.width)), "height": .double(Double(imageSize.height)),
                    ])
                }
            case let .selectable(on):
                let check: CGImage? = generateCheckSelected(foregroundColor: row.customTheme?.accentColor ?? theme.colors.accent, backgroundColor: row.customTheme?.underSelectedColor ?? theme.colors.underSelectedColor)
                let checkSize = check?.backingSize ?? .zero
                details["check"] = .record([
                    "on": .bool(on),
                    "x": .double(Double(row.blockWidth - insets.right - checkSize.width)),
                    "y": .double(Double(round((height - checkSize.height) / 2) - 1)),
                    "width": .double(Double(checkSize.width)), "height": .double(Double(checkSize.height)),
                ])
                details["accessibilityRole"] = .string("radioButton")
                details["accessibilityValue"] = .bool(on)
            case .loading:
                details["loading"] = .record([
                    "x": .double(Double(row.blockWidth - insets.right - 20)),
                    "y": .double(Double(round((height - 20) / 2) - 1)),
                    "color": .string(Self.hex(row.customTheme?.secondaryColor ?? theme.colors.grayIcon)),
                ])
            case let .switchable(on):
                details["permissionSwitch"] = .record([
                    "on": .bool(on),
                    "x": .double(Double(row.blockWidth - insets.right - SwitchView.preferredSize.width)),
                    "y": .double(Double(round((height - SwitchView.preferredSize.height) / 2) - 1)),
                ])
            default:
                break
            }
            if !legacyActionIds.isEmpty {
                if let icon = row.icon {
                    let iconSize = icon.systemSize
                    details["leadingIcon"] = .record([
                        "image": .string(agent.map(PeerInfoLoomRowsImages.agentIconName) ?? PeerInfoLoomRowsImages.actionName(legacyActionIds[index]) + (ink == nil ? PeerInfoLoomRowsImages.rasterMarker : "")),
                        "x": .double(Double(insets.left)),
                        "y": .double(Double(round((height - iconSize.height) / 2))),
                        "width": .double(Double(iconSize.width)), "height": .double(Double(iconSize.height)),
                    ])
                }
                details["titleX"] = .double(Double(titleX))
                if let agent, let source = agent.hostedVendorText {
                    if let help = agent.accessibilityHelp { details["accessibilityHelp"] = .string(help) }
                    let id = "info-text/\(index)/agent-vendor"
                    if let layout = agent.hostedVendorLayout, let width = agent.hostedVendorWidth {
                        let spans: Value
                        if let hosted = text?.infoSpans(id, source: source, layout: layout, width: width) {
                            registrations.insert(id)
                            spans = hosted
                        } else {
                            spans = .list(Self.spans(source, row: index, links: &noLinks, includeFont: true))
                        }
                        details["subtitle"] = .record([
                            "spans": spans, "x": .double(titleX), "y": .double(height - layout.size.height - 5),
                            "width": .double(layout.size.width), "height": .double(layout.size.height),
                        ])
                    }
                }
                details["borderWidth"] = .double(Double(max(0, row.blockWidth - titleX - insets.right)))
                let radius = Double(row.cardLayout?.cornerRadius ?? PeerInfoCardAppearance.cardLayout.cornerRadius)
                details["topRadius"] = .double(row.cardCorners.contains(.topLeft) ? radius : 0)
                details["bottomRadius"] = .double(row.cardCorners.contains(.bottomLeft) ? radius : 0)
            }
        }
        let border: Bool
        if case let .modern(position, _) = row.viewType {
            border = position.border
        } else {
            border = false
        }
        return .record([
            "id": .string(rowId(at: index)),
            "index": .int(index),
            "kind": .string("action"),
            "title": title,
            "titleY": .double(Double(top)),
            "titleW": .double(Double(size.width)),
            "titleH": .double(Double(size.height)),
            "next": next,
            "pressColor": .string(!row.enabled ? "" : ink != nil && row is PeerInfoActionRowItem ? Self.cardPressColor : "highlight"),
            "height": .double(Double(height)),
            "border": .bool(border),
            "cardRadius": .double(Double(row.cardLayout?.cornerRadius ?? PeerInfoCardAppearance.cardLayout.cornerRadius)),
            "cardContinuous": .bool(row.cardLayout == PeerInfoCardAppearance.ownProfileCardLayout),
        ].merging(details) { _, detail in detail })
    }

    static func spans(_ string: NSAttributedString, row: Int, links: inout [Any], includeFont: Bool = false, richText: Bool = false, prefix: String = "") -> [Value] {
        var out: [Value] = []
        let text = string.string as NSString
        string.enumerateAttributes(in: NSRange(location: 0, length: string.length), options: []) { attributes, range, _ in
            var span: [String: Value] = ["text": .string(text.substring(with: range))]
            if let color = attributes[.foregroundColor] as? NSColor {
                span["color"] = .string(hex(color))
            }
            if richText {
                span.merge(richTextAttributes(attributes)) { _, value in value }
            } else if includeFont, let font = attributes[.font] as? NSFont {
                span["size"] = .double(Double(font.pointSize))
                if font.fontDescriptor.symbolicTraits.contains(.bold) {
                    span["weight"] = .string("bold")
                }
            }
            if let link = (richText ? attributes[TextInputAttributes.formattedDate] : nil) ?? attributes[.link] {
                span["link"] = .string(prefix + "\(row):\(links.count)")
                links.append(link)
            }
            out.append(.record(span))
        }
        return out
    }

    private static func richTextAttributes(_ attributes: [NSAttributedString.Key: Any]) -> [String: Value] {
        var span: [String: Value] = [:]
        if let font = attributes[.font] as? NSFont {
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
            if attributes[TextInputAttributes.monospace] != nil { span["code"] = .bool(true) }
        }
        if (attributes[.strikethroughStyle] as? NSNumber)?.boolValue == true { span["strike"] = .bool(true) }
        if (attributes[.underlineStyle] as? NSNumber)?.boolValue == true { span["underline"] = .bool(true) }
        if (attributes[TextInputAttributes.spoiler] as? NSNumber)?.boolValue == true { span["spoiler"] = .bool(true) }
        if let sticker = attributes[TextInputAttributes.embedded], let id = InlineStickerItem.loomEmojiId(sticker) {
            span["emoji"] = .string(id)
        }
        if let quote = attributes[TextInputAttributes.quote] as? TextViewBlockQuoteData, !quote.isCode {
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

    static func inlineStickerTextColor(_ text: NSAttributedString) -> NSColor {
        guard text.length > 0 else { return theme.colors.text }
        return text.attribute(.foregroundColor, at: text.length - 1, effectiveRange: nil) as? NSColor ?? theme.colors.text
    }

    private static let hexCache = Atomic<[NSColor: String]>(value: [:])

    static let cardPressColor = "#ffffff1a"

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
