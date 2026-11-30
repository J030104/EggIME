import Foundation

/// Detects only the events explicitly passed by the IME; it installs no global event tap.
public final class MeowBouncer {
    public var sensitivity: Int {
        didSet { if !(0...2).contains(sensitivity) { sensitivity = 1 } }
    }
    public private(set) var isLocked = false
    private var keystrokeTimes: [TimeInterval] = []
    private var firstAutorepeat: TimeInterval?
    private var lastAutorepeat: TimeInterval?

    public static let safeKeyCodes: Set<UInt16> = [0x7b, 0x7c, 0x7d, 0x7e, 0x73, 0x77, 0x74, 0x79]
    public static let destructiveKeyCodes: Set<UInt16> = [0x33, 0x75]

    public init(sensitivity: Int = 1) {
        self.sensitivity = (0...2).contains(sensitivity) ? sensitivity : 1
    }

    @discardableResult
    public func record(keyCode: UInt16, isRepeat: Bool, timestamp: TimeInterval) -> Bool {
        if isLocked { return true }
        if Self.safeKeyCodes.contains(keyCode) { return false }
        if isRepeat {
            if firstAutorepeat == nil || lastAutorepeat.map({ timestamp - $0 > 0.5 }) == true {
                firstAutorepeat = timestamp
            }
            lastAutorepeat = timestamp
            let destructive = Self.destructiveKeyCodes.contains(keyCode)
            let duration = destructive ? [0.0, 1.5, 3.0][sensitivity] : [1.5, 3.0, 5.0][sensitivity]
            if let firstAutorepeat, timestamp - firstAutorepeat >= duration { isLocked = true }
        } else {
            firstAutorepeat = nil
            lastAutorepeat = nil
            keystrokeTimes.append(timestamp)
            while let first = keystrokeTimes.first, timestamp - first > 0.5 { keystrokeTimes.removeFirst() }
            if keystrokeTimes.count >= [10, 15, 25][sensitivity] { isLocked = true }
        }
        return isLocked
    }

    public func unlock() {
        isLocked = false
        keystrokeTimes.removeAll(keepingCapacity: true)
        firstAutorepeat = nil
        lastAutorepeat = nil
    }
}
