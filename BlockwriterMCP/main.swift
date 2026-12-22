import Foundation

// blockwriter-mcp: started by an AI app (Claude Desktop through the extension in ClaudeExtension/),
// lives in Blockwriter.app/Contents/Helpers. Speaks MCP on stdin/stdout and passes tool calls
// to the running app. It must work without the app: AI apps start it at launch.

signal(SIGPIPE, SIG_IGN)
let version = Bundle(url: Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent())?
    .infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
let path = LinkSocket.path(bundleID: "com.emildrahos.blockwriter")
let server = MCPServer(version: version) { call in
    LinkSocket.send(call, to: path) ?? ToolReply(
        "Blockwriter can't be reached. Ask the user to open Blockwriter with the document, and to check that "
            + "Settings ▸ AI Access ▸ \"Let AI apps read open documents\" is turned on.", isError: true)
}
while let line = readLine() {
    guard !line.isEmpty, let reply = server.reply(to: Data(line.utf8)) else { continue }
    FileHandle.standardOutput.write(reply + Data([0x0A]))
}
