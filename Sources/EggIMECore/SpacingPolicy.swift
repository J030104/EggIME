import Foundation

public enum TextPieceKind:Codable {case chinese,english,literal}
public struct TextPiece:Equatable {
    public var text:String
    public var kind:TextPieceKind
    public var acceptedByTab:Bool
    public init(_ text:String,kind:TextPieceKind,acceptedByTab:Bool=false) {self.text=text;self.kind=kind;self.acceptedByTab=acceptedByTab}
}

public struct SpacingPolicy {
    public var betweenChineseAndEnglish:Bool
    public var afterEnglishCompletion:Bool
    public init(betweenChineseAndEnglish:Bool=false,afterEnglishCompletion:Bool=false) {
        self.betweenChineseAndEnglish=betweenChineseAndEnglish;self.afterEnglishCompletion=afterEnglishCompletion
    }
    public static func isCJK(_ scalar:Unicode.Scalar)->Bool {
        let v=scalar.value
        return (0x3400...0x4dff).contains(v) || (0x4e00...0x9fff).contains(v) || (0x20000...0x2fa1f).contains(v)
            || (0x30000...0x323af).contains(v) || (0xf900...0xfaff).contains(v) || (0x3100...0x312f).contains(v)
            || (0x31a0...0x31bf).contains(v)
    }
    private static func asciiLetterOrNumber(_ s:Unicode.Scalar)->Bool {
        (48...57).contains(s.value) || (65...90).contains(s.value) || (97...122).contains(s.value)
    }
    public func needsSpace(left:String,right:String,previousWasCompletion:Bool=false)->Bool {
        guard let a=left.unicodeScalars.last,let b=right.unicodeScalars.first,
              !CharacterSet.whitespacesAndNewlines.contains(a),!CharacterSet.whitespacesAndNewlines.contains(b) else {return false}
        if afterEnglishCompletion && previousWasCompletion {
            if "!' ),-./:;?]_}".unicodeScalars.contains(b) {return false}
            if Self.asciiLetterOrNumber(b) || Self.isCJK(b) {return true}
        }
        guard betweenChineseAndEnglish else {return false}
        if Self.isCJK(a) && Self.asciiLetterOrNumber(b) {return true}
        if Self.isCJK(b) {
            if Self.asciiLetterOrNumber(a) {return true}
            return "!%),.:;?>]}".unicodeScalars.contains(a)
        }
        return false
    }
    public func join(_ pieces:[TextPiece])->String {
        var result=""
        var previous:TextPiece?
        for piece in pieces where !piece.text.isEmpty {
            if needsSpace(left:result,right:piece.text,previousWasCompletion:previous?.acceptedByTab ?? false) {result += " "}
            result += piece.text;previous=piece
        }
        return result
    }
    public func prefixForInsertion(text:String,hostBefore:String)->String {
        needsSpace(left:hostBefore,right:text) ? " "+text : text
    }
}
