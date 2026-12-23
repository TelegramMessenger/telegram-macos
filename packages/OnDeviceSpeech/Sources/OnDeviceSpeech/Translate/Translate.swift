import FoundationUtils
import SwiftSignalKit
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct Translate {
    
    public enum Error {
        case generic
    }
    
    public struct Value {
        public let language: String
        public let code: [String]

        public var localizationKey: String {
            let words = language.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
            return "Translate.Language." + words.joined(separator: "_")
        }
    }
    
    public static func find(_ code: String) -> Value? {
        let code = normalizeLanguageCode(code)
        return self.codes.first(where: {
            return $0.code.contains(code)
        })
    }

    public static func normalizeLanguageCode(_ code: String) -> String {
        if self.codes.contains(where: { $0.code.contains(code) }) {
            return code
        }
        let components = code.lowercased().components(separatedBy: "-")
        if components.first == "zh", !components.contains("hans"), components.contains(where: ["hant", "tw", "hk", "mo"].contains) {
            return "zh-TW"
        }
        var code = code
        if code.contains("-") {
            code = code.components(separatedBy: "-").first ?? code
        }
        if code == "nb" {
            code = "no"
        }
        return code
    }

    public static func canonicalLanguageCode(_ code: String) -> String {
        return find(code)?.code.first ?? code
    }

    public static func isLanguage(_ code: String, in languages: [String]) -> Bool {
        return languages.map(canonicalLanguageCode).contains(canonicalLanguageCode(code))
    }
    
    public static var codes: [Value] {
        var values: [Value] = []
        values.append(.init(language: "Afrikaans", code: ["af"]))
        values.append(.init(language: "Albanian", code: ["sq"]))
        values.append(.init(language: "Amharic", code: ["am"]))
        values.append(.init(language: "Arabic", code: ["ar"]))
        values.append(.init(language: "Armenian", code: ["hy"]))
        values.append(.init(language: "Azerbaijani", code: ["az"]))
        values.append(.init(language: "Basque", code: ["eu"]))
        values.append(.init(language: "Belarusian", code: ["be"]))
        values.append(.init(language: "Bengali", code: ["bn"]))
        values.append(.init(language: "Bosnian", code: ["bs"]))
        values.append(.init(language: "Bulgarian", code: ["bg"]))
        values.append(.init(language: "Catalan", code: ["ca"]))
        values.append(.init(language: "Cebuano", code: ["ceb"]))
        values.append(.init(language: "Chinese (Simplified)", code: ["zh-CN", "zh"]))
        values.append(.init(language: "Chinese (Traditional)", code: ["zh-TW"]))
        values.append(.init(language: "Corsican", code: ["co"]))
        values.append(.init(language: "Croatian", code: ["hr"]))
        values.append(.init(language: "Czech", code: ["cs"]))
        values.append(.init(language: "Danish", code: ["da"]))
        values.append(.init(language: "Dutch", code: ["nl"]))
        values.append(.init(language: "English", code: ["en"]))
        values.append(.init(language: "Esperanto", code: ["eo"]))
        values.append(.init(language: "Estonian", code: ["et"]))
        values.append(.init(language: "Finnish", code: ["fi"]))
        values.append(.init(language: "French", code: ["fr"]))
        values.append(.init(language: "Frisian", code: ["fy"]))
        values.append(.init(language: "Galician", code: ["gl"]))
        values.append(.init(language: "Georgian", code: ["ka"]))
        values.append(.init(language: "German", code: ["de"]))
        values.append(.init(language: "Greek", code: ["el"]))
        values.append(.init(language: "Gujarati", code: ["gu"]))
        values.append(.init(language: "Haitian Creole", code: ["ht"]))
        values.append(.init(language: "Hausa", code: ["ha"]))
        values.append(.init(language: "Hawaiian", code: ["haw"]))
        values.append(.init(language: "Hebrew", code: ["he", "iw"]))
        values.append(.init(language: "Hindi", code: ["hi"]))
        values.append(.init(language: "Hmong", code: ["hmn"]))
        values.append(.init(language: "Hungarian", code: ["hu"]))
        values.append(.init(language: "Icelandic", code: ["is"]))
        values.append(.init(language: "Igbo", code: ["ig"]))
        values.append(.init(language: "Indonesian", code: ["id"]))
        values.append(.init(language: "Irish", code: ["ga"]))
        values.append(.init(language: "Italian", code: ["it"]))
        values.append(.init(language: "Japanese", code: ["ja"]))
        values.append(.init(language: "Javanese", code: ["jv"]))
        values.append(.init(language: "Kannada", code: ["kn"]))
        values.append(.init(language: "Kazakh", code: ["kk"]))
        values.append(.init(language: "Khmer", code: ["km"]))
        values.append(.init(language: "Kinyarwanda", code: ["rw"]))
        values.append(.init(language: "Korean", code: ["ko"]))
        values.append(.init(language: "Kurdish", code: ["ku"]))
        values.append(.init(language: "Kyrgyz", code: ["ky"]))
        values.append(.init(language: "Lao", code: ["lo"]))
        values.append(.init(language: "Latvian", code: ["lv"]))
        values.append(.init(language: "Lithuanian", code: ["lt"]))
        values.append(.init(language: "Luxembourgish", code: ["lb"]))
        values.append(.init(language: "Macedonian", code: ["mk"]))
        values.append(.init(language: "Malagasy", code: ["mg"]))
        values.append(.init(language: "Malay", code: ["ms"]))
        values.append(.init(language: "Malayalam", code: ["ml"]))
        values.append(.init(language: "Maltese", code: ["mt"]))
        values.append(.init(language: "Maori", code: ["mi"]))
        values.append(.init(language: "Marathi", code: ["mr"]))
        values.append(.init(language: "Mongolian", code: ["mn"]))
        values.append(.init(language: "Myanmar (Burmese)", code: ["my"]))
        values.append(.init(language: "Nepali", code: ["ne"]))
        values.append(.init(language: "Norwegian", code: ["no"]))
        values.append(.init(language: "Nyanja (Chichewa)", code: ["ny"]))
        values.append(.init(language: "Odia (Oriya)", code: ["or"]))
        values.append(.init(language: "Pashto", code: ["ps"]))
        values.append(.init(language: "Persian", code: ["fa"]))
        values.append(.init(language: "Polish", code: ["pl"]))
        values.append(.init(language: "Portuguese (Portugal, Brazil)", code: ["pt"]))
        values.append(.init(language: "Punjabi", code: ["pa"]))
        values.append(.init(language: "Romanian", code: ["ro"]))
        values.append(.init(language: "Russian", code: ["ru"]))
        values.append(.init(language: "Samoan", code: ["sm"]))
        values.append(.init(language: "Scots Gaelic", code: ["gd"]))
        values.append(.init(language: "Serbian", code: ["sr"]))
        values.append(.init(language: "Sesotho", code: ["st"]))
        values.append(.init(language: "Shona", code: ["sn"]))
        values.append(.init(language: "Sindhi", code: ["sd"]))
        values.append(.init(language: "Sinhala (Sinhalese)", code: ["si"]))
        values.append(.init(language: "Slovak", code: ["sk"]))
        values.append(.init(language: "Slovenian", code: ["sl"]))
        values.append(.init(language: "Somali", code: ["so"]))
        values.append(.init(language: "Spanish", code: ["es"]))
        values.append(.init(language: "Sundanese", code: ["su"]))
        values.append(.init(language: "Swahili", code: ["sw"]))
        values.append(.init(language: "Swedish", code: ["sv"]))
        values.append(.init(language: "Tagalog (Filipino)", code: ["tl", "fil"]))
        values.append(.init(language: "Tajik", code: ["tg"]))
        values.append(.init(language: "Tamil", code: ["ta"]))
        values.append(.init(language: "Tatar", code: ["tt"]))
        values.append(.init(language: "Telugu", code: ["te"]))
        values.append(.init(language: "Thai", code: ["th"]))
        values.append(.init(language: "Turkish", code: ["tr"]))
        values.append(.init(language: "Turkmen", code: ["tk"]))
        values.append(.init(language: "Ukrainian", code: ["uk"]))
        values.append(.init(language: "Urdu", code: ["ur"]))
        values.append(.init(language: "Uyghur", code: ["ug"]))
        values.append(.init(language: "Uzbek", code: ["uz"]))
        values.append(.init(language: "Vietnamese", code: ["vi"]))
        values.append(.init(language: "Welsh", code: ["cy"]))
        values.append(.init(language: "Xhosa", code: ["xh"]))
        values.append(.init(language: "Yiddish", code: ["yi"]))
        values.append(.init(language: "Yoruba", code: ["yo"]))
        values.append(.init(language: "Zulu", code: ["zu"]))

        return values
    }
    
    public static var supportedTranslationLanguages = [
        "af",
        "sq",
        "am",
        "ar",
        "hy",
        "az",
        "eu",
        "be",
        "bn",
        "bs",
        "bg",
        "ca",
        "ceb",
        "zh",
        "zh-TW",
        "co",
        "hr",
        "cs",
        "da",
        "nl",
        "en",
        "eo",
        "et",
        "fi",
        "fr",
        "fy",
        "gl",
        "ka",
        "de",
        "el",
        "gu",
        "ht",
        "ha",
        "haw",
        "he",
        "hi",
        "hmn",
        "hu",
        "is",
        "ig",
        "id",
        "ga",
        "it",
        "ja",
        "jv",
        "kn",
        "kk",
        "km",
        "rw",
        "ko",
        "ku",
        "ky",
        "lo",
        "lv",
        "lt",
        "lb",
        "mk",
        "mg",
        "ms",
        "ml",
        "mt",
        "mi",
        "mr",
        "mn",
        "my",
        "ne",
        "no",
        "ny",
        "or",
        "ps",
        "fa",
        "pl",
        "pt",
        "pa",
        "ro",
        "ru",
        "sm",
        "gd",
        "sr",
        "st",
        "sn",
        "sd",
        "si",
        "sk",
        "sl",
        "so",
        "es",
        "su",
        "sw",
        "sv",
        "tl",
        "tg",
        "ta",
        "tt",
        "te",
        "th",
        "tr",
        "tk",
        "uk",
        "ur",
        "ug",
        "uz",
        "vi",
        "cy",
        "xh",
        "yi",
        "yo",
        "zu"
    ]

    
    
    private static let userAgents: [String] = [
                "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/96.0.4664.45 Safari/537.36", // 13.5%
                "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/96.0.4664.110 Safari/537.36", // 6.6%
                "Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:94.0) Gecko/20100101 Firefox/94.0", // 6.4%
                "Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:95.0) Gecko/20100101 Firefox/95.0", // 6.2%
                "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/96.0.4664.93 Safari/537.36", // 5.2%
                "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/96.0.4664.55 Safari/537.36" // 4.8%
        ]
    
    public static func detectLanguage(for text: String) -> String? {
        let text = String(text.prefix(256))
        if #available(macOS 10.14, *) {
            let hypotheses = TextLanguageDetector.hypotheses(for: text, maximum: 4)
            
            
            func normalize(_ code: String) -> String {
                if code.contains("-") {
                    return code.components(separatedBy: "-").first ?? code
                } else if code == "nb" {
                    return "no"
                } else {
                    return code
                }
            }
            
            let filteredLanguages = hypotheses.filter { supportedTranslationLanguages.contains(normalize($0.key.rawValue)) }.sorted(by: { $0.value > $1.value })

            
            if let value = filteredLanguages.first?.key.rawValue {
                return value
            }
        }
        
        return nil
    }

    static func translationURL(text: String, from: String?, to: String) -> URL? {
        var uri = "https://translate.goo";
        uri += "gleapis.com/transl";
        uri += "ate_a";
        uri += "/singl";
        uri += "e?client=gtx&sl=" + (from ?? "auto") + "&tl=" + to + "&dt=t" + "&ie=UTF-8&oe=UTF-8&otf=1&ssel=0&tsel=0&kc=7&dt=at&dt=bd&dt=ex&dt=ld&dt=md&dt=qca&dt=rw&dt=rm&dt=ss&q=";
        uri += text.addingPercentEncoding(withAllowedCharacters: CharacterSet.urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&+=;")))!
        return URL(string: uri)
    }

    public static func translateText(text: String, from: String?, to: String) -> Signal<(detect: String?, result: String), Error> {
        return Signal { subscriber in
            
            
            var request = URLRequest(url: translationURL(text: text, from: from, to: to)!)
            request.httpMethod = "GET"
            request.setValue(userAgents[Int.random(in: 0 ..< userAgents.count)], forHTTPHeaderField: "User-Agent")
            let session = URLSession.shared
            let task = session.dataTask(with: request, completionHandler: { data, response, error in
                if let _ = error {
                    subscriber.putError(.generic)
                } else if let data = data {
                    let json = try? JSONSerialization.jsonObject(with: data, options: []) as? NSArray
                    if let json = json, json.count > 0 {
                        let array = json[0] as? NSArray ?? NSArray()
                        var result: String = ""
                        for i in 0 ..< array.count {
                            let blockText = array[i] as? NSArray
                            if let blockText = blockText, blockText.count > 0 {
                                let value = blockText[0] as? String
                                if let value = value, value != "null" {
                                    result += value
                                }
                            }
                        }
                        subscriber.putNext((detect: json[2] as? String, result: result))
                    } else {
                        subscriber.putError(.generic)
                    }
                }
            })
            task.resume()
            
            return ActionDisposable {
                task.cancel()
            }
        }
    }

}
