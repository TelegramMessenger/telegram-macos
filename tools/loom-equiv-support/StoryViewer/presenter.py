def fixture_sources(repo, source, files, destination):
    path = source / files[0]
    source = path.read_text()

    def section(start, end, within=source):
        begin = within.index(start)
        return within[begin:within.index(end, begin)]

    declarations = section("enum StoryTooltip", "public enum StoryViewerLoomLibrary")
    spec = section("    private struct TooltipSpec", "    private struct TooltipDismissal")
    show = section("private func showTooltip(", "            publishState()")
    show = show[show.index("\n\n", show.index("guard let current")): ]
    begin = show.index("                var file: TelegramMediaFile?")
    end = show.index("                hasButton = true", begin)
    show = show[:begin] + "                mediaFile = MenuAnimation.menu_success.file\n" + show[end:]
    show = show.replace("case let .reaction(reaction):", "case .reaction:").replace("            tooltipRevision += 1", "")
    show = show.replace("            tooltipFiles[iconKey] = (mediaFile, colorAnimation)", "")
    show = show.replace("max(120, current.contentRect.width - 20)", "340")

    preview = section("            return .record([", "\n        }", section("private func previewValue(", "private func publishState()"))
    output_fields = section("            let tooltipValue: Value", "            let tooltipDismissalValue")

    def callback(start, end):
        fragment = section(start, end)
        lines = fragment.splitlines()[1:]
        return "\n".join(line.replace("self?.showTooltip", "showTooltip") for line in lines
                         if line.strip().startswith(("let text =", "self?.showTooltip")))

    friends = section("                    guard let peer = story.peer?._asPeer() else { return }", "\n                },",
                      section("                showFriendsTooltip: {", "                showTooltipText: {"))
    friends = friends.split("\n", 1)[1].replace("story.storyItem.isCloseFriends", 'sample == "friends"').replace("story.storyItem.isContacts", 'sample == "contacts"').replace("self?.showTooltip", "showTooltip")
    archive = callback("            let toggleHide:", "            let saveGalleryPremium:")
    premium = callback("            let saveGalleryPremium:", "            let enableStealth:")
    activate = callback("            let enableStealth:", "            let activeStealthMode:")
    active = callback("            let activeStealthMode:", "            let activateMediaArea:").replace("smartTimeleftText(Int(timestamp - context.timestamp))", '"24 minutes"')
    no_views = next(line.strip().replace("self?.showTooltip", "showTooltip") for line in source.splitlines()
                    if "showTooltip(" in line and ("alertNoViews" in line or ".noViews" in line))
    full = f"""
import Foundation
import LoomCore
{declarations}
final class ViewerFixture {{
{spec}
    private var currentTooltip: TooltipSpec?
    let peer = Peer(compactDisplayTitle: "Ada", isChannel: false)
    let entryId = PeerId()
    let tooltipRevision = 1
    func showTooltip(_ source: StoryTooltipSource) {{
{show}
    }}
    func preview() -> Value {{
        let mediaName = "thumbnail"
{preview}
    }}
    func tooltip() -> Value {{
{output_fields}
        return tooltipValue
    }}
    func notice(_ sample: String) {{
        let value = sample == "archive"
        switch sample {{
        case "archive", "unarchive":
{archive}
        case "premium":
{premium}
        case "activate":
{activate}
        case "active":
{active}
        case "noViews":
            {no_views}
        default:
{friends}
        }}
    }}
}}
"""
    destination.mkdir(exist_ok=True)
    output = destination / path.name
    output.write_text(full)
    return [output, path.with_name("Strings+StoriesUI.swift")]
