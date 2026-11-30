import Testing
@testable import EggIMECore

@Test func visibleSlotDeletionRemovesOverwrittenCategoryWithoutResurrection() {
    var buffer = PhoneticBuffer("sffdddf")
    #expect(buffer.rawText == "sffdddf")
    #expect(buffer.slots.reading == "ㄑ")
    let removed1 = buffer.removeLastVisibleSlot()
    #expect(removed1)
    #expect(buffer.keys.isEmpty)
    #expect(buffer.slots.isEmpty)
    let removed2 = buffer.removeLastVisibleSlot()
    #expect(!removed2)
}

@Test func visibleSlotDeletionUsesDisplayOrderForUnorderedRawKeys() {
    var buffer = PhoneticBuffer("kkkuuufff")
    #expect(buffer.slots.reading == "ㄑㄧㄜ")
    let removed3 = buffer.removeLastVisibleSlot()
    #expect(removed3)
    #expect(buffer.rawText == "uuufff")
    #expect(buffer.slots.reading == "ㄑㄧ")
    let removed4 = buffer.removeLastVisibleSlot()
    #expect(removed4)
    #expect(buffer.rawText == "fff")
    #expect(buffer.slots.reading == "ㄑ")
    let removed5 = buffer.removeLastVisibleSlot()
    #expect(removed5)
    #expect(buffer.rawText.isEmpty)
    let removed6 = buffer.removeLastVisibleSlot()
    #expect(!removed6)
}

@Test func visibleSlotDeletionRemovesEveryToneKeyFirst() {
    var buffer = PhoneticBuffer("su363")
    #expect(buffer.slots.reading == "ㄋㄧˇ")
    let removed7 = buffer.removeLastVisibleSlot()
    #expect(removed7)
    #expect(buffer.rawText == "su")
    #expect(buffer.slots.reading == "ㄋㄧ")
}

@Test func visibleSlotDeletionLeavesOtherCategoriesOriginalKeysIntact() {
    var buffer = PhoneticBuffer("fmfmfm")
    let removed8 = buffer.removeLastVisibleSlot()
    #expect(removed8)
    #expect(buffer.rawText == "fff")
    #expect(buffer.slots.reading == "ㄑ")
}

@Test func rawBackspaceStillEditsLiteralHistoryOneKeyAtATime() {
    var buffer = PhoneticBuffer("hello")
    buffer.backspace()
    #expect(buffer.rawText == "hell")
    var repeated = PhoneticBuffer("ssss")
    repeated.backspace()
    #expect(repeated.rawText == "sss")
}

@Test func visibleSlotDeletionDoesNotDropUnmappedLiteralCharacters() {
    var buffer = PhoneticBuffer("A?ssuu")
    let removed9 = buffer.removeLastVisibleSlot()
    #expect(removed9)
    #expect(buffer.rawText == "A?ss")
    let removed10 = buffer.removeLastVisibleSlot()
    #expect(removed10)
    #expect(buffer.rawText == "A?")
    let removed11 = buffer.removeLastVisibleSlot()
    #expect(!removed11)
    #expect(buffer.rawText == "A?")
}
