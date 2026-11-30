import Foundation

/// Grammars are separate from intent: forced digit-row phonetics disables
/// automatic numeric/unit protection, while Option/keypad remain literal exits.
enum NumericInputPolicy {
    private static let mantissa = "[+-]?(?:[0-9]+(?:,[0-9]{3})*(?:\\.[0-9]*)?|\\.[0-9]+)"
    private static let numberValue=mantissa+"(?:[eE][+-]?[0-9]+)?"
    private static let completeNumberPattern=try! NSRegularExpression(pattern:"^"+numberValue+"$")
    private static let numberSuffixPattern=try! NSRegularExpression(pattern:"(?:"+numberValue+")$")
    private static let scientificNumberPattern=try! NSRegularExpression(pattern:"^"+mantissa+"[eE][+-]?[0-9]+$")
    private static let scientificPrefixPattern=try! NSRegularExpression(pattern:"^"+mantissa+"[eE][+-]?[0-9]*$")
    private static let numberUnitPattern=try! NSRegularExpression(pattern:"^("+numberValue+")([A-Za-z]+|%)$")
    private static let structuredPrefixPattern=try! NSRegularExpression(pattern:"^[0-9]+(?:[.,/-][0-9]+)*[.,/-]?$")
    private static func matches(_ pattern:NSRegularExpression,_ text:String)->Bool {
        let range=NSRange(text.startIndex...,in:text)
        return pattern.firstMatch(in:text,range:range)?.range==range
    }
    static func isStructuredNumericPrefix(_ text:String)->Bool {
        !text.isEmpty && text.first?.isNumber == true && matches(structuredPrefixPattern,text)
    }
    static func isCompleteNumber(_ text:String)->Bool {matches(completeNumberPattern,text)}
    static func hasNumberSuffix(_ text:String)->Bool {
        let range=NSRange(text.startIndex...,in:text)
        return numberSuffixPattern.firstMatch(in:text,range:range) != nil
    }
    static func isPercentage(_ text:String)->Bool {text.last=="%" && isCompleteNumber(String(text.dropLast()))}
    static func isScientificNumber(_ text:String)->Bool {matches(scientificNumberPattern,text)}
    static func isScientificPrefix(_ text:String)->Bool {matches(scientificPrefixPattern,text)}
    static func acceptsScientificContinuation(_ text:String,adding character:Character)->Bool {
        isScientificPrefix(text+String(character)) && (isScientificPrefix(text) || character=="e" || character=="E")
    }
    /// Measurement/time suffixes use a complete numeric grammar, including an
    /// optional scientific exponent, rather than the first ASCII-letter split.
    static func isNumberWithUnit(_ text:String,allowPartial:Bool=false,alwaysBopomofo:Bool=false)->Bool {
        guard !alwaysBopomofo else {return false}
        let range=NSRange(text.startIndex...,in:text)
        guard let match=numberUnitPattern.firstMatch(in:text,range:range),match.range==range,
              let suffixRange=Range(match.range(at:2),in:text) else {return false}
        let suffix=String(text[suffixRange]).lowercased()
        let units=["kg","km","cm","mm","mg","ms","hz","khz","mhz","ghz","fps","px","am","pm","%"]
        return allowPartial ? units.contains(where:{$0.hasPrefix(suffix)}) : units.contains(suffix)
    }
    static func alphanumericPrefix(_ text:String)->String? {
        guard let boundary=text.firstIndex(where:{$0.isNumber}) else {return nil}
        let prefix=String(text[..<boundary]),suffix=text[boundary...]
        guard !prefix.isEmpty,prefix.allSatisfy({$0.isASCII && $0.isLetter}),
              suffix.filter({$0.isNumber}).count>=2,
              suffix.allSatisfy({$0.isNumber || ".,/-".contains($0)}) else {return nil}
        return prefix
    }
    static func isLiteralPrefix(_ text:String,alwaysBopomofo:Bool)->Bool {
        guard !alwaysBopomofo else {return false}
        return isScientificNumber(text) || isNumberWithUnit(text) ||
            (text.first?.isNumber == true && text.allSatisfy({$0.isNumber || ".,/-".contains($0)}))
    }
    static func isLiteralRun(_ text:String,alwaysBopomofo:Bool,allowUnorderedBopomofo:Bool=true)->Bool {
        guard !alwaysBopomofo,!text.isEmpty else {return false}
        if isScientificPrefix(text) || isPercentage(text) {return true}
        guard text.first?.isNumber == true,text.allSatisfy({$0.isNumber || ".,/-".contains($0)}) else {return false}
        let phonetic=PhoneticBuffer(text)
        let validOrder=phonetic.strictOrder || (allowUnorderedBopomofo && phonetic.hasUniqueCategories)
        return !phonetic.allKeysMapped || !validOrder || !phonetic.slots.isPlausiblePrefix
    }
}
