import ImageIO
import CoreServices
import FoundationUtils
import ObjcUtils

public extension CGImage {
    func saveToFile(_ path:String) -> Bool {
//        var randomId: Int64 = 0
//        arc4random_buf(&randomId, 8)
//        let path = NSTemporaryDirectory() + "\(randomId)"
        let url = URL(fileURLWithPath: path)
        
        
        
        if let colorDestination = CGImageDestinationCreateWithURL(url as CFURL, kUTTypePNG, 1, nil) {
            
                        
            let colorQuality: Float = 0.8
            
            let options = NSMutableDictionary()
            options.setObject(colorQuality as NSNumber, forKey: kCGImageDestinationLossyCompressionQuality as NSString)
            
            
            
            CGImageDestinationAddImage(colorDestination, self, nil)
            if CGImageDestinationFinalize(colorDestination) {
                return true
            }
        }
        return false
    }
    
    var blurred: CGImage {
        
        let thumbnailImage: CGImage = self
        
        let thumbnailContextSize = thumbnailImage.size.multipliedByScreenScale()
        
        let thumbnailContextSmallSize = thumbnailContextSize.aspectFitted(NSMakeSize(50, 50))
        
        let thumbnailContext = CGContext.bitmap(size: thumbnailContextSmallSize, scale: 1.0)
        
        
        
        thumbnailContext.withContext { ctx in
            ctx.interpolationQuality = .none
            ctx.draw(thumbnailImage, in: CGRect(origin: CGPoint(), size: thumbnailContextSmallSize))
        }
        
        telegramFastBlurMore(Int32(thumbnailContextSmallSize.width), Int32(thumbnailContextSmallSize.height), Int32(thumbnailContext.bytesPerRow), thumbnailContext.data!)
        
        return thumbnailContext.makeImage()!
    }
}
