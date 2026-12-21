import Foundation
import Security
import CommonCrypto

internal func evaluateApiData() -> String? {
    var rawStaticCode: SecStaticCode? = nil
    var result = SecStaticCodeCreateWithPath(URL(fileURLWithPath: Bundle.main.bundlePath) as CFURL, [], &rawStaticCode)
   
    guard result == 0, let staticCode = rawStaticCode else {
        return nil
    }
    
    var dictionary: CFDictionary? = nil
    
    let flags: SecCSFlags = SecCSFlags(rawValue: kSecCSSigningInformation);
    
    result = SecCodeCopySigningInformation(staticCode, flags, &dictionary)
    
    guard result == 0, let info = dictionary as? [String: Any] else {
        return nil
    }
    
    guard let rawTrast = info[kSecCodeInfoTrust as String] else {
        return nil
    }
    
    guard let _ = info[kSecCodeInfoIdentifier as String] else {
        return nil
    }
    
    let trust = (rawTrast as! SecTrust)
    let certsCount = SecTrustGetCertificateCount(trust)
    var certsData: Data = Data()
    
    for i in 0 ..< certsCount {
        if let cert = SecTrustGetCertificateAtIndex(trust, i) {
            certsData.append(SecCertificateCopyData(cert) as Data)
        } else {
            return nil
        }
    }
    var digest = [UInt8](repeating: 0, count:Int(CC_SHA1_DIGEST_LENGTH))
    let certsBytes = [UInt8](certsData)
    _ = CC_SHA1(certsBytes, CC_LONG(certsBytes.count), &digest)
    let hexBytes = digest.map { String(format: "%02hhx", $0) }
    return hexBytes.joined()
}
