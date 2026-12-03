import Cocoa
import TelegramCore
#if SHARE
import TelegramThemeShare
#else
import TelegramTheme
#endif

open class CountryItem  {
    public let shortName:String
    public let fullName:String
    public let smallName:String
    public let code:Int
    public init(shortName:String, fullName:String, smallName:String, code:Int) {
        self.shortName = shortName
        self.fullName = fullName
        self.smallName = smallName
        self.code = code
    }
}

open class CountryManager {
    private let smalled:[String:CountryItem]
   
    public init() {
        var smalled:[String:CountryItem] = [String:CountryItem]()
        
        if let resource = Bundle.main.path(forResource: "PhoneCountries", ofType: "txt"), let content = try? String(contentsOfFile: resource) {
            let list = content.components(separatedBy: CharacterSet.newlines)
            for country in list {
                let parameters = country.components(separatedBy: ";")
                if parameters.count == 3 {
                    let fullName = "\(parameters[2]) +\(parameters[0])"
                    let item = CountryItem(shortName: parameters[2], fullName: fullName, smallName: parameters[1], code: parameters[0].nsstring.integerValue)
                    
                    smalled[item.smallName.lowercased()] = item
                }
            }
        }
        
        self.smalled = smalled
    }
    
    open func item(bySmallCountryName countryName: String) -> CountryItem? {
        return smalled[countryName.lowercased()]
    }
}



public func loadCountryCodes() -> [Country] {
    guard let filePath = Bundle.main.path(forResource: "PhoneCountries", ofType: "txt") else {
        return []
    }
    guard let stringData = try? Data(contentsOf: URL(fileURLWithPath: filePath)) else {
        return []
    }
    guard let data = String(data: stringData, encoding: .utf8) else {
        return []
    }
    
    let delimiter = ";"
    let endOfLine = "\n"
    
    var result: [Country] = []
//    var countriesByPrefix: [String: (Country, Country.CountryCode)] = [:]
    
    var currentLocation = data.startIndex
    
    let locale = Locale(identifier: "en-US")
    
    while true {
        guard let codeRange = data.range(of: delimiter, options: [], range: currentLocation ..< data.endIndex) else {
            break
        }
        
        let countryCode = String(data[currentLocation ..< codeRange.lowerBound])
        
        guard let idRange = data.range(of: delimiter, options: [], range: codeRange.upperBound ..< data.endIndex) else {
            break
        }
        
        let countryId = String(data[codeRange.upperBound ..< idRange.lowerBound])
        
        guard let patternRange = data.range(of: delimiter, options: [], range: idRange.upperBound ..< data.endIndex) else {
            break
        }
        
        let pattern = String(data[idRange.upperBound ..< patternRange.lowerBound])
        
        let maybeNameRange = data.range(of: endOfLine, options: [], range: patternRange.upperBound ..< data.endIndex)
        
        let countryName = locale.localizedString(forIdentifier: countryId) ?? ""
        if let _ = Int(countryCode) {
            let code = Country.CountryCode(code: countryCode, prefixes: [], patterns: !pattern.isEmpty ? [pattern] : [])
            let country = Country(id: countryId, name: countryName, localizedName: nil, countryCodes: [code], hidden: false)
            result.append(country)
        }
        
        if let maybeNameRange = maybeNameRange {
            currentLocation = maybeNameRange.upperBound
        } else {
            break
        }
    }
        
    return result
}
