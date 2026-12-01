import Foundation

func parseBotInviteLink(_ link: String, hasContext: Bool, hasOpenInfo: Bool, confirm: Bool) -> ParsedInAppLink? {
    let value = link.contains("://") ? link : "https://" + link
    guard let components = URLComponents(string: value) else {
        return nil
    }

    let username: String?
    let isScheme = components.scheme?.lowercased() == "tg"
    if isScheme {
        guard components.host?.lowercased() == "botinvite" else {
            return nil
        }
        let usernames = components.queryItems?.filter { $0.name == "username" } ?? []
        username = components.path.isEmpty && usernames.count == 1 ? usernames[0].value : nil
    } else {
        guard components.scheme?.lowercased() == "https" || components.scheme?.lowercased() == "http",
              let host = components.host?.lowercased(), ["t.me", "telegram.me", "telegram.dog"].contains(host) else {
            return nil
        }
        let path = components.path
        guard path == "/botinvite" || path.hasPrefix("/botinvite/") else {
            return nil
        }
        username = path.hasPrefix("/botinvite/") ? String(path.dropFirst("/botinvite/".count)) : nil
    }

    guard let username, !username.isEmpty, username.utf8.count <= 32,
          username.utf8.allSatisfy({ (65 ... 90).contains($0) || (97 ... 122).contains($0) || (48 ... 57).contains($0) || $0 == 95 }),
          components.user == nil, components.password == nil, components.port == nil else {
        return .nothing
    }
    guard hasContext, hasOpenInfo else {
        return isScheme ? .nothing : .external(link: link, confirm)
    }
    return .botInvite(link: link, username: username)
}
