import Foundation

public enum KeyAction:Equatable {
    case text(String),enter,tab,backspace,deleteForward,left,right,up,down,home,end,pageUp,pageDown,escape
}
public struct KeyStroke:Equatable {
    public var action:KeyAction
    public var keyCode:UInt16
    public var shift:Bool
    public var control:Bool
    public var option:Bool
    public var command:Bool
    public var capsLock:Bool
    public var isRepeat:Bool
    public var timestamp:TimeInterval
    public init(_ action:KeyAction,keyCode:UInt16=0,shift:Bool=false,control:Bool=false,option:Bool=false,command:Bool=false,capsLock:Bool=false,isRepeat:Bool=false,timestamp:TimeInterval=ProcessInfo.processInfo.systemUptime) {
        self.action=action;self.keyCode=keyCode;self.shift=shift;self.control=control;self.option=option;self.command=command;self.capsLock=capsLock;self.isRepeat=isRepeat;self.timestamp=timestamp
    }
}
public struct CompositionSnapshot {
    public var text:String
    public var cursorUTF16:Int
    public var prediction:String
    public var bopomofo:String
    public var candidates:[CandidateItem]
    public var selectedCandidate:Int
    public var expanded:Bool
    public var isLocked:Bool
    public init(text:String="",cursorUTF16:Int=0,prediction:String="",bopomofo:String="",candidates:[CandidateItem]=[],selectedCandidate:Int=0,expanded:Bool=false,isLocked:Bool=false) {
        self.text=text;self.cursorUTF16=cursorUTF16;self.prediction=prediction;self.bopomofo=bopomofo;self.candidates=candidates;self.selectedCandidate=selectedCandidate;self.expanded=expanded;self.isLocked=isLocked
    }
}
