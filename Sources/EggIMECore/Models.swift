import Foundation

public struct CandidateItem: Equatable, Identifiable {
    public let id: Int
    public var text: String
    public var reading: String
    public var annotation: String
    public init(id:Int,text:String,reading:String="",annotation:String="") {
        self.id=id;self.text=text;self.reading=reading;self.annotation=annotation
    }
}

public struct SnippetEntry: Codable, Equatable, Identifiable {
    public var id: UUID
    public var shortcut: String
    public var text: String
    public init(id:UUID=UUID(),shortcut:String,text:String) {self.id=id;self.shortcut=shortcut;self.text=text}
}

public struct IMESettings: Codable, Equatable {
    public var smartModeEnabled = true
    public var autoSpaceBetweenChineseAndEnglish = false
    public var spaceAfterEnglishCompletion = false
    public var bopomofoPriority = true
    public var digitRowAlwaysBopomofo = false
    public var englishOnly = false
    public var englishPassThrough = false
    public var rightArrowAcceptsPrediction = false
    public var engineeringWords = false
    public var loneIIsEnglish = false
    public var llmRerankerEnabled = true
    public var englishUsageMemoryEnabled = true
    public var chineseSelectionMemoryEnabled = true
    public var sentenceMemoryEnabled = false
    public var chinesePredictionEnabled = true
    public var deferredSentenceCommit = true
    public var holdFinishedSentences = false
    public var halfWidthPunctuation = false
    public var optionLiteralOutput = true
    public var simplifiedOutput = false
    public var bopomofoOutput = false
    public var horizontalCandidates = false
    public var candidateKeys = "123456789"
    public var candidateFontSize = 18.0
    public var expandedColumns = 3
    public var englishPredictionCount = 0
    public var spaceOpensCandidates = false
    public var upArrowCyclesCandidates = true
    public var escClearsComposition = true
    public var backtickBehavior = 0
    public var meowBouncerEnabled = false
    public var meowSensitivity = 1
    public var floatingHosts: [String] = []
    public init() {}
}

public enum AppPaths {
    public static var userDirectory:URL {
        FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("EggIME",isDirectory:true)
    }
    public static var resources:URL {
        if let override=ProcessInfo.processInfo.environment["EGGIME_RESOURCES"] {return URL(fileURLWithPath:override)}
        let packaged=Bundle.main.resourceURL?.appendingPathComponent("EggIME_EggIMECore.bundle",isDirectory:true)
        var candidates:[URL]=[]
        if let packaged=packaged {candidates += [packaged,packaged.appendingPathComponent("Contents/Resources")]}
        if let main=Bundle.main.resourceURL {candidates.insert(main,at:0)}
        for base in candidates {
            for candidate in [base,base.appendingPathComponent("Resources",isDirectory:true)] {
                if FileManager.default.fileExists(atPath:candidate.appendingPathComponent("Data/data.txt").path) {return candidate}
            }
        }
        let module=Bundle.module.resourceURL!
        for candidate in [module,module.appendingPathComponent("Resources")] {
            if FileManager.default.fileExists(atPath:candidate.appendingPathComponent("Data/data.txt").path) {return candidate}
        }
        return module
    }
}

public final class SettingsStore {
    public static let shared = SettingsStore(url:AppPaths.userDirectory.appendingPathComponent("settings.json"))
    public private(set) var value:IMESettings
    public var onChange:((IMESettings)->Void)?
    public private(set) var lastSaveError:String?
    private let url:URL
    public init(url:URL) {
        self.url=url
        let defaults=IMESettings()
        if let data=try? Data(contentsOf:url),
           let saved=try? JSONSerialization.jsonObject(with:data) as? [String:Any],
           let defaultData=try? JSONEncoder().encode(defaults),
           var merged=try? JSONSerialization.jsonObject(with:defaultData) as? [String:Any] {
            merged.merge(saved){_,saved in saved}
            // Legacy Shift taps could persist English-only by accident. New saves omit this key.
            if saved["shiftShortcut"] != nil { merged["englishOnly"] = false }
            if let mergedData=try? JSONSerialization.data(withJSONObject:merged),let decoded=try? JSONDecoder().decode(IMESettings.self,from:mergedData) {value=decoded}
            else {value=defaults}
        } else {value=defaults}
    }
    public func update(_ change:(inout IMESettings)->Void) {
        change(&value)
        value.candidateFontSize=min(42,max(16,value.candidateFontSize))
        value.expandedColumns=min(6,max(3,value.expandedColumns))
        value.englishPredictionCount=min(9,max(0,value.englishPredictionCount))
        value.meowSensitivity=min(2,max(0,value.meowSensitivity))
        let keys=Array(value.candidateKeys).filter{$0.isASCII && !$0.isWhitespace}
        let unique=keys.reduce(into:[Character]()){if !$0.contains($1){$0.append($1)}}
        value.candidateKeys=unique.count >= 4 ? String(unique.prefix(15)) : "123456789"
        do {
            try FileManager.default.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true)
            let encoder=JSONEncoder();encoder.outputFormatting=[.prettyPrinted,.sortedKeys]
            try encoder.encode(value).write(to:url,options:.atomic);lastSaveError=nil
        } catch {lastSaveError=error.localizedDescription}
        onChange?(value)
        NotificationCenter.default.post(name:.eggIMESettingsChanged,object:self)
    }
    public func reset() {update{$0=IMESettings()}}
}
public extension Notification.Name {static let eggIMESettingsChanged=Notification.Name("EggIMESettingsChanged")}
