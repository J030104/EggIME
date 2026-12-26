import Foundation
import Testing
@testable import EggIMECore

@Test func danGanJueTyping() {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let composer = IMEComposer(settings: IMESettings(), userDirectory: directory)
    var output = ""
    composer.onCommit = { output += $0 }
    for (keys, expected) in [
        ("204e03rm,6", "但感覺"), ("204e03rm,62l4", "但感覺到"),
        ("204e03", "204e03"), ("204E03rm,6", "204E03覺"),
        ("204e03kg", "204e03kg"), ("204e03ek4", "204e03個")
    ] {
        for host in [false, true] {
            composer.cancel()
            output = ""
            for key in keys { composer.handle(KeyStroke(.text(String(key)), shift: key.isUppercase)) }
            #expect(composer.snapshot.text == expected, "keys=\\(keys)")
            if host { composer.commitForHost() } else { composer.handle(KeyStroke(.enter)) }
            #expect(output == expected, "keys=\\(keys), host=\\(host)")
        }
    }
}
