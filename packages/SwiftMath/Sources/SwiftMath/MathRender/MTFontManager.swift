
//
//  Created by Mike Griebling on 2022-12-31.
//  Translated from an Objective-C implementation by Kostub Deshmukh.
//
//  This software may be modified and distributed under the terms of the
//  MIT license. See the LICENSE file for details.
//

import Foundation

public class MTFontManager {
    
    static public private(set) var manager: MTFontManager = {
        MTFontManager()
    }()
    
    let kDefaultFontSize = CGFloat(20)
    
    static var fontManager : MTFontManager {
        return manager
    }

    public init() { }

    private let lock = NSLock()
    private var nameToFontMap = [String: MTFont]()

    private func cachedFont(named name: String, size: CGFloat) -> MTFont {
        lock.lock()
        defer { lock.unlock() }
        if let font = nameToFontMap[name] { return font }
        let font = MTFont(fontWithName: name, size: size)
        nameToFontMap[name] = font
        return font
    }

    public func font(withName name: String, size: CGFloat) -> MTFont? {
        let font = cachedFont(named: name, size: size)
        return font.fontSize == size ? font : font.copy(withSize: size)
    }

    public func latinModernFont(withSize size:CGFloat) -> MTFont? {
        MTFontManager.fontManager.font(withName: "latinmodern-math", size: size)
    }
    
    public var defaultFont: MTFont? {
        MTFontManager.fontManager.latinModernFont(withSize: kDefaultFontSize)
    }


}
