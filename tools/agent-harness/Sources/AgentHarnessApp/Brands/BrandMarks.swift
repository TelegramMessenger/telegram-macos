import CoreGraphics
import Foundation

struct BrandLogo {
    let title: String
    let hex: UInt32
    let path: String

    var red: Double { Double((hex >> 16) & 0xFF) / 255 }
    var green: Double { Double((hex >> 8) & 0xFF) / 255 }
    var blue: Double { Double(hex & 0xFF) / 255 }

    var luminance: Double {
        0.2126 * red + 0.7152 * green + 0.0722 * blue
    }
}

enum BrandMarks {
    static let slugs: [String: String] = [
        "airtable": "airtable",
        "atlassian": "atlassian",
        "blender": "blender",
        "bluesky": "bluesky",
        "calendar": "googlecalendar",
        "cloudflare": "cloudflare",
        "discord": "discord",
        "figma": "figma",
        "fly": "flydotio",
        "github": "github",
        "gmail": "gmail",
        "hackernews": "ycombinator",
        "huggingface": "huggingface",
        "intercom": "intercom",
        "linear": "linear",
        "mastodon": "mastodon",
        "notion": "notion",
        "office": "libreoffice",
        "paypal": "paypal",
        "railway": "railway",
        "reddit": "reddit",
        "render": "render",
        "sentry": "sentry",
        "stripe": "stripe",
        "supabase": "supabase",
        "todoist": "todoist",
        "tunnel": "cloudflare",
        "vercel": "vercel",
        "webflow": "webflow",
        "x": "x",
        "xcode": "xcode",
        "youtube": "youtube"
    ]

    static let fallbacks: Set<String> = [
        "monday", "granola", "canva", "slack", "playwright", "files", "mac-apps", "weather", "pdf",
        "toolbox", "memory", "whisper", "tinyasr", "speech", "devkit", "browser", "search", "desktop", "telegram-miniapp"
    ]

    static func logo(for id: String) -> BrandLogo? {
        slugs[id].flatMap { BrandLogos.all[$0] }
    }

    private static let paths: [String: CGPath] = BrandLogos.all.compactMapValues { SVGPath.parse($0.path) }

    static func path(for id: String) -> CGPath? {
        slugs[id].flatMap { paths[$0] }
    }
}
