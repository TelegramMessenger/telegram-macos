#if canImport(PlatformRasterMac)
import DocumentRecords
import MacPixels
import PlatformRasterMac
import PlatformServices

public extension DocumentPDFPage {
    var image: CGImage { raster.cgImage! }
}
#endif
