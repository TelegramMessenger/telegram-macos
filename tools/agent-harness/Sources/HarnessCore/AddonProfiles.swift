import Foundation

public struct AddonProfile: Equatable {
    public let id: String
    public let title: String
    public let symbol: String
    public let summary: String
    public let picks: [String]
    public let apps: [String]
}

public enum AddonProfiles {
    public static let all: [AddonProfile] = [
        AddonProfile(id: "apple", title: CoreL10n.tr("addonProfiles.apple.developer"), symbol: "hammer.fill", summary: CoreL10n.tr("addonProfiles.build.test.and.fix.ios.and.macos.apps"), picks: ["xcode", HarnessPlugins.devkitId, "github", "sentry", "files"], apps: ["Xcode"]),
        AddonProfile(id: "web", title: CoreL10n.tr("addonProfiles.web.developer"), symbol: "globe", summary: CoreL10n.tr("addonProfiles.write.run.and.deploy.sites.and.web.apps"), picks: [HarnessPlugins.devkitId, HarnessPlugins.browserId, "playwright", "github", "vercel", "supabase"], apps: ["Visual Studio Code", "Cursor", "Zed", "WebStorm"]),
        AddonProfile(id: "backend", title: CoreL10n.tr("addonProfiles.backend.devops"), symbol: "server.rack", summary: CoreL10n.tr("addonProfiles.servers.databases.deploys.and.incidents"), picks: [HarnessPlugins.devkitId, "github", "sentry", "cloudflare", "fly", "railway", "render", "tunnel"], apps: ["Docker", "OrbStack", "Postico 2", "TablePlus"]),
        AddonProfile(id: "design", title: CoreL10n.tr("addonProfiles.designer"), symbol: "paintpalette.fill", summary: CoreL10n.tr("addonProfiles.read.designs.make.assets.and.3d"), picks: ["figma", "canva", HarnessPlugins.browserId, "blender", "webflow"], apps: ["Figma", "Sketch", "Blender", "Affinity Designer 2", "Pixelmator Pro"]),
        AddonProfile(id: "writer", title: CoreL10n.tr("addonProfiles.writer.marketing"), symbol: "pencil.line", summary: CoreL10n.tr("addonProfiles.draft.publish.and.track.posts.and.documents"), picks: [HarnessPlugins.officeId, "notion", HarnessPlugins.browserId, "x", "bluesky", "youtube"], apps: ["Pages", "Microsoft Word", "Ulysses", "iA Writer"]),
        AddonProfile(id: "research", title: CoreL10n.tr("addonProfiles.researcher.student"), symbol: "graduationcap.fill", summary: CoreL10n.tr("addonProfiles.read.papers.search.the.web.and.your.documents"), picks: [HarnessPlugins.searchId, "pdf", HarnessPlugins.officeId, HarnessPlugins.browserId, "youtube", "huggingface"], apps: ["Zotero", "Obsidian", "Anki"]),
        AddonProfile(id: "data", title: CoreL10n.tr("addonProfiles.data.analytics"), symbol: "chart.bar.xaxis", summary: CoreL10n.tr("addonProfiles.query.clean.and.chart.data"), picks: [HarnessPlugins.devkitId, HarnessPlugins.officeId, "supabase", "airtable", "huggingface"], apps: ["Microsoft Excel", "Numbers", "DataGrip", "Tableau"]),
        AddonProfile(id: "manager", title: CoreL10n.tr("addonProfiles.founder.manager"), symbol: "briefcase.fill", summary: CoreL10n.tr("addonProfiles.mail.calendar.tasks.and.team.tools"), picks: ["gmail", "calendar", "linear", "notion", "slack", "atlassian", "granola"], apps: ["Slack", "Linear", "Notion", "Microsoft Teams"]),
        AddonProfile(id: "everyday", title: CoreL10n.tr("addonProfiles.everyday"), symbol: "house.fill", summary: CoreL10n.tr("addonProfiles.voice.reminders.weather.and.files"), picks: ["whisper", HarnessPlugins.speechId, "calendar", "todoist", "weather", "pdf"], apps: [])
    ]

    public static func profile(_ id: String) -> AddonProfile? {
        return all.first { $0.id == id }
    }

    public static func picks(for ids: [String]) -> [String] {
        var seen = Set<String>()
        return ids.compactMap(profile).flatMap(\.picks).filter { seen.insert($0).inserted }
    }

    public static func detected(applications: [URL] = defaultApplicationFolders) -> [(profile: String, app: String)] {
        let manager = FileManager.default
        let installed = Set(applications.flatMap { folder in
            ((try? manager.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasSuffix(".app") }.map { String($0.dropLast(4)) }
        })
        return all.compactMap { profile in
            profile.apps.first(where: installed.contains).map { (profile.id, $0) }
        }
    }

    public static var defaultApplicationFolders: [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [URL(fileURLWithPath: "/Applications"), home.appendingPathComponent("Applications")]
    }
}
