import Foundation

public struct BopomofoPhoneme:Equatable {
    public enum Category:Int {case initial,medial,final,tone}
    public let symbol:String
    public let category:Category
}

public struct BopomofoSlots:Equatable {
    public var initial:String?
    public var medial:String?
    public var final:String?
    public var tone:String?
    public init() {}
    public var isEmpty:Bool {initial == nil && medial == nil && final == nil && tone == nil}
    public var hasSyllable:Bool {initial != nil || medial != nil || final != nil}
    /// The dictionary also contains standalone phonetic letters (for example
    /// ㄋ and ㄌ). Those entries do not prove a complete Mandarin syllable.
    public var isCompleteSyllable:Bool {
        guard isPlausiblePrefix else {return false}
        return medial != nil || final != nil || initial.map{["ㄓ","ㄔ","ㄕ","ㄖ","ㄗ","ㄘ","ㄙ"].contains($0)} == true
    }
    public var reading:String {[initial,medial,final,tone].compactMap{$0}.joined()}
    public mutating func insert(_ phoneme:BopomofoPhoneme) {
        switch phoneme.category {
        case .initial:initial=phoneme.symbol
        case .medial:medial=phoneme.symbol
        case .final:final=phoneme.symbol
        case .tone:tone=phoneme.symbol
        }
    }
    public var isPlausiblePrefix:Bool {
        guard hasSyllable else {return false}
        if let initial=initial,let medial=medial {
            let allowed:[String:Set<String>] = [
                "ㄅ":["ㄧ","ㄨ"],"ㄆ":["ㄧ","ㄨ"],"ㄇ":["ㄧ","ㄨ"],"ㄈ":["ㄨ"],
                "ㄉ":["ㄧ","ㄨ"],"ㄊ":["ㄧ","ㄨ"],"ㄋ":["ㄧ","ㄨ","ㄩ"],"ㄌ":["ㄧ","ㄨ","ㄩ"],
                "ㄍ":["ㄨ"],"ㄎ":["ㄨ"],"ㄏ":["ㄨ"],"ㄐ":["ㄧ","ㄩ"],"ㄑ":["ㄧ","ㄩ"],"ㄒ":["ㄧ","ㄩ"],
                "ㄓ":["ㄨ"],"ㄔ":["ㄨ"],"ㄕ":["ㄨ"],"ㄖ":["ㄨ"],"ㄗ":["ㄨ"],"ㄘ":["ㄨ"],"ㄙ":["ㄨ"]]
            guard allowed[initial]?.contains(medial)==true else {return false}
        }
        if let medial=medial,let final=final {
            if medial == "ㄧ" && ["ㄛ","ㄟ","ㄦ"].contains(final) {return false}
            if medial == "ㄨ" && ["ㄝ","ㄦ"].contains(final) {return false}
            if medial == "ㄩ" && !["ㄝ","ㄢ","ㄣ","ㄥ"].contains(final) {return false}
        }
        if final == "ㄦ" && (initial != nil || medial != nil) {return false}
        return true
    }
}

public struct PhoneticBuffer:Equatable {
    public private(set) var keys:[Character]=[]
    public init() {}
    public init(_ keys:String) {self.keys=Array(keys)}
    public static let map:[Character:BopomofoPhoneme] = {
        var result:[Character:BopomofoPhoneme]=[:]
        let groups:[(String,[String],BopomofoPhoneme.Category)] = [
            ("1qaz2wsxedcrfv5tgbyhn",["ㄅ","ㄆ","ㄇ","ㄈ","ㄉ","ㄊ","ㄋ","ㄌ","ㄍ","ㄎ","ㄏ","ㄐ","ㄑ","ㄒ","ㄓ","ㄔ","ㄕ","ㄖ","ㄗ","ㄘ","ㄙ"],.initial),
            ("ujm",["ㄧ","ㄨ","ㄩ"],.medial),
            ("8ik,9ol.0p;/-",["ㄚ","ㄛ","ㄜ","ㄝ","ㄞ","ㄟ","ㄠ","ㄡ","ㄢ","ㄣ","ㄤ","ㄥ","ㄦ"],.final),
            ("6347",["ˊ","ˇ","ˋ","˙"],.tone)]
        for (keys,symbols,category) in groups {
            for (key,symbol) in zip(keys,symbols) {result[key]=BopomofoPhoneme(symbol:symbol,category:category)}
        }
        return result
    }()
    public var rawText:String {String(keys)}
    public var slots:BopomofoSlots {
        var result=BopomofoSlots()
        for key in keys {if let p=Self.map[key] {result.insert(p)}}
        return result
    }
    public var allKeysMapped:Bool {keys.allSatisfy{Self.map[$0] != nil}}
    /// A reordered syllable has at most one key for each displayed category.
    /// Repeated categories remain available for slot editing, but cannot by
    /// themselves prove that a numeric/English run was intended as one syllable.
    public var hasUniqueCategories:Bool {
        let categories=keys.compactMap{Self.map[$0]?.category.rawValue}
        return categories.count==keys.count && Set(categories).count==categories.count
    }
    public var strictOrder:Bool {
        var last = -1
        for key in keys {
            guard let p=Self.map[key],p.category.rawValue>last else {return false}
            last=p.category.rawValue
        }
        return true
    }
    public var orderedReading:String? {
        guard allKeysMapped,strictOrder else {return nil}
        return keys.compactMap{Self.map[$0]?.symbol}.joined()
    }
    public mutating func append(_ key:Character) {keys.append(key)}
    public mutating func backspace() {if !keys.isEmpty {keys.removeLast()}}
    /// Deletes one displayed slot, including overwritten keys in that category.
    /// Call only for phonetic editing: literal English still needs raw backspace.
    @discardableResult public mutating func removeLastVisibleSlot() -> Bool {
        guard let category = keys.compactMap({ Self.map[$0]?.category })
            .max(by: { $0.rawValue < $1.rawValue }) else { return false }
        keys.removeAll { Self.map[$0]?.category == category }
        return true
    }
    public mutating func clear() {keys=[]}
    public var hasExplicitTone:Bool {keys.contains{Self.map[$0]?.category == .tone}}
    public var firstASCIILetterIsUppercase:Bool {
        for c in keys where c.isASCII && c.isLetter {return c.isUppercase}
        return false
    }
}
