import XCTest
@testable import financeplan

final class MCPConnectMessageTests: XCTestCase {
  func testMessageNamesNorviqTheAddressAndTheSecurePrompt() {
    let message = MCPConnectMessage.message()
    XCTAssertTrue(message.contains("named Norviq"))
    XCTAssertTrue(message.contains("https://mcp.norviq.org/mcp"))
    XCTAssertTrue(message.contains("streamable HTTP"))
    XCTAssertTrue(message.contains("\"Authorization: Bearer <key>\""))
    XCTAssertTrue(message.contains("secure credential prompt"))
  }

  func testMessageNeverHoldsAKeyOrTheKeyPrefix() {
    XCTAssertFalse(MCPConnectMessage.message().contains("nvq_pat_"))
  }

  /// Matches the web's museMessage word for word, so both apps send the same text.
  func testMessageMatchesTheWebWording() {
    XCTAssertEqual(
      MCPConnectMessage.message(endpoint: "https://example.test/mcp"),
      "Create a custom connector named Norviq. It is a remote MCP server using streamable HTTP at https://example.test/mcp. "
        + "It needs the header \"Authorization: Bearer <key>\". "
        + "Ask me for the key through your secure credential prompt, not in this chat. "
        + "Then list its tools to check that it works."
    )
  }

  func testSafetyLine() {
    XCTAssertEqual(
      MCPConnectMessage.safetyLine,
      "Paste your key only into your assistant's secure credential prompt, never into a chat."
    )
  }

  func testLearnMoreOpensThePublicGuide() {
    XCTAssertEqual(MCPConnectMessage.guideURL.absoluteString, "https://norviq.org/mcp?from=app")
  }
}
