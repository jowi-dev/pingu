import Foundation
import PinguCore
import Testing

@Suite struct ForwardConfigTests {
    func parse(_ json: String) throws -> PinguConfig {
        try PinguConfig.parse(Data(json.utf8))
    }

    @Test func parsesCommandAndWebhookEntries() throws {
        let config = try parse(
            #"{"forward":[{"command":"say hi"},{"webhook":"https://example.com/hook","events":["error","job_done"]}]}"#)
        #expect(
            config.forwards == [
                Forward(target: .command("say hi")),
                Forward(target: .webhook(URL(string: "https://example.com/hook")!), kinds: [.error, .jobDone]),
            ])
        #expect(config.warnings.isEmpty)
    }

    @Test func ignoresUnknownKindsInEntryEvents() throws {
        let config = try parse(#"{"forward":[{"command":"x","events":["error","made_up"]}]}"#)
        #expect(config.forwards == [Forward(target: .command("x"), kinds: [.error])])
        #expect(config.warnings.isEmpty)
    }

    @Test(arguments: [
        (#""not an object""#, "is not an object"),
        (#"{"command":"x","webhook":"http://a"}"#, "has both command and webhook"),
        (#"{"events":["error"]}"#, "has neither command nor webhook"),
        (#"{"command":3}"#, "command is not a string"),
        (#"{"webhook":true}"#, "webhook is not a string"),
        (#"{"command":""}"#, "command is empty"),
        (#"{"webhook":"not a url"}"#, "webhook is not an http or https URL"),
        (#"{"webhook":"ftp://example.com"}"#, "webhook is not an http or https URL"),
        (#"{"command":"x","events":"error"}"#, "events is not a list of strings"),
        (#"{"command":"x","events":[1]}"#, "events is not a list of strings"),
    ])
    func skipsInvalidEntryWithWarning(entry: String, reason: String) throws {
        let config = try parse(
            #"{"repeat_window_seconds":7,"forward":[{"command":"good"},"# + entry + #",{"webhook":"http://127.0.0.1:9/x"}]}"#)
        #expect(
            config.forwards == [
                Forward(target: .command("good")),
                Forward(target: .webhook(URL(string: "http://127.0.0.1:9/x")!)),
            ])
        #expect(config.repeatWindowSeconds == 7, "other settings still load")
        #expect(config.warnings == ["forward[1] skipped: \(reason)"])
    }

    @Test func nonListForwardMakesConfigInvalid() {
        #expect(throws: PinguConfig.LoadError.invalidValue(key: "forward")) {
            try parse(#"{"forward":{"command":"x"}}"#)
        }
    }

    @Test func loadKeepsWarningsWithConfig() throws {
        let dir = try TemporaryDirectory()
        let url = dir.url.appendingPathComponent("config.json")
        try Data(#"{"forward":[{"command":""},{"command":"ok"}]}"#.utf8).write(to: url)
        let (config, error) = PinguConfig.load(from: url)
        #expect(error == nil)
        #expect(config.forwards == [Forward(target: .command("ok"))])
        #expect(config.warnings == ["forward[0] skipped: command is empty"])
    }
}
