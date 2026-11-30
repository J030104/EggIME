import Testing
@testable import EggIMECore

struct SpacingAndPhoneticsTests {
    @Test func testDefaultNeverAddsImplicitSpaces() {
        let policy=SpacingPolicy()
        #expect(policy.join([TextPiece("中文",kind:.chinese),TextPiece("hello",kind:.english,acceptedByTab:true),TextPiece("世界",kind:.chinese)]) == "中文hello世界")
        #expect(policy.join([TextPiece("hello",kind:.english,acceptedByTab:true),TextPiece("world",kind:.english)]) == "helloworld")
        #expect(policy.prefixForInsertion(text:"word",hostBefore:"𠀀") == "word")
    }
    @Test func testTwoPoliciesAreIndependentAndManualSpacesSurvive() {
        let cjk=SpacingPolicy(betweenChineseAndEnglish:true)
        #expect(cjk.join([TextPiece("下午",kind:.chinese),TextPiece("3",kind:.literal),TextPiece("點",kind:.chinese)]) == "下午 3 點")
        #expect(cjk.prefixForInsertion(text:"word",hostBefore:"𠀀") == " word")
        let tab=SpacingPolicy(afterEnglishCompletion:true)
        #expect(tab.join([TextPiece("hello",kind:.english,acceptedByTab:true),TextPiece("world",kind:.english)]) == "hello world")
        #expect(tab.join([TextPiece("hello",kind:.english,acceptedByTab:true),TextPiece(",",kind:.literal)]) == "hello,")
        #expect(tab.join([TextPiece("hello",kind:.english),TextPiece("  ",kind:.literal),TextPiece("world",kind:.english)]) == "hello  world")
    }
    @Test func testSlotsPreserveRawOrderButReplaceSameCategory() {
        let p=PhoneticBuffer("sf")
        #expect(p.rawText == "sf")
        #expect(p.slots.reading == "ㄑ")
        #expect(!p.strictOrder)
        #expect(PhoneticBuffer("su3").orderedReading == "ㄋㄧˇ")
        #expect(PhoneticBuffer("x7k").slots.reading == "ㄌㄜ˙")
        #expect(!PhoneticBuffer("x7k").strictOrder)
        #expect(PhoneticBuffer("fm").slots.reading == "ㄑㄩ")
        #expect(PhoneticBuffer("fm").slots.isPlausiblePrefix)
        #expect(!PhoneticBuffer("cm").slots.isPlausiblePrefix)
    }
}
