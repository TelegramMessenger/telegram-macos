import argparse
import json
import random
import subprocess
import tempfile
from pathlib import Path

crate = Path(__file__).resolve().parent
REFERENCE = "a7a91febcca5"

models = r"""
import Foundation
enum Value: Equatable {
    case null, bool(Bool), int(Int), double(Double), string(String), list([Value]), record([String:Value])
    var text:String { if case let .string(s) = self { return s }; return "" }
    var asInt:Int? { if case let .int(n) = self { return n }; return nil }
    var wire:String {
        switch self {
        case .null: return "-"
        case let .bool(v):return v ? "T":"F"
        case let .int(v):return String(v)
        case let .double(v):return "d"+String(v.bitPattern,radix:16)
        case let .string(v):return "\(v.utf8.count):"+v
        case let .list(xs):return "["+xs.map{$0.wire}.joined(separator:",")+"]"
        case let .record(r):return "{"+r.keys.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }.map{$0+"="+r[$0]!.wire}.joined(separator:",")+"}"
        }
    }
}
typealias LoomRecord = [String:Value]
extension Dictionary where Key == String, Value == PageValue { init(_ values:Self){self=values} }
typealias PageValue = Value
enum EngineMedia { typealias Id = String; case image(TelegramMediaImage), file(TelegramMediaFile) }
struct Dimensions { let size:CGSize }
protocol Media {}
extension EngineMedia { func _asMedia() -> Media { switch self { case let .image(image): image; case let .file(file): file } } }
struct TelegramMediaImage:Media {let id:String?,representations:[Dimensions]}
struct TelegramMediaFile:Media {let fileId:String,dimensions:Dimensions?,isMusic:Bool,musicText:(String,String)}
struct TelegramMediaWebpage {enum Content{case Loaded(Image),pending};struct Image{let image:TelegramMediaImage?};let content:Content}
struct InstantPage {let blocks:[InstantPageBlock],media:[EngineMedia.Id:EngineMedia];let url="u",isComplete=true,rtl=false}
struct InstantPageUrlItem {let url:String,webpageId:String?}
struct InstantPageMedia {let index:Int,media:Media,webpage:TelegramMediaWebpage,url:InstantPageUrlItem?,caption:RichText?,credit:RichText?}
struct InstantPageDrawnMedia {
    enum Role:String {case thumbnail,photo,video,cover,map}
    let role:Role,media:EngineMedia,autoplay:Bool
    init(role:Role,image:TelegramMediaImage,webpage:TelegramMediaWebpage){self.role=role;media = .image(image);autoplay=false}
    init(file:TelegramMediaFile,autoplay:Bool,webpage:TelegramMediaWebpage){role = .video;media = .file(file);self.autoplay=autoplay}
    func gifName(key:String)->String? { autoplay ? "instant-page-gif:"+key+"_2" : nil }
    static func map(latitude:Double,longitude:Double,zoom:Int32,dimensions:CGSize,webpage:TelegramMediaWebpage)->Self { Self(role:.map,image:.init(id:nil,representations:[]),webpage:webpage) }
}
func largestImageRepresentation(_ sizes:[Dimensions])->(dimensions:Dimensions, valid:Bool)? { sizes.last.map{($0,true)} }
enum ArticleIdentifiers {static func encodeMediaId(_ id:String?)->String{id ?? ""}}
let loomMediaImagePrefix="media:"
enum LockdownMode {
    enum Rule{case never,webEmbeds,extended,allow}
    static var blocksWebPages=false
    static func effectiveRule(for kind:Rule,scope:Rule)->Rule{.allow}
}
struct InstantPageCodeHighlightKey {let code:String,language:String}
struct InstantPageCodeHighlight<T>{let key:InstantPageCodeHighlightKey,ready:()->Bool}
enum CodeSyntax {
    struct Token {let offset:Int,length:Int,key:String}
    static func cachedTokens(code:String, language:String)->[Token]?{language=="rs" ? [Token(offset:0,length:1,key:"word")] : nil}
}
struct Button {let text:RichText}
indirect enum RichTextMeaning {
    enum Style {case bold,italic,underline,strikethrough,fixed,marked,spoiler,`subscript`,superscript}
    enum Link {
        case url(String,String?),email,phone,tonAddress,user,detectedURL,detectedEmail,detectedPhone,detectedMention,detectedHashtag,detectedBotCommand,detectedCashtag,bankCard,date
        var target:String? {switch self{case .email:return "mailto:mail";case .tonAddress:return "ton";default:return "target"}}
    }
    enum Atom {
        case button(Button),customEmoji(Int64,String),formula(String),image(String,Int)
        var emojiPlaceholder:String?{"🙂"}
    }
    case empty,text(String),parts([RichText]),styled(Style,RichText),linked(Link,RichText),anchored(String,RichText,Bool),atom(Atom),transparent(RichText)
    static func of(_ text:RichText)->Self {text.meaning}
}
struct RichText:Equatable {
    let meaning:RichTextMeaning,plainText:String
    static let empty=Self(meaning:.empty,plainText:"")
    static func concat(_ xs:[Self])->Self {Self(meaning:.parts(xs),plainText:xs.map{ $0.plainText }.joined())}
    static func plain(_ s:String)->Self {Self(meaning:.text(s),plainText:s)}
    static func ==(a:Self,b:Self)->Bool {if case .empty=a.meaning,case .empty=b.meaning{return true};return false}
}
struct Label {let text:String}
func detectedTextLinks(in s:String)->[Label]{s.hasSuffix(".org") ? [Label(text:s)] : []}
func instantPageFormulaLatex(in media:EngineMedia?)->String?{media == nil ? nil : "x"}
struct InstantPageCaption {let text:RichText,credit:RichText}
struct InstantPageRelatedArticle {let photoId:String?,title:String?,description:String?,author:String?,date:Int32?,url:String,webpageId:String}
struct InstantPageTableRow {struct Cell{let text:RichText?};let cells:[Cell]}
enum InstantPageListItem {
    case text(RichText,String?,Bool?),blocks([InstantPageBlock],String?,Bool?),unknown
    var num:String?{switch self{case .text(_,let n,_),.blocks(_,let n,_):return n;case .unknown:return nil}}
}
enum InstantPageBlock {
    indirect case cover(InstantPageBlock)
    case title(RichText),subtitle(RichText),kicker(RichText),header(RichText),subheader(RichText),paragraph(RichText),footer(RichText),heading(RichText,Int32)
    case authorDate(RichText,Int32),preformatted(RichText,String?),divider,anchor(String),list([InstantPageListItem],Bool)
    case blockQuote([Self],RichText,Bool?),pullQuote(RichText,RichText),details(RichText,[Self],Bool),relatedArticles(RichText,[InstantPageRelatedArticle])
    case postEmbed(Int,Int,String?,String,Int32,[Self],InstantPageCaption)
    case image(String,InstantPageCaption,String?,String?,Bool),video(String,InstantPageCaption,Bool,Bool,Bool)
    case collage([Self],InstantPageCaption),slideshow([Self],InstantPageCaption),audio(String,InstantPageCaption)
    case map(Double,Double,Int32,Dimensions,InstantPageCaption),webEmbed(String?,String?,Dimensions?,InstantPageCaption,Bool,Bool,String?)
    case table(RichText,[InstantPageTableRow],Bool,Bool,Bool),unsupported
}
"""

driver = r"""
let dims=Dimensions(size:CGSize(width:32,height:18))
let image=TelegramMediaImage(id:"1:1",representations:[dims])
let web=TelegramMediaWebpage(content:.Loaded(.init(image:image)))
let words=["", "é", "e\u{301}", "سطر", "👩‍💻", "a\r\nb", "א", "a\u{200d}", "☕️", "www.site.org", "other.org"]
func rich(_ seed:Int)->RichText {
    let s=words[seed%words.count],t=RichText.plain(s)
    let styles:[RichTextMeaning.Style]=[.bold,.italic,.underline,.strikethrough,.fixed,.marked,.spoiler,.subscript,.superscript]
    func wrap(_ m:RichTextMeaning)->RichText{RichText(meaning:m,plainText:s)}
    let part:RichText
    switch (seed/11)%13 {
    case 0:return .empty
    case 1:return t
    case 2:part=wrap(.linked(.url("https://site.org","9:1"),t))
    case 3:part=wrap(.linked(.email,t))
    case 4:part=wrap(.linked(.tonAddress,t))
    case 5:part=wrap(.linked(.bankCard,t))
    case 6:part=RichText(meaning:.anchored(s,seed%2==0 ? .empty:t,seed%2==0),plainText:seed%2==0 ? "":s)
    case 7:part=RichText(meaning:.atom(.customEmoji(7,"🙂")),plainText:"🙂")
    case 8:part=wrap(.atom(.formula(s)))
    case 9:part=wrap(.atom(.button(Button(text:t))))
    case 10:part=RichText(meaning:.atom(.image("1:1",0)),plainText:"")
    case 11:part=wrap(.linked(.detectedURL,t))
    default:part=wrap(.styled(.superscript,t))
    }
    let styled=RichText(meaning:.styled(styles[(seed/143)%9],part),plainText:part.plainText)
    return .concat([styled,styled,t])
}
func make(_ seed:Int)->InstantPageBlock {
    let n=seed/32, flag=n&1==1, alt=n&2==2, t=rich(n), u=rich(n/7+31)
    let c=InstantPageCaption(text:t,credit:u),p=InstantPageBlock.paragraph(t)
    let photo=flag ? "1:1":"missing", file=alt ? "2:2":"missing"
    let img=InstantPageBlock.image(photo,c,"url","9:1",false),video=InstantPageBlock.video(file,c,flag,false,false)
    switch seed%32 {
    case 0:return .title(t)
    case 1:return .subtitle(t)
    case 2:return .kicker(t)
    case 3:return .header(t)
    case 4:return .subheader(t)
    case 5:return .heading(t,Int32(n%6))
    case 6:return p
    case 7:return .footer(t)
    case 8:return .authorDate(t,Int32(n%11))
    case 9:return .preformatted(t,["","RS","other"][n%3])
    case 10:return .divider
    case 11:return .anchor(words[n%11])
    case 12:return .list([.text(t,"1.",flag),.blocks(alt ? [p,.divider]:[.anchor("n")],"",nil),.unknown],flag)
    case 13:return .blockQuote([p,flag ? .divider:.title(u)],u,alt)
    case 14:return .pullQuote(t,u)
    case 15:return .details(t,[.details(u,[p],alt),.divider],flag)
    case 16:return .relatedArticles(t,[.init(photoId:photo,title:"title",description:nil,author:flag ? "a":nil,date:alt ? 1:nil,url:"url",webpageId:"9:1")])
    case 17:return .postEmbed(0,0,photo,alt ? "user":"",1,[p],c)
    case 18:return img
    case 19:return video
    case 20:return .collage([img,video,.divider],c)
    case 21:return .slideshow([img,video],c)
    case 22:return .audio(file,c)
    case 23:return .map([0.0,-0.0,Double.infinity,-Double.infinity,Double.nan][n%5],Double(n%87),4,dims,c)
    case 24:return .webEmbed(flag ? "url":nil,"html",alt ? dims:nil,c,flag,alt,photo)
    case 25:return .table(t,[.init(cells:[.init(text:u),.init(text:nil)])],flag,alt,false)
    case 26:return .cover(alt ? p:img)
    case 27:return .list([],flag)
    case 28:return .blockQuote([p,.paragraph(u)],t,flag)
    case 29:return .list([.blocks([.list([.text(u,nil,nil)],false)],nil,nil)],true)
    case 30:return .details(t,[.anchor("é"),.anchor("e\u{301}"),.authorDate(u,1)],true)
    default:return .unsupported
    }
}
func page(_ seed:Int,_ blocks:[InstantPageBlock])->InstantPage {
    LockdownMode.blocksWebPages=seed&128==128
    let file=TelegramMediaFile(fileId:seed&32==0 ? "2:2":"-1:2",dimensions:seed&8==8 ? dims:nil,isMusic:seed&16==16,musicText:("song","artist"))
    return InstantPage(blocks:blocks,media:["2:2":.file(file)])
}
func answer(_ seed:Int)->String{
    var blocks:[InstantPageBlock] = seed==0 ? [] : [make(seed),make(seed/17+6),make(seed/347+8)]
    if seed==1 { blocks=(0..<1000).map{make($0*129)} }
    if seed==2 { for _ in 0..<40 { blocks=[.details(.empty,blocks,true)] } }
    let s=InstantPageSource(page:page(seed,blocks),webPage:web)
    var d=s.document(scale:2,ring:"",colors:.null,fonts:.null)
    for k in ["colors","fonts","ring","scale","pageUrl","isComplete","rtl"]{d.removeValue(forKey:k)}
    d["misnamed"] = .list(s.misnamedLinks.sorted().map(Value.string))
    d["tables"] = .record(s.tables.mapValues { .list($0.rows.flatMap(\.cells).map { $0.text.map { InstantPageRuns($0,media:s.media).value } ?? .list([]) }) })
    d["embeds"] = .list(s.embeds.keys.sorted().map(Value.string))
    d["drawn"] = .record(s.drawn.mapValues{.string($0.role.rawValue)})
    d["audio"] = .record(s.audio.mapValues{.int($0.index)})
    d["gallery"] = .list(s.gallery.map { item in
        let key = (item.media as? TelegramMediaFile)?.fileId ?? (item.media as? TelegramMediaImage)?.id ?? ""
        return .list([.string(key),.string(item.url?.url ?? ""),.string(item.url?.webpageId ?? ""),
                      item.caption.map{ .string($0.plainText) } ?? .null,item.credit.map{ .string($0.plainText) } ?? .null])
    })
    d["highlights"] = .list(s.codeHighlights.map{.list([.string($0.key.code),.string($0.key.language)])})
    return Value.record(d).wire.replacingOccurrences(of:"\r",with:"\\r").replacingOccurrences(of:"\n",with:"\\n")
}
if CommandLine.arguments.last=="bench" {
    for count in [50,500] {
        let p=page(31,(0..<count).map{make(3199+$0*113)})
        var total=0,times=[Double]()
        let iterations=10000/count
        for _ in 0..<8 {
            let start=DispatchTime.now().uptimeNanoseconds
            for _ in 0..<iterations {total += InstantPageSource(page:p,webPage:web).blocks.count}
            times.append(Double(DispatchTime.now().uptimeNanoseconds-start)/Double(iterations)/1000)
        }
        print(count,total,times.dropFirst().sorted()[3])
    }
} else {
    while let line=readLine(){print(answer(Int(line)!))}
}
"""


def swift_source():
    paths = (
        "InstantPageRendering/Sources/InstantPageCore/Article/InstantPageRichTextHelpers.swift",
        "InstantPageUI/Sources/InstantPageDocument/InstantPageHostedEmbed.swift",
        "InstantPageUI/Sources/InstantPageDocument/InstantPageSource.swift",
    )
    show = lambda path: subprocess.check_output(["git", "show", f"{REFERENCE}:packages/{path}"], cwd=crate, encoding="utf-8")
    body = "\n".join(map(show, paths))
    body = "\n".join(line for line in body.splitlines() if not line.startswith("import "))
    return models + body.replace("package ", "").replace("public func ", "func ") + driver


def build(folder):
    main = folder / "main.swift"
    main.write_text(swift_source())
    subprocess.run(["swiftc", "-O", main, "-o", folder / "swift"], check=True)
    subprocess.run(["cargo", "build", "--release", "--example", "compare", "-p", "telegram-instant-page-source"], cwd=crate, check=True)
    meta = subprocess.check_output(["cargo", "metadata", "--no-deps", "--format-version", "1"], cwd=crate)
    return folder / "swift", Path(json.loads(meta)["target_directory"]) / "release/examples/compare"


def compare(swift, rust, count, record):
    rng = random.Random(4493)
    cases = [0, 1, 2] + rng.sample(range(3, 1 << 31), count - 3)
    fixtures = []
    errors = 0
    for start in range(0, count, 4000):
        batch = cases[start:start+4000]
        data = "".join(f"{n}\n" for n in batch).encode()
        a, b = [subprocess.check_output([exe], input=data).splitlines() for exe in (swift, rust)]
        if len(a) != len(batch) or len(b) != len(batch):
            raise SystemExit("missing answers")
        for n, x, y in zip(batch, a, b):
            if x != y:
                if errors < 3:
                    i = next((i for i, pair in enumerate(zip(x,y)) if pair[0] != pair[1]), min(len(x), len(y)))
                    print(n, i, x[max(0,i-24):i+64], y[max(0,i-24):i+64])
                errors += 1
            if n not in (1, 2) and len(fixtures) < 350:
                fixtures.append(f"{n} => {x.decode()}\n")
    print(f"{count} cases, {errors} differences")
    if errors:
        raise SystemExit(1)
    if record:
        if len(fixtures) != 350:
            raise SystemExit("need at least 352 cases")
        (crate / "tests/swift.txt").write_text("".join(fixtures))


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--count", type=int, default=200000)
    parser.add_argument("--record", action="store_true")
    parser.add_argument("--bench", action="store_true")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as directory:
        swift, rust = build(Path(directory))
        if args.bench:
            for exe in (swift, rust):
                print(exe.name, "blocks, total, median us", flush=True)
                subprocess.run([exe, "bench"], check=True)
        else:
            compare(swift, rust, args.count, args.record)
