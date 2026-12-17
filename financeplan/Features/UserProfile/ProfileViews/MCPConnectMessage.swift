import Foundation

/// The setup text for an assistant that builds its own MCP connector, such as
/// Muse. Same wording as the web's `museMessage` (norviq-web-v2 `connect.ts`).
///
/// The message never holds a key: it tells the assistant to ask for one through
/// its secure credential prompt. iOS cannot mint keys, so there is none to leak
/// here anyway, but keep the builder key-free so it stays safe to share.
nonisolated enum MCPConnectMessage {
  static let endpoint = "https://mcp.norviq.org/mcp"

  /// The public connection guide on the web, for "Learn more". `from=app` marks
  /// a visit from the app, like every app guide link: a guide page shows no
  /// pricing link when opened that way (App Store 3.1.1).
  static let guideURL = URL(string: "https://norviq.org/mcp?from=app")!

  static let safetyLine = "Paste your key only into your assistant's secure credential prompt, never into a chat."

  static func message(endpoint: String = endpoint) -> String {
    [
      "Create a custom connector named Norviq. It is a remote MCP server using streamable HTTP at \(endpoint).",
      "It needs the header \"Authorization: Bearer <key>\".",
      "Ask me for the key through your secure credential prompt, not in this chat.",
      "Then list its tools to check that it works."
    ].joined(separator: " ")
  }
}
