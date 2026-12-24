import Foundation
import TelegramCore

package func spacingBetweenBlocks(upper: InstantPageBlock?, lower: InstantPageBlock?) -> CGFloat {
    if let upper, let lower {
        switch (upper, lower) {
        case (_, .cover), (_, .channelBanner), (.details, .details), (.relatedArticles, _), (_, .anchor): return 0.0
        case (.divider, _), (_, .divider): return 16.0
        case (_, .blockQuote), (.blockQuote, _): return 11.0
        case (_, .unsupported), (.unsupported, _): return 4.0
        case (_, .pullQuote), (.pullQuote, _): return 14.0
        case (.kicker, .title), (.cover, .title): return 16.0
        case (_, .title): return 20.0
        case (.title, .authorDate), (.subtitle, .authorDate): return 18.0
        case (_, .authorDate): return 20.0
        case (.title, .paragraph), (.authorDate, .paragraph): return 34.0
        case (.heading, .heading): return 8.0
        case (.heading, .paragraph): return 12.0
        case (.header, .paragraph), (.subheader, .paragraph): return 14.0
        case (.list, .paragraph), (.paragraph, .list): return 14.0
        case (.formula, .paragraph), (.paragraph, .formula): return 19.0
        case (.paragraph, .paragraph): return 2.0
        case (.paragraph, .heading): return 20.0
        case (.title, .formula), (.authorDate, .formula): return 34.0
        case (.header, .formula), (.subheader, .formula), (.heading, .formula): return 10.0
        case (.list, .formula): return 31.0
        case (_, .formula): return 20.0
        case (.title, .list), (.authorDate, .list): return 34.0
        case (.header, .list), (.subheader, .list), (.heading, .list): return 31.0
        case (.preformatted, _), (_, .preformatted): return 12.0
        case (.formula, .list): return 10.0
        case (_, .list): return 10.0
        case (_, .header), (_, .subheader), (_, .heading): return 32.0
        case (.buttonRow, .buttonRow): return 6.0
        case (_, .buttonRow), (.buttonRow, _): return 10.0
        default:
            return 20.0
        }
    }
    if let lower {
        switch lower {
        case .cover, .channelBanner, .details, .anchor: return 0.0
        default: break
        }
        switch lower {
        case .heading: return 6.0
        case .table: return 10.0
        case .image, .video, .collage, .slideshow: return 0.0
        default: return 5.0
        }
    }
    switch upper {
    case nil, .relatedArticles?: return 0.0
    case .thinking?: return 2.0
    case .image?, .video?, .collage?, .slideshow?: return 0.0
    default: return 5.0
    }
}
