#if DEBUG || LOOM_BENCH
import Cocoa
import Postbox
import TelegramCore
import TelegramMediaResources

enum ChatLoomDrawnRTLCorpus {
    enum Piece {
        case text(String)
        case bold(String)
        case mention(String)
        case quote(String)
        case emoji(String, Int64)
        case link(String, String)
    }

    enum Kind {
        case video(PixelDimensions, Double)
        case photo(PixelDimensions)
        case text
    }

    static let families: ChatLoomBubbleFamilies = [.visual, .captions, .links, .entities, .richText, .headers, .avatars, .status, .reactions, .groups]

    static let forwardSource = TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(7_770_840)), accessHash: nil, firstName: "ربات هوشمند اطلس", lastName: nil, username: "AtlasSmartBot", phone: nil, photo: [], botInfo: BotUserInfo(flags: [], inlinePlaceholder: nil), restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [TelegramPeerUsername(flags: [.isEditable, .isActive], username: "AtlasSmartBot")], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)

    static func kind(_ i: Int32) -> Kind {
        switch ChatBubbleCorpus.position(i) {
        case 0: return .video(PixelDimensions(width: 720, height: 960), 22)
        case 1: return .video(PixelDimensions(width: 1920, height: 1080), 59)
        case 2: return .photo(PixelDimensions(width: 1080, height: 1170))
        case 3, 10: return .text
        case 4: return .video(PixelDimensions(width: 1080, height: 1080), 16)
        case 5: return .photo(PixelDimensions(width: 1280, height: 1099))
        case 6: return .photo(PixelDimensions(width: 1280, height: 1126))
        case 7: return .photo(PixelDimensions(width: 1280, height: 1121))
        case 8: return .photo(PixelDimensions(width: 1058, height: 1280))
        case 9: return .photo(PixelDimensions(width: 1280, height: 1280))
        default: return .video(PixelDimensions(width: 360, height: 480), 22)
        }
    }

    static func groupingKey(_ i: Int32) -> Int64? {
        [5, 6, 7].contains(ChatBubbleCorpus.position(i)) ? ChatLoomDrawnVisualCorpus.albumBase + 500_000 + Int64((i - 1) / ChatBubbleCorpus.cycle) : nil
    }

    static func replyTarget(_ i: Int32) -> Int32? {
        switch ChatBubbleCorpus.position(i) {
        case 5, 6, 7: return i > 4 ? i - (ChatBubbleCorpus.position(i) - 3) : nil
        case 8: return i > 4 ? i - 4 : nil
        default: return nil
        }
    }

    static func isForwarded(_ i: Int32) -> Bool {
        ChatBubbleCorpus.position(i) == 9
    }

    static func forwardInfo(_ i: Int32) -> MessageForwardInfo? {
        guard isForwarded(i) else { return nil }
        return MessageForwardInfo(author: forwardSource, source: nil, sourceMessageId: nil, date: ChatBubbleCorpus.timestamp(i) - 3_600, authorSignature: nil, psaType: nil, flags: [])
    }

    static func pieces(_ i: Int32) -> [Piece] {
        let p = ChatBubbleCorpus.position(i)
        let run = Int((i - 1) / ChatBubbleCorpus.cycle)
        if [6, 7].contains(p) { return [] }
        if run > 0 {
            return variants[(Int(p) + (run - 1) * 5) % variants.count]
        }
        switch p {
        case 0: return videoPortrait
        case 1: return videoLong
        case 2: return photoSignature
        case 3: return textBullets
        case 4: return videoQuote
        case 5: return albumReply
        case 8: return photoReplyQuote
        case 9: return forwardedEmoji
        case 10: return textBold
        default: return videoLongCaption
        }
    }

    static func build(_ pieces: [Piece]) -> (text: String, entities: [MessageTextEntity]) {
        var text = ""
        var entities: [MessageTextEntity] = []
        for piece in pieces {
            let value: String
            let type: MessageTextEntityType?
            switch piece {
            case let .text(string): value = string; type = nil
            case let .bold(string): value = string; type = .Bold
            case let .mention(string): value = string; type = .Mention
            case let .quote(string): value = string; type = .BlockQuote(isCollapsed: false)
            case let .emoji(string, fileId): value = string; type = .CustomEmoji(stickerPack: nil, fileId: fileId)
            case let .link(string, url): value = string; type = .TextUrl(url: url)
            }
            let start = (text as NSString).length
            text += value
            if let type {
                entities.append(MessageTextEntity(range: start ..< (text as NSString).length, type: type))
            }
        }
        return (text, entities)
    }

    static func text(_ i: Int32) -> String {
        build(pieces(i)).text
    }

    static func entities(_ i: Int32) -> [MessageTextEntity] {
        build(pieces(i)).entities
    }

    static func attributes(_ i: Int32) -> [MessageAttribute] {
        let p = ChatBubbleCorpus.position(i)
        var attributes: [MessageAttribute] = [ViewCountMessageAttribute(count: Int(29_100 - i * 173)), ForwardCountMessageAttribute(count: Int(40 + i))]
        if p == 5 || ![6, 7].contains(p) {
            let counts: [Int32] = p % 2 == 0 ? [612, 184, 34, 33, 24] : [620, 73, 37, 16, 3]
            let emoji = ["👍", "❤", "🔥", "😁", "🎉"]
            let reactions = zip(emoji, counts).map { MessageReaction(value: .builtin($0.0), count: $0.1, chosenOrder: nil) }
            attributes.append(ReactionsMessageAttribute(canViewList: false, isTags: false, reactions: reactions, recentPeers: [], topPeers: []))
        }
        return attributes
    }

    static func media(_ i: Int32) -> [Media] {
        switch kind(i) {
        case .text:
            return []
        case let .photo(size):
            let id = resourceId(i)
            let representation = TelegramMediaImageRepresentation(dimensions: size, resource: LocalFileMediaResource(fileId: id), progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
            return [TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: id), representations: [representation], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])]
        case let .video(size, duration):
            let id = resourceId(i)
            let thumbnail = TelegramMediaImageRepresentation(dimensions: size, resource: LocalFileMediaResource(fileId: id + 1), progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
            let attributes: [TelegramMediaFileAttribute] = [.Video(duration: duration, size: size, flags: [.supportsStreaming], preloadSize: nil, coverTime: nil, videoCodec: "h264"), .FileName(fileName: "post\(i).mp4")]
            return [TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: id),
                                      previewRepresentations: [thumbnail], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4",
                                      size: 4_800_000, attributes: attributes, alternativeRepresentations: [])]
        }
    }

    private static func resourceId(_ i: Int32) -> Int64 {
        ChatLoomDrawnVisualCorpus.resourceBase + 9_000_000 + Int64(i) * 16
    }

    static let variants: [[Piece]] = [
        [.text("هذا الفيديو يفاجئك أكثر في كل لحظة؛ فتاة عمرها ٢٨ عاماً تلد طفلها العاشر، تزوجت في الرابعة عشرة وطولها ١٤٧ سم ووزنها ٤٠ كيلو فقط!\n\n\n"), .mention("@Aalijnab")],
        [.text("הסרטון הזה מפתיע אותך יותר בכל רגע; בחורה בת 28 יולדת את ילדה העשירי, התחתנה בגיל 14 וגובהה 147 ס״מ בלבד!\n\n\n"), .mention("@Aalijnab")],
        [.text("درکنار اخبار جنگ و محاصره و قیمت دلار، بالاخره یه خبر خوب.")],
        [.text("درکنار اخبار جنگ و محاصره و قیمت دلار، بالاخره یه خبر خوب.\n\n🔥🔥🔥")],
        [.text("نفتالی بنت با تشکیل دولتِ اقلیت با حمایت احزاب عرب مخالفت کرده.\n\u{200C}\nTHE TIMES OF ISRAEL")],
        [.text("دکتر سلیمی؛اورولوژیست:\n"), .quote("پس انقدر طولش ندید قضیه رو.")],
        [.text("Breaking news from Tehran tonight\nخبر فوری از تهران")],
        [.text("فرق چای با قهوه :)")],
        [.bold("عاجل:"), .text(" الولايات المتحدة توسع التحذير الأمني ليشمل السعودية والبحرين\u{200F}\n\n"), .quote("وزارة الخارجية الأمريكية تحذر مواطنيها من تهديدات أمنية متزايدة"), .text("\n\n"), .mention("@Aalijnab")],
        [.text("עדכון: "), .link("פרטים נוספים בערוץ", "https://t.me/telegram"), .text("\n🔻🔻")],
        [.text("یه بطری مشروب ۱۰ میلیونی تو ماشینت میتونه ماشین چندمیلیاردیت رو به نفع دولت مصادره کنه..\n\n\n"), .mention("@Aalijnab")],
        [.emoji("📉", 5_246_762_912_428_603_768), .emoji("📈", 5_244_837_092_042_750_681), .text(" اطلس آربیتراژ\n"), .bold("• ساده: ۳۰ روزه، سود کل ۳۳٪ تا ۵۵.۵٪")]
    ]

    static let videoPortrait: [Piece] = [.text("این ویدیو هرلحظه بیشتر سورپرایزت می\u{200C} کنه؛ دختر ۲۸ ساله رفته بچه ۱۰ ام خودشو بدنیا بیاره، از ۱۴ سالگی ازدواج کرده و قدش\n ۱۴۷عه و کلا ۴۰ کیلو وزن داره!\n\n\n"), .mention("@Aalijnab")]
    static let videoLong: [Piece] = [.bold("شبکه خانگی زیر ضربه صداوسیما|\u{A0}ماجرای یک ویدئوی عجیب تخریبی"), .text("\n"), .bold("\u{A0}"), .text("\n🔻مدتی است صداوسیما فشار بر پلتفرم\u{200C}ها را افزایش داده. بعد از گزارش تلویزیون و اطلاق عنوان عجیب «ناپاک» به محصولات خانگی، حالا یک ویدئو در رسانه\u{200C}های همسو منتشر شده. کلیدواژه آنها «ترویج خیانت» و «شرب خمر» و... است. اصل واقعیت اما این نیست و با بریده\u{200C}های سریال\u{200C}ها و بدون در نظر گرفتن کلیت آثار نتیجه\u{200C}ای غیرمنصفانه گرفته\u{200C}اند.\n\u{A0}\n🔻بیشتر سریال\u{200C}ها بازتاب سبک زندگی گذشته هستند و خیلی از آنها اشاره به شخصیت منفی داستان دارند. دیدن «کوری» و «کلاغ» نشانه\u{200C}ای مهم از موضع نادرست سازندگان ویدئو است. عجبا که هم\u{200C}پیمانان صداوسیما برای زدن پلتفرم\u{200C}ها حتی علیه یک نهاد حاکمیتی موضع گرفته\u{200C}اند.\n\u{A0}\n🔻امروز سایت عصر ایران خبر از توقیف طولانی و نامعلوم سریال «یل» به همراه توقیف سریال «گنگستر» و «مردگی» داد و از احتمال توقیف «فان ابوطالب» و عدم پخش «صحنه» گفت. چنین اتفاقی در شرایطی رخ می\u{200C}دهد که دلخوشی مردم در روزهای سخت به پلتفرم\u{200C}ها است./ سینما120\n\n"), .mention("@Aalijnab")]
    static let photoSignature: [Piece] = [.text("درکنار اخبار جنگ و محاصره و قیمت دلار، بالاخره یه خبر خوب.\n\n\njamali\n"), .mention("@Aalijnab")]
    static let textBullets: [Piece] = [.text("اعلام ناگهانی محدودیت معاملات تتر\n\n🔹دقایقی پیش تعدادی از صرافی\u{200C}های رمزارزی اعلام کردند که معاملات بازار تتر-تومان امشب ۱۱ آذر\u{200C} از ساعت ۲۲:۰۰ تا ساعت ۱۱:۳۰ صبح فردا به\u{200C}صورت موقت متوقف خواهد شد.\n\n🔸این درحالی است که پیش از این، محدودیت معاملات این بازار از ساعت ۲۳:۳۰ آغاز می\u{200C}شد و تا ساعت ۱۱:۳۰ روز بعد ادامه داشت.\n\n🔸صرافی\u{200C}ها اعلام کرده\u{200C}اند که این تغییر صرفاً برای امشب اعمال می\u{200C}شود، اما جزئیاتی دربارهٔ علت جلو افتادن زمان آغاز محدودیت\u{200C} ها ارائه نکرده\u{200C}اند.\n\n\n"), .mention("@Aalijnab")]
    static let videoQuote: [Piece] = [.text("این مرد ۴۶ ساله ترکیه\u{200C}ای"), .emoji("🇹🇷", 5226948110873278599), .text(" داشت برف های حیاط مدرسه رو پارو میکرد که به خاطر فعالیت بدنی در سرما و شوک به بدن ایست قلبی کرد و فوت کرد.\n"), .quote("توی سرما هوا به هیچ\u{200C} عنوان فعالیت شدید بدنی انجام ندید."), .text("\n\n"), .mention("@Aalijnab")]
    static let albumReply: [Piece] = [.text("آمریکا هشدار امنیتی را علاوه بر کویت، به عربستان و بحرین نیز گسترش داد\n\n🔹وزارت\u{200C}خارجه آمریکا با صدور بیانیه\u{200C}هایی به شهروندان خود در عربستان و بحرین درباره افزایش تهدیدهای امنیتی و احتمال حمله به منافع آمریکا هشدار داد.\u{200F}\n\n"), .mention("@Aalijnab")]
    static let photoReplyQuote: [Piece] = [.text("🔴نخست\u{200C} وزیری اسرائیل دوباره داستان شد؛\n\nنفتالی بنت که قرار بود به \"گادی آیزنکوت\" واسه تشکیل دولت جدید و کنار زدن نتانیاهو کمک کنه، حالا با تشکیل دولتِ اقلیت با حمایت احزاب عرب مخالفت کرده و شرط گذاشته که حزب یهودیان فوق\u{200C}ارتدوکس هم باید وارد دولت بشه.\n"), .quote("این در حالیه که مذاکرات با این حزب هم به بن\u{200C}بست خورده چون نفتالی بنت میگه حزب ما همچنان باید از سربازی معاف بمونه ولی آیزنکوت میگه سیکتیر همه باید سربازی برن...\n"), .text("\n\u{200C}\nTHE TIMES OF ISRAEL\n"), .mention("@Aalijnab")]
    static let forwardedEmoji: [Piece] = [.emoji("📉", 5246762912428603768), .emoji("📈", 5244837092042750681), .text(" اطلس آربیتراژ ، پر درآمد ترین پلتفرم سرمایه گذاری آنلاین بر بستر آربیتراژ رمز ارز در ایران  \n\n"), .emoji("✅", 5328308660454050831), .text("  برداشت سود روزانه اتوماتیک  \n\n"), .bold("• ساده: ۳۰ روزه، سود کل ۳۳٪ تا ۵۵.۵٪"), .text("\n"), .bold("• نقره\u{200C}ای: ۶۰ روزه، سود کل ۷۸٪ تا ۱۲۴.۶٪"), .text("\n"), .bold("• طلایی: ۹۰ روزه، سود کل ۱۷۱٪ تا ۲۱۷.۵٪ "), .text("\n"), .bold("• پلاتینیوم: ۱۲۰ روزه، سود کل ۲۴۶٪ تا ۳۰۳.۳٪"), .text("\n\n"), .emoji("🚀", 5188481279963715781), .text(" مشاهده عملکرد اطلس:\n"), .mention("@AtlasSmartBot"), .text("\n"), .link("اطلاعات بیشتر در کانال تلگرام", "https://t.me/+5zOLoZVeUm0zMmU8")]
    static let textBold: [Piece] = [.text("🔴 پنج دانشگاه برتر آمریکا، رسما پذیرش متقاضیان ساکن ایران رو متوقف کردن؛\n\nدانشگاه\u{200C} های \""), .bold("پرینستون، ییل، کلمبیا، براون و پنسیلوانیا"), .text("\"، تو اطلاعیه\u{200C}هایی جداگونه و رسمی، به تازگی اعلام کردن که دیگه درخواست دانشجوهای ایرانی رو نمیتونن قبول کنن.\n\n\n"), .mention("@Aalijnab")]
    static let videoLongCaption: [Piece] = [.text("«بچه روزی شو با خودش نمیاره» \n\nحتی برای به سرپرستی گرفتن یک کودک، قانون شرایطی در نظر گرفته:\n\n• سلامت جسمی و روانی\n• نداشتن اعتیاد و سوءپیشینه مؤثر\n• صلاحیت اخلاقی و توانایی تربیت کودک\n• تمکن مالی برای تأمین تغذیه، پوشاک، مسکن، درمان و تحصیل\n\nحالا چطور برای به دنیا آوردن یک انسان، گاهی حتی به ابتدایی\u{200C}ترین نیازهاش فکر نمی\u{200C}کنیم؟\n\nکودکی که با آب\u{200C}قند بزرگ می\u{200C}شه چون خانواده توان خرید شیرخشک نداره، چه گناهی کرده؟(از آب قند و سوتغذیه شروع میشه و گاهی به ازدواج اجباری به دلیل نداشتن توان مالی برا بزرگ کردن فرزندشون هم میرسه)\n\nبچه\u{200C}دار شدن فقط به دنیا آوردن یک انسان نیست؛ پذیرفتن مسئولیت تمام نیازهای اونه.\n\nهیچ\u{200C}کودکی نباید تاوان ناتوانی پدر مادر در تأمین نیازهای اولیه\u{200C}اش رو بده...\n\ndrzahra\n"), .mention("@Aalijnab")]
}
#endif
