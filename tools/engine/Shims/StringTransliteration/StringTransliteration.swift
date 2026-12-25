import Foundation

public func postboxTransformedString(_ string: NSString, _ replaceWithTransliteratedVersion: Bool, _ appendTransliteratedVersion: Bool) -> String {
    let original = string as String
    let stripped = original.applyingTransform(.stripCombiningMarks, reverse: false) ?? original
    guard replaceWithTransliteratedVersion || appendTransliteratedVersion else {
        return stripped
    }
    let latin = stripped.applyingTransform(.toLatin, reverse: false) ?? stripped
    return replaceWithTransliteratedVersion ? latin : stripped + " " + latin
}
