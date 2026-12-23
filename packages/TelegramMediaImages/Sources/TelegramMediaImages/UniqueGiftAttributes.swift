import TelegramCore
import Postbox
import TelegramTheme; import Colors

public extension StarGift.UniqueGift {
    var file: TelegramMediaFile? {
        for attribute in self.attributes {
            inner: switch attribute {
            case .model(_, let file, _, _):
                return file
            default:
                break inner
            }
        }
        return nil
    }
    var pattern: TelegramMediaFile? {
        for attribute in self.attributes {
            inner: switch attribute {
            case let .pattern(_, file, _):
                return file
            default:
                break
            }
        }
        return nil
    }
    var backdrop: [PlatformColor]? {
        for attribute in self.attributes {
            inner: switch attribute {
            case let .backdrop(_, _, innerColor, outerColor, _, _, _):
                return [PlatformColor(UInt32(innerColor)), PlatformColor(UInt32(outerColor))].map { presentation.contentFilter.apply($0) }
            default:
                break inner
            }
        }
        return nil
    }
}
