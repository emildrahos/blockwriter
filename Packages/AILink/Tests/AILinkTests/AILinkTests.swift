import Foundation
import Testing
@testable import AILink

@Suite("MCP protocol")
struct MCPServerTests {
    let server = MCPServer(version: "1.0") { ToolReply("\($0.tool) \($0.document ?? "-") \($0.startAt ?? "-")\nžluťoučký") }

    func send(_ json: String) throws -> [String: Any]? {
        guard let reply = server.reply(to: Data(json.utf8)) else { return nil }
        #expect(!reply.contains(0x0A))                          // one message per line
        return try JSONSerialization.jsonObject(with: reply) as? [String: Any]
    }

    func result(_ json: String) throws -> [String: Any] { try #require(try send(json)?["result"] as? [String: Any]) }
    func errorCode(_ json: String) throws -> Int? { (try send(json)?["error"] as? [String: Any])?["code"] as? Int }

    @Test func legacyHandshake() throws {
        let hello = try result(#"{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{}}}"#)
        #expect(hello["protocolVersion"] as? String == "2025-06-18" && hello["resultType"] == nil)
        let newer = try result(#"{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"protocolVersion":"2030-01-01"}}"#)
        #expect(newer["protocolVersion"] as? String == "2025-11-25")
        #expect(try send(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#) == nil)
        #expect(try result(#"{"jsonrpc":"2.0","id":3,"method":"ping"}"#).isEmpty)
    }

    @Test func modernRequests() throws {
        let meta = #""_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28"}"#
        let found = try result(#"{"jsonrpc":"2.0","id":"d","method":"server/discover","params":{\#(meta)}}"#)
        #expect((found["supportedVersions"] as? [String])?.first == "2026-07-28" && found["resultType"] as? String == "complete")
        let tools = try result(#"{"jsonrpc":"2.0","id":1,"method":"tools/list","params":{\#(meta)}}"#)
        #expect(tools["ttlMs"] as? Int == 0 && tools["cacheScope"] as? String == "private" && tools["resultType"] as? String == "complete")
        #expect(try errorCode(#"{"jsonrpc":"2.0","id":1,"method":"tools/list","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"1900-01-01"}}}"#) == -32022)
    }

    @Test func toolsAreCallable() throws {
        let list = try result(#"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#)
        let tools = try #require(list["tools"] as? [[String: Any]])
        #expect(tools.compactMap { $0["name"] as? String } == ["list_documents", "read_document", "read_selection", "read_block", "add_versions", "add_blocks"])
        let changing = tools.filter { ($0["annotations"] as? [String: Any])?["readOnlyHint"] as? Bool != true }
        #expect(changing.compactMap { $0["name"] as? String } == ["add_versions", "add_blocks"])
        let call = try result(#"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"read_document","arguments":{"document":"1","start_at":"ab"}}}"#)
        #expect((call["content"] as? [[String: Any]])?.first?["text"] as? String == "read_document 1 ab\nžluťoučký")
        #expect(call["isError"] as? Bool == false)
    }

    @Test func newVersionsArriveWholeOrNotAtAll() throws {
        let server = MCPServer(version: "1") { call in
            ToolReply(call.versions?.map { "\($0.block)|\($0.rev)|\($0.text)" }.joined() ?? "none", isError: call.onlyDiacritics != true)
        }
        func call(_ arguments: String) throws -> [String: Any] {
            let line = #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"add_versions","arguments":\#(arguments)}}"#
            let reply = try #require(server.reply(to: Data(line.utf8)))
            return try #require((try JSONSerialization.jsonObject(with: reply) as? [String: Any])?["result"] as? [String: Any])
        }
        func text(_ result: [String: Any]) -> String? { (result["content"] as? [[String: Any]])?.first?["text"] as? String }
        let good = try call(#"{"versions":[{"block":"a","rev":"1","text":"kůň\nb"}],"only_diacritics":true}"#)
        #expect(text(good) == "a|1|kůň\nb" && good["isError"] as? Bool == false)
        let bad = try call(#"{"versions":[{"block":"a","rev":"1","text":"x"},{"block":"b","text":"y"}]}"#)
        #expect(text(bad)?.contains("Nothing was changed") == true && bad["isError"] as? Bool == true)
    }

    @Test func newBlocksArrive() throws {
        let server = MCPServer(version: "1") { ToolReply("\($0.tool)|\($0.text ?? "-")|\($0.after ?? "-")|\($0.before ?? "-")") }
        let line = #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"add_blocks","arguments":{"text":"první\n\ndruhý","after":"ab12"}}}"#
        let reply = try #require(server.reply(to: Data(line.utf8)))
        #expect(String(decoding: reply, as: UTF8.self).contains(#"add_blocks|první\n\ndruhý|ab12|-"#))
    }

    @Test func mistakesGetErrorsNotSilence() throws {
        #expect(try errorCode("nonsense") == -32700)
        #expect(try errorCode(#"{"jsonrpc":"2.0","id":1,"method":"nope"}"#) == -32601)
        #expect(try errorCode(#"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"delete_everything"}}"#) == -32602)
        #expect(try errorCode(#"{"jsonrpc":"2.0","id":1}"#) == -32600)
    }
}

@Suite("Socket")
struct SocketTests {
    let path = "/tmp/bw-\(UUID().uuidString.prefix(8)).sock"

    @Test func callsReachTheAppAndBigAnswersComeBack() throws {
        let big = String(repeating: "příliš žluťoučký kůň\n", count: 40_000)
        let listener = try LinkListener(path: path) { ToolReply($0.tool + big) }
        defer { listener.stop() }
        for _ in 0..<5 { #expect(LinkSocket.send(ToolCall(tool: "x"), to: path) == ToolReply("x" + big)) }
        #expect(try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int == 0o600)
    }

    @Test func nobodyListening() throws {
        #expect(LinkSocket.send(ToolCall(tool: "x"), to: path) == nil)
        let listener = try LinkListener(path: path) { _ in ToolReply("") }
        listener.stop()
        #expect(LinkSocket.send(ToolCall(tool: "x"), to: path) == nil)
        #expect(!FileManager.default.fileExists(atPath: path))
    }

    @Test func aSecondCopyDoesNotTakeOver() throws {
        let first = try LinkListener(path: path) { _ in ToolReply("first") }
        defer { first.stop() }
        #expect(throws: LinkListener.Failure.inUse) { try LinkListener(path: path) { _ in ToolReply("second") } }
        #expect(LinkSocket.send(ToolCall(tool: "x"), to: path) == ToolReply("first"))
        #expect(throws: LinkListener.Failure.pathTooLong) {
            try LinkListener(path: "/tmp/" + String(repeating: "x", count: 120)) { _ in ToolReply("") }
        }
    }

    /// A socket file left by a crash doesn't block the next start.
    @Test func leftoverFileIsReplaced() throws {
        FileManager.default.createFile(atPath: path, contents: nil)
        let listener = try LinkListener(path: path) { _ in ToolReply("ok") }
        defer { listener.stop() }
        #expect(LinkSocket.send(ToolCall(tool: "x"), to: path) == ToolReply("ok"))
    }
}
