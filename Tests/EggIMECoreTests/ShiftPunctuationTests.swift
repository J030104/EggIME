import Foundation
import Testing
@testable import EggIMECore

@Test func shiftCommaAndPeriodAreFullWidth() {
    for halfWidth in [false,true] {
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {try? FileManager.default.removeItem(at:folder)}
        var settings=IMESettings();settings.llmRerankerEnabled=false;settings.halfWidthPunctuation=halfWidth
        let composer=IMEComposer(settings:settings,userDirectory:folder)
        var output="";composer.onCommit={output += $0}
        for char in "su3cl3" {_=composer.handle(KeyStroke(.text(String(char))))}
        _=composer.handle(KeyStroke(.text("<"),keyCode:43,shift:true))
        for char in "Hello" {_=composer.handle(KeyStroke(.text(String(char))))}
        _=composer.handle(KeyStroke(.text(">"),keyCode:47,shift:true))
        _=composer.handle(KeyStroke(.enter))
        #expect(output=="你好，Hello。")
    }
}
