import Foundation
import TelegramCore
import Postbox

#if DEBUG
private func unsupportedBlockInstantPage() -> InstantPage {
    let missingDocumentId = MediaId(namespace: Namespaces.Media.CloudFile, id: Int64.max - 1)
    return InstantPage(
        blocks: [
            .header(.plain("Artemis II Crew")),
            .paragraph(.concat([
                .bold(.plain("Artemis II")),
                .plain(" will carry a crew of four astronauts representing "),
                .bold(.plain("NASA")),
                .plain(" and its international partners.")
            ])),
            .subheader(.plain("Crew Highlights")),
            .unsupported,
            .paragraph(.plain("The next attachment deliberately has no matching document.")),
            .document(
                id: missingDocumentId,
                caption: InstantPageCaption(
                    text: .plain("This caption must remain visible below the unsupported band."),
                    credit: .empty
                )
            ),
            .list(items: [
                .text(.plain("4 astronauts on board"), nil, nil),
                .text(.concat([
                    .plain("Includes "),
                    .url(text: .plain("NASA"), url: "https://t.me/telegram", webpageId: nil),
                    .plain(" and "),
                    .url(text: .plain("CSA"), url: "https://t.me/telegram", webpageId: nil),
                    .plain(" members")
                ]), nil, nil),
                .text(.plain("First woman and first person of color"), nil, nil)
            ], ordered: false),
            .paragraph(.plain("Crew roles and assignments are subject to mission requirements."))
        ],
        media: [:],
        isComplete: true,
        rtl: false,
        url: "",
        views: nil
    )
}

extension TelegramEngine {
    func insertChatSample(peerId: PeerId, threadId: Int64?, resolved: Bool) {
        let page = resolved ? resolvedFileSample() : unsupportedBlockInstantPage()
        let timestamp = Int32(Date().timeIntervalSince1970)
        let messages = (0 ..< (resolved ? 1 : 2)).map { (offset: Int) -> StoreMessage in
            StoreMessage(peerId: peerId, namespace: Namespaces.Message.Local, customStableId: nil,
                         globallyUniqueId: nil, groupingKey: nil, threadId: threadId, timestamp: timestamp + Int32(offset),
                         flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: peerId, text: "",
                         attributes: (offset == 0 ? [RichTextMessageAttribute(instantPage: page, fullInstantPage: nil)] : []) as [MessageAttribute],
                         media: (offset == 0 ? [] : [TelegramMediaUnsupported()]) as [Media])
        }
        _ = account.postbox.transaction { transaction -> Void in
            _ = transaction.addMessages(messages, location: .UpperHistoryBlock)
        }.start()
    }

    private func resolvedFileSample() -> InstantPage {
        let data = Data("This file is stored locally for the resolved rich-message document fixture.\n".utf8)
        let localId = Int64.random(in: Int64.min ... Int64.max)
        let resource = LocalFileMediaResource(fileId: localId, size: Int64(data.count))
        let mediaId = MediaId(namespace: Namespaces.Media.LocalFile, id: localId)
        let file = TelegramMediaFile(
            fileId: mediaId,
            partialReference: nil,
            resource: resource,
            previewRepresentations: [],
            videoThumbnails: [],
            immediateThumbnailData: nil,
            mimeType: "text/plain",
            size: Int64(data.count),
            attributes: [.FileName(fileName: "rich-message-sample.txt")],
            alternativeRepresentations: []
        )
        account.postbox.mediaBox.storeResourceData(resource.id, data: data, synchronous: true)
        return InstantPage(
            blocks: [
                .paragraph(.plain("Below this text is a resolved file.")),
                .document(
                    id: mediaId,
                    caption: InstantPageCaption(
                        text: .plain("This file resolves from InstantPage.media and renders normally."),
                        credit: .empty
                    )
                ),
                .paragraph(.plain("Above this text is the resolved file."))
            ],
            media: [mediaId: EngineMedia(file)],
            isComplete: true,
            rtl: false,
            url: "",
            views: nil
        )
    }
}
#endif
