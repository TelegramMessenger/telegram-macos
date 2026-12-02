import Cocoa
import Foundation
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import TgVoipWebrtc
import CallsUI
import Localization
import TelegramCallsCore
import TelegramContext
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils

public struct VoiceChatTile {
    public fileprivate(set) var rect: NSRect
    public fileprivate(set) var index: Int
    
    public var bestQuality: PresentationGroupCallRequestedVideo.Quality {
        let option = max(rect.width, rect.height)
        if option > 500 {
            return .full
        } else if option > 160 {
            return .medium
        } else {
            return .thumbnail
        }
    }
}


public func tileViews(_ count: Int, isFullscreen: Bool, frameSize: NSSize, pinnedIndex: Int? = nil) -> [VoiceChatTile] {
    
    var tiles:[VoiceChatTile] = []
    let minSize: NSSize = NSMakeSize(240, 135)
    
    func optimalCellSize(_ size: NSSize, count: Int) -> (size: NSSize, cols: Int, rows: Int) {
        var size: NSSize = frameSize
        var cols: Int = 2
        while true {
            if count == 0 {
                return (size: size, cols: 0, rows: 0)
            } else if count == 1 {
                return (size: size, cols: 1, rows: 1)
            } else if count == 2 {
                if !isFullscreen {
                    return (size: NSMakeSize(frameSize.width / 2, frameSize.height), cols: 2, rows: 1)
                } else {
                    return (size: NSMakeSize(frameSize.width, frameSize.height / 2), cols: 1, rows: 2)
                }
            } else {
                if size.width / size.height > 2 {
                    cols += Int(floor(size.width / size.height / 3.0))
                }
                
                var rows: Int = Int(ceil(Float(count) / Float(cols)))
                if floor(frameSize.height / CGFloat(rows)) <= minSize.height {
                    cols = Int(max(floor(frameSize.width / minSize.width), 2))
                    rows = Int(ceil(Float(count) / Float(cols)))
                    var height = minSize.height
                    if CGFloat(rows) * minSize.height < frameSize.height {
                        height = frameSize.height / CGFloat(rows)
                    }
                    return (size: NSMakeSize(frameSize.width / CGFloat(cols), height), cols: cols, rows: rows)
                }
                if floor(CGFloat(rows) * size.height) > floor(frameSize.height) {
                    size = NSMakeSize(frameSize.width / CGFloat(cols), frameSize.height / CGFloat(rows))
                } else {
                    size = NSMakeSize(frameSize.width / CGFloat(cols), frameSize.height / CGFloat(rows))
                    return (size: size, cols: cols, rows: rows)
                }
            }
        }
    }
    
    var data = optimalCellSize(frameSize, count: count)
    data.size = NSMakeSize(floor(data.size.width), floor(data.size.height))
    
    var point: CGPoint = .zero
    var index: Int = 0
    let inset: CGFloat = 5
    let insetSize = NSMakeSize(floor(CGFloat((data.cols - 1) * 5) / CGFloat(data.cols)), floor(CGFloat((data.rows - 1) * 5) / CGFloat(data.rows)))

    
    let firstIsSuperior = data.rows * data.cols > count && data.cols == 2
    
    if data.rows * data.cols > count && data.cols == 2 {
        tiles.append(.init(rect: CGRect(origin: point, size: CGSize(width: frameSize.width, height: data.size.height - insetSize.height)), index: index))
        point.y += (data.size.height - insetSize.height) + inset
        index += 1
    }
    
    for _ in 0 ..< data.rows {
        for _ in 0 ..< data.cols {
            if index < count {
                let size = (data.size - insetSize)
                tiles.append(.init(rect: CGRect(origin: point, size: size), index: index))
                point.x += size.width + inset
                index += 1
            }
        }
        point.x = 0
        point.y += data.size.height - insetSize.height + inset
    }
    
    let getPos:(Int) -> (col: Int, row: Int) = { index in
        
        if index == 0 {
            return (col: 0, row: 0)
        }
        
        let index = index
        
        let row = Int(floor(Float(index) / Float(data.cols)))
        
        
        if data.rows * data.cols > count && data.cols <= 2 {
            let col = (index - 1) % data.cols
            return (col: col, row: col == 0 ? row + 1 : row)
        } else {
            return (col: index % data.cols, row: row)
        }
    }
    
    if let pinnedIndex = pinnedIndex {
        let pinnedPos = getPos(pinnedIndex)
        for i in 0 ..< tiles.count {
            let pos = getPos(i)
            var tile = tiles[i]
            
            let farAway = (col: CGFloat(pos.col - pinnedPos.col), row: CGFloat(pos.row - pinnedPos.row))
            
            if i == pinnedIndex {
                tile.rect = frameSize.bounds
            } else {
                var x: CGFloat = 0
                var y: CGFloat = 0
                
                if i == 0 && firstIsSuperior {
                    x = 0
                } else {
                    x += farAway.col * frameSize.width
                    x += max(0, farAway.col - 1) * inset
                }
                y += farAway.row * frameSize.height
                y += max(0, farAway.row - 1) * inset

                tile.rect = CGRect(origin: CGPoint(x: x, y: y), size: frameSize)
            }
            tiles[i] = tile
        }
    }
    
    return tiles
}

