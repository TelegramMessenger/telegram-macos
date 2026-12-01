import Foundation
import ImageIO
import UniformTypeIdentifiers

public struct ReviewCard {
    public struct Action: Equatable {
        public let label: String
        public let message: String

        public init(label: String, message: String) {
            self.label = label
            self.message = message
        }
    }

    public static let defaultActions = [Action(label: CoreL10n.tr("review.action.send"), message: "Send it"), Action(label: CoreL10n.diagnostic("Try again"), message: "Try again"), Action(label: CoreL10n.tr("review.action.more"), message: "Show more options")]
    public static let maxActions = 4
    static let askLimit = 64

    public var title: String
    public var to: String
    public var text: String
    public var note: String
    public var image: Data?
    public var fileName: String
    public var fileSize: Int
    public var actions: [Action]

    public init(title: String = "", to: String = "", text: String = "", note: String = "", image: Data? = nil, fileName: String = "", fileSize: Int = 0, actions: [Action] = []) {
        self.title = title
        self.to = to
        self.text = text
        self.note = note
        self.image = image
        self.fileName = fileName
        self.fileSize = fileSize
        self.actions = actions
    }

    public static func ask(_ message: String) -> String {
        var value = message.trimmingCharacters(in: .whitespacesAndNewlines)
        while value.hasPrefix("/") {
            value.removeFirst()
        }
        while ("ask:" + value).utf8.count > askLimit {
            value.removeLast()
        }
        return value.isEmpty ? "Send it" : value
    }

    public var html: String {
        let shown = Array((actions.isEmpty ? ReviewCard.defaultActions : actions).prefix(ReviewCard.maxActions))
        var head = "<div class=\"head\"><div class=\"badge\">\(ReviewCard.eye)</div><div class=\"heading\"><div class=\"title\">\(escape(title.isEmpty ? CoreL10n.tr("review.readyToSend") : title))</div>"
        if !to.isEmpty {
            head += "<div class=\"to\">\(ReviewCard.arrow)<span>\(escape(to))</span></div>"
        }
        head += "</div></div>"
        var body = ""
        if !text.isEmpty {
            body += "<div class=\"text\" dir=\"auto\">\(escape(text).replacingOccurrences(of: "\n", with: "<br>"))</div>"
        }
        if !fileName.isEmpty {
            let ext = String((fileName as NSString).pathExtension.prefix(4)).uppercased()
            body += "<div class=\"file\"><div class=\"icon\">\(escape(ext.isEmpty ? CoreL10n.tr("review.file") : ext))</div><div class=\"meta\"><div class=\"name\">\(escape(fileName))</div><div class=\"size\">\(ReviewCard.sizeText(fileSize))</div></div></div>"
        }
        if !note.isEmpty {
            body += "<div class=\"note\">\(escape(note))</div>"
        }
        let primary = shown.first.map { "<button class=\"primary\" data-ask=\"\(escape(ReviewCard.ask($0.message)))\">\(ReviewCard.plane)<span>\(escape($0.label))</span></button>" } ?? ""
        let rest = shown.dropFirst().enumerated().map { index, action in
            "<button class=\"secondary\" data-ask=\"\(escape(ReviewCard.ask(action.message)))\">\(index == 0 ? ReviewCard.retry : ReviewCard.more)<span>\(escape(action.label))</span></button>"
        }.joined()
        let buttons = primary + (rest.isEmpty ? "" : "<div class=\"row\">\(rest)</div>")
        let fixed = ReviewCard.page.utf8.count + head.utf8.count + body.utf8.count + buttons.utf8.count + 200
        let picture = image.flatMap { ReviewCard.thumbnail($0, budget: (GuestWidgets.maxHTMLBytes - fixed - 1_500) * 3 / 4) }.map { "<div class=\"pic\"><img src=\"data:image/jpeg;base64,\($0.base64EncodedString())\" alt=\"\"></div>" } ?? ""
        return ReviewCard.page.replacingOccurrences(of: "{{DIRECTION}}", with: CoreL10n.isRightToLeft ? "rtl" : "ltr").replacingOccurrences(of: "{{HEAD}}", with: head).replacingOccurrences(of: "{{PICTURE}}", with: picture).replacingOccurrences(of: "{{BODY}}", with: body).replacingOccurrences(of: "{{BUTTONS}}", with: buttons)
    }

    static func thumbnail(_ data: Data, budget: Int, limit: Int = MediaAnalyzer.pixelLimit) -> Data? {
        guard budget > 4_000, let size = MediaAnalyzer.pixelSize(data: data), Double(size.width) * Double(size.height) <= Double(limit), let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            return nil
        }
        for side in [1_100, 820, 600, 440] {
            let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: side]
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
                return nil
            }
            for quality in [0.82, 0.68, 0.54] {
                let out = NSMutableData()
                guard let destination = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else {
                    return nil
                }
                CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
                if CGImageDestinationFinalize(destination), out.length <= budget {
                    return out as Data
                }
            }
        }
        return nil
    }

    static func sizeText(_ bytes: Int) -> String {
        guard bytes > 0 else {
            return ""
        }
        return ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    private func escape(_ value: String) -> String {
        return value.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    static let eye = "<svg viewBox=\"0 0 24 24\" width=\"16\" height=\"16\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"2\" stroke-linecap=\"round\" stroke-linejoin=\"round\"><path d=\"M2 12s3.6-7 10-7 10 7 10 7-3.6 7-10 7S2 12 2 12z\"/><circle cx=\"12\" cy=\"12\" r=\"3\"/></svg>"
    static let arrow = "<svg viewBox=\"0 0 24 24\" width=\"12\" height=\"12\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"2.4\" stroke-linecap=\"round\" stroke-linejoin=\"round\"><path d=\"M5 12h14M13 6l6 6-6 6\"/></svg>"
    static let plane = "<svg viewBox=\"0 0 24 24\" width=\"17\" height=\"17\" fill=\"currentColor\"><path d=\"M3.4 20.4 21 12 3.4 3.6 3.3 10l12.4 2-12.4 2z\"/></svg>"
    static let retry = "<svg viewBox=\"0 0 24 24\" width=\"15\" height=\"15\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"2.2\" stroke-linecap=\"round\" stroke-linejoin=\"round\"><path d=\"M20 11a8 8 0 1 0-2.3 5.7\"/><path d=\"M20 4v7h-7\"/></svg>"
    static let more = "<svg viewBox=\"0 0 24 24\" width=\"15\" height=\"15\" fill=\"currentColor\"><circle cx=\"5\" cy=\"12\" r=\"2\"/><circle cx=\"12\" cy=\"12\" r=\"2\"/><circle cx=\"19\" cy=\"12\" r=\"2\"/></svg>"

    static let page = """
    <!doctype html><html dir="{{DIRECTION}}"><head><meta charset="utf-8"><style>
    :root{--text:#0f1419;--hint:#8a8f98;--accent:#3390ec;--accent-text:#fff;--bg:#ffffff;--tint:rgba(51,144,236,.16);--edge:rgba(51,144,236,.22);--soft:rgba(51,144,236,.12);--soft-hover:rgba(51,144,236,.18);--glow:rgba(51,144,236,.35);--lift:rgba(51,144,236,.38);--wash:rgba(15,20,25,.05);--well:rgba(15,20,25,.06);--surface:rgba(255,255,255,.55);--badge-end:rgb(98,120,240);--primary-end:rgb(86,126,239)}
    *{box-sizing:border-box;margin:0}
    body{font:14px/1.42 -apple-system,system-ui,sans-serif;color:var(--text);background:transparent;padding:2px;-webkit-font-smoothing:antialiased}
    .card{position:relative;border-radius:20px;padding:14px;display:flex;flex-direction:column;gap:12px;overflow:hidden;background:linear-gradient(160deg,var(--tint),var(--wash) 55%);border:1px solid var(--edge);animation:rise .35s cubic-bezier(.2,.9,.3,1.2)}
    @keyframes rise{from{transform:translateY(4px) scale(.99)}to{transform:none}}
    .head{display:flex;align-items:center;gap:10px}
    .badge{width:32px;height:32px;border-radius:10px;flex:none;display:flex;align-items:center;justify-content:center;color:var(--accent-text);background:linear-gradient(135deg,var(--accent),var(--badge-end));box-shadow:0 4px 12px var(--glow)}
    .heading{min-width:0;display:flex;flex-direction:column;gap:1px}
    .title{font-weight:650;font-size:15px;letter-spacing:-.01em;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
    .to{display:flex;align-items:center;gap:4px;color:var(--hint);font-size:12.5px}
    html[dir="rtl"] .to svg,html[dir="rtl"] .primary svg{transform:scaleX(-1)}
    .to span{white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
    .pic{border-radius:14px;overflow:hidden;background:var(--well);box-shadow:0 6px 18px rgba(0,0,0,.18)}
    .pic img{display:block;width:100%;max-height:380px;object-fit:cover}
    .text{padding:10px 12px;border-radius:14px;background:var(--surface);border-inline-start:3px solid var(--accent);word-wrap:break-word;user-select:text}
    .file{display:flex;gap:10px;align-items:center;padding:8px;border-radius:14px;background:var(--surface)}
    .icon{width:42px;height:42px;border-radius:12px;flex:none;background:var(--accent);color:var(--accent-text);display:flex;align-items:center;justify-content:center;font-size:11px;font-weight:700}
    .meta{min-width:0}.name{font-weight:550;white-space:normal;overflow-wrap:anywhere}.size{color:var(--hint);font-size:12px}
    .note{color:var(--hint);font-size:12px}
    button{display:flex;align-items:center;justify-content:center;gap:7px;border:0;border-radius:13px;padding:10px 12px;font:600 14px -apple-system,system-ui,sans-serif;cursor:pointer;transition:transform .12s ease,opacity .2s ease,filter .2s ease}
    button:active{transform:scale(.97)}
    .primary{width:100%;color:var(--accent-text);background:linear-gradient(135deg,var(--accent),var(--primary-end));box-shadow:0 6px 16px var(--lift)}
    .primary:hover{filter:brightness(1.06)}
    .row{display:flex;gap:8px}
    .secondary{flex:1;min-width:0;color:var(--accent);background:var(--soft)}
    .secondary:hover{background:var(--soft-hover)}
    button span{white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
    button[disabled]{opacity:.45;pointer-events:none}
    button.busy,button.chosen{opacity:1}
    button.busy svg{display:none}
    button.busy:before{content:"";width:14px;height:14px;border-radius:50%;border:2px solid currentColor;border-right-color:transparent;animation:spin .7s linear infinite}
    @keyframes spin{to{transform:rotate(360deg)}}
    </style></head><body><div class="card">{{HEAD}}{{PICTURE}}{{BODY}}{{BUTTONS}}</div>
    <script>
    var w=window.TelegramWidget;
    function rgb(v,d){var h=String(v||'').replace('#','');if(h.length==3)h=h[0]+h[0]+h[1]+h[1]+h[2]+h[2];var n=parseInt(h,16);return h.length==6&&n==n?[n>>16&255,n>>8&255,n&255]:d}
    function alpha(c,a){return 'rgba('+c[0]+','+c[1]+','+c[2]+','+a+')'}
    function blend(c,d,a){return 'rgb('+Math.round(c[0]*a+d[0]*(1-a))+','+Math.round(c[1]*a+d[1]*(1-a))+','+Math.round(c[2]*a+d[2]*(1-a))+')'}
    function theme(){var p=(w&&w.themeParams)||{},s=document.documentElement.style;
    if(p.text_color)s.setProperty('--text',p.text_color);if(p.hint_color)s.setProperty('--hint',p.hint_color);
    if(p.bg_color)s.setProperty('--bg',p.bg_color);
    if(p.button_color)s.setProperty('--accent',p.button_color);if(p.button_text_color)s.setProperty('--accent-text',p.button_text_color);
    var a=rgb(p.button_color,[51,144,236]),t=rgb(p.text_color,[15,20,25]),g=rgb(p.bg_color,[255,255,255]),v=[168,85,247];
    s.setProperty('--tint',alpha(a,.16));s.setProperty('--edge',alpha(a,.22));s.setProperty('--soft',alpha(a,.12));s.setProperty('--soft-hover',alpha(a,.18));
    s.setProperty('--glow',alpha(a,.35));s.setProperty('--lift',alpha(a,.38));s.setProperty('--wash',alpha(t,.05));s.setProperty('--well',alpha(t,.06));
    s.setProperty('--surface',alpha(g,.55));s.setProperty('--badge-end',blend(a,v,.6));s.setProperty('--primary-end',blend(a,v,.7));}
    theme();if(w&&w.onEvent)w.onEvent('themeChanged',theme);
    var all=document.querySelectorAll('button');
    all.forEach(function(b){b.addEventListener('click',function(){
    if(!w||!w.request)return;if(w.HapticFeedback)w.HapticFeedback.impactOccurred('light');
    all.forEach(function(x){x.disabled=x!==b});b.classList.add('busy');b.disabled=true;
    w.request('ask:'+b.getAttribute('data-ask')).then(function(){b.classList.remove('busy');b.classList.add('chosen')}).catch(function(){all.forEach(function(x){x.disabled=false});b.classList.remove('busy')});});});
    </script></body></html>
    """
}
