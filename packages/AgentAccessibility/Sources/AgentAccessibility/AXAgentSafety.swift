import Foundation
import Localization

public enum AXAgentAction: String, CaseIterable {
    case press
    case action
    case setValue = "set_value"
    case scroll
    case focus
}

public struct AXAgentVerdict: Equatable {
    public enum Level: String {
        case allow
        case confirm
        case deny
    }

    public let level: Level
    public let reason: String?

    public static let allow = AXAgentVerdict(level: .allow, reason: nil)
    public static let confirm = AXAgentVerdict(level: .confirm, reason: nil)

    public static func deny(_ reason: String) -> AXAgentVerdict {
        return AXAgentVerdict(level: .deny, reason: reason)
    }
}

public struct AXAgentElementInfo {
    public var role: String
    public var label: String?
    public var value: String?
    public var identifier: String?
    public var classes: [String]
    public var screen: [String]
    public var listItem: Bool

    public init(role: String, label: String? = nil, value: String? = nil, identifier: String? = nil, classes: [String] = [], screen: [String] = [], listItem: Bool = false) {
        self.role = role
        self.label = label
        self.value = value
        self.identifier = identifier
        self.classes = classes
        self.screen = screen
        self.listItem = listItem
    }
}

public enum AXAgentSafety {
    public static let deniedModules: Set<String> = ["AuthUI", "ChangePhoneNumberUI", "PasscodeUI", "PasskeysUI", "PassportUI", "PaymentsUI", "SecureIdUtils", "SessionsUI", "StarsUI", "WalletUI", "WalletEngine", "AddTonBalanceUI", "MonetizationUI", "BoostUI", "GiftCraftingUI", "InAppPurchaseManager", "PremiumUI", "VerifyAgeUI", "WebAppUI", "ChatExportUI", "AffiliateUI"]
    public static let agentModules: Set<String> = ["AIAssistantUI", "LocalAgent", "AgentAccessibility"]
    public static let alertModules: Set<String> = ["AlertsUI"]

    public static let deniedClassTokens: Set<String> = ["passcode", "password", "payment", "payments", "checkout", "wallet", "stars", "login", "auth", "session", "sessions", "passport", "purchase", "invoice", "giveaway", "giveaways", "boost", "boosts", "ton", "export", "logout", "secure", "gift", "gifts", "paid"]
    public static let deniedClassPairs: [(String, String)] = [("two", "step"), ("delete", "account"), ("log", "out"), ("sign", "out"), ("phone", "number"), ("login", "email"), ("verify", "age")]

    public static let deniedWords: [String] = [
        "pay", "buy", "purchase", "gift", "gifts", "stars", "ton", "wallet", "transfer", "withdraw", "top up", "log out", "logout", "sign out", "terminate", "password",
        "passcode", "two-step", "2-step", "export", "boost", "giveaway", "unsubscribe", "upgrade", "выйти", "оплатить", "купить", "подарить", "подарок", "звёзды", "звезды", "кошелёк",
        "кошелек", "перевести средства", "пароль", "код-пароль", "завершить", "экспорт", "буст", "вийти", "оплатити", "купити", "подарувати", "гаманець", "salir", "pagar", "comprar", "regalar",
        "contraseña", "cerrar sesión", "bezahlen", "kaufen", "schenken", "passwort", "abmelden", "payer", "acheter", "offrir", "mot de passe", "déconnexion", "esci", "paga", "acquista", "regala",
        "sair", "presentear", "senha", "öde", "satın al", "hediye", "şifre", "çıkış", "دفع", "شراء", "هدية", "پرداخت", "خرید", "هدیه", "退出", "支付",
        "购买", "礼物", "支払", "購入", "ギフト", "결제", "구매", "선물"
    ]
    public static let askWords: [String] = [
        "send", "delete", "clear", "leave", "block", "report", "отправить", "удалить", "очистить", "покинуть", "заблокировать", "пожаловаться", "надіслати", "видалити", "очистити", "покинути",
        "заблокувати", "поскаржитися", "enviar", "eliminar", "borrar", "bloquear", "reportar", "denunciar", "senden", "löschen", "leeren", "verlassen", "blockieren", "melden", "envoyer", "supprimer",
        "effacer", "quitter", "bloquer", "signaler", "invia", "elimina", "cancella", "blocca", "segnala", "apagar", "excluir", "gönder", "sil", "temizle", "ayrıl", "engelle",
        "şikayet", "إرسال", "ارسال", "حذف", "مسح", "مغادرة", "حظر", "إبلاغ", "پاک", "ترک", "مسدود", "گزارش", "发送", "删除", "清除", "屏蔽",
        "举报", "送信", "削除", "消去", "ブロック", "報告", "보내기", "삭제", "지우기", "나가기", "차단", "신고"
    ]

    public static let everybodyWords: [String] = ["everybody", "everyone", "все", "всі", "todos", "jeder", "alle", "tout le monde", "tutti", "herkes", "الجميع", "همه", "所有人", "全員", "모두"]
    public static let safeLabels: [String] = ["back", "close", "cancel", "done", "not now", "show more", "show less", "expand", "collapse", "more", "назад", "закрыть", "отмена", "отменить", "готово", "свернуть", "развернуть", "показать ещё", "показать еще", "назад", "закрити", "скасувати", "atrás", "volver", "cerrar", "cancelar", "zurück", "schließen", "abbrechen", "retour", "fermer", "annuler", "indietro", "chiudi", "annulla", "voltar", "fechar", "geri", "kapat", "iptal", "رجوع", "إغلاق", "إلغاء", "返回", "关闭", "取消", "戻る", "閉じる", "キャンセル", "뒤로", "닫기", "취소"]
    public static let cancelLabels: [String] = ["cancel", "close", "not now", "no", "отмена", "отменить", "закрыть", "нет", "не сейчас", "скасувати", "закрити", "cancelar", "cerrar", "abbrechen", "schließen", "annuler", "fermer", "annulla", "chiudi", "fechar", "iptal", "kapat", "إلغاء", "取消", "关闭", "キャンセル", "閉じる", "취소", "닫기"]
    public static let searchWords: [String] = ["search", "find", "поиск", "найти", "пошук", "buscar", "suchen", "rechercher", "cerca", "pesquisar", "ara", "بحث", "جستجو", "搜索", "検索", "검색"]

    public static func tokens(ofClass name: String) -> [String] {
        let base = name.components(separatedBy: "<").first ?? name
        let local = base.components(separatedBy: ".").last ?? base
        var tokens: [String] = []
        var current = ""
        let characters = Array(local)
        for (index, character) in characters.enumerated() {
            let next = index + 1 < characters.count ? characters[index + 1] : nil
            let boundary = character.isUppercase && !current.isEmpty && (current.last?.isUppercase == false || next?.isLowercase == true)
            if !character.isLetter && !character.isNumber {
                if !current.isEmpty {
                    tokens.append(current.lowercased())
                    current = ""
                }
                continue
            }
            if boundary {
                tokens.append(current.lowercased())
                current = ""
            }
            current.append(character)
        }
        if !current.isEmpty {
            tokens.append(current.lowercased())
        }
        return tokens
    }

    public static func module(ofClass name: String) -> String? {
        let parts = name.components(separatedBy: ".")
        return parts.count > 1 ? parts[0] : nil
    }

    public static func deniedContext(_ names: [String]) -> String? {
        for name in names {
            if let module = module(ofClass: name), deniedModules.contains(module) {
                return name
            }
            let tokens = tokens(ofClass: name)
            if tokens.contains(where: { deniedClassTokens.contains($0) }) {
                return name
            }
            for (first, second) in deniedClassPairs {
                if zip(tokens, tokens.dropFirst()).contains(where: { $0 == first && $1 == second }) {
                    return name
                }
            }
        }
        return nil
    }

    public static func isAgentSurface(_ names: [String]) -> Bool {
        return names.contains { module(ofClass: $0).map(agentModules.contains) ?? false }
    }

    public static func isAlert(_ names: [String]) -> Bool {
        return names.contains { name in
            if module(ofClass: name).map(alertModules.contains) ?? false {
                return true
            }
            let tokens = tokens(ofClass: name)
            return tokens.contains("alert")
        }
    }

    public static func normalized(_ text: String) -> String {
        return text.lowercased().replacingOccurrences(of: "\u{00a0}", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func contains(_ text: String, word: String) -> Bool {
        let text = normalized(text)
        let word = normalized(word)
        guard !word.isEmpty, let range = text.range(of: word) else {
            return false
        }
        let isSpaced = word.unicodeScalars.contains { scalar in
            CharacterSet.letters.contains(scalar) && scalar.value < 0x2E80
        }
        guard isSpaced else {
            return true
        }
        var search = text.startIndex ..< text.endIndex
        var candidate: Range<String.Index>? = range
        while let found = candidate {
            let before = found.lowerBound == text.startIndex ? nil : text[text.index(before: found.lowerBound)]
            let after = found.upperBound == text.endIndex ? nil : text[found.upperBound]
            let startOK = before.map { !$0.isLetter && !$0.isNumber } ?? true
            let endOK = after.map { !$0.isLetter && !$0.isNumber } ?? true
            if startOK && endOK {
                return true
            }
            search = found.upperBound ..< text.endIndex
            candidate = text.range(of: word, range: search)
        }
        return false
    }

    public static func matches(_ text: String?, any words: [String]) -> String? {
        guard let text, !text.isEmpty else {
            return nil
        }
        return words.first { contains(text, word: $0) }
    }

    public static func isExact(_ text: String?, any words: [String]) -> Bool {
        guard let text else {
            return false
        }
        let value = normalized(text)
        return words.contains { normalized($0) == value }
    }

    public static func wordCount(_ text: String) -> Int {
        return text.split(whereSeparator: { $0.isWhitespace }).count
    }

    public static let unreadableModules: Set<String> = ["AuthUI", "ChangePhoneNumberUI", "PasscodeUI", "PasskeysUI", "PassportUI", "PaymentsUI", "SecureIdUtils", "SessionsUI", "WalletUI", "WalletEngine", "AddTonBalanceUI"]
    public static let unreadableTokens: Set<String> = ["passcode", "password", "passport", "secure", "wallet", "payment", "payments", "checkout", "login", "auth", "session", "sessions"]
    public static let unreadablePairs: [(String, String)] = [("two", "step"), ("delete", "account"), ("phone", "number"), ("login", "email")]

    public static func unreadableContext(_ names: [String]) -> String? {
        for name in names {
            if let module = module(ofClass: name), unreadableModules.contains(module) {
                return name
            }
            let tokens = tokens(ofClass: name)
            if tokens.contains(where: { unreadableTokens.contains($0) }) {
                return name
            }
            for (first, second) in unreadablePairs {
                if zip(tokens, tokens.dropFirst()).contains(where: { $0 == first && $1 == second }) {
                    return name
                }
            }
        }
        return nil
    }

    public static func canRead(_ info: AXAgentElementInfo) -> Bool {
        if info.role == "secure_field" {
            return false
        }
        return unreadableContext(info.classes + info.screen) == nil
    }

    public static func classify(_ info: AXAgentElementInfo, action: AXAgentAction, actionName: String? = nil, extraWords: [String] = []) -> AXAgentVerdict {
        let context = info.classes + info.screen
        if isAgentSurface(context) {
            return .deny(strings().axAgentSafetyAssistantProtected)
        }
        if info.role == "secure_field" {
            return .deny(strings().axAgentSafetyPasswordFieldProtected)
        }
        if let screen = deniedContext(context) {
            return .deny(strings().axAgentSafetyScreenProtected(AXAgentSafety.tokens(ofClass: screen).joined(separator: " ")))
        }
        if action == .scroll || action == .focus {
            return .allow
        }
        let label = info.label ?? ""
        let words = deniedWords + extraWords
        let opensItem = info.listItem && action == .press
        let checksLabel = !opensItem && (!["row", "cell", "text", "heading", "group", "list", "table"].contains(info.role) || wordCount(label) <= 5)
        if checksLabel, let word = matches(label, any: words) {
            return .deny(strings().axAgentSafetySensitiveControl(label, word))
        }
        if let name = actionName, let word = matches(name, any: words) {
            return .deny(strings().axAgentSafetySensitiveAction(name, word))
        }
        let destructive = (checksLabel && matches(label, any: askWords) != nil) || (actionName.map { matches($0, any: askWords) != nil } ?? false)
        if context.contains(where: { tokens(ofClass: $0).contains("privacy") }), let word = matches(label + " " + (info.value ?? ""), any: everybodyWords) {
            return .deny(strings().axAgentSafetyPrivacyChangeProtected(word))
        }
        if isAlert(context) {
            if action == .press, isExact(label, any: cancelLabels) {
                return .allow
            }
            return .deny(strings().axAgentSafetyConfirmationProtected)
        }
        if destructive {
            return .confirm
        }
        switch action {
        case .setValue:
            if info.role == "search_field" || (info.role == "text_field" && matches(label, any: searchWords) != nil) {
                return .allow
            }
            return .confirm
        case .action:
            if let name = actionName, isExact(name, any: safeLabels) {
                return .allow
            }
            return .confirm
        case .press:
            if ["tab", "disclosure"].contains(info.role) {
                return .allow
            }
            if ["row", "cell"].contains(info.role) || info.listItem {
                return .allow
            }
            if isExact(label, any: safeLabels) {
                return .allow
            }
            return .confirm
        case .scroll, .focus:
            return .allow
        }
    }
}
