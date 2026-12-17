import SwiftUI

/// Step-by-step guide for connecting an external AI agent (Claude, ChatGPT,
/// Cursor, Claude Code, or an assistant that builds its own connector) to the
/// user's Norviq data over MCP. iOS cannot mint keys; they are made on the web.
struct MCPGuideView: View {
  @Environment(\.colorScheme) private var scheme

  private static let mcpEndpoint = MCPConnectMessage.endpoint
  private static let tokenPageURL = URL(string: "https://norviq.org/settings/api-access")!
  private static let connectMessage = MCPConnectMessage.message()

  var body: some View {
    List {
      Section {
        VigilPageHeader(
          watch: .intelligence,
          title: "Connect your AI assistant",
          subtitle: "MCP server address and client recipes"
        )
        .listRowBackground(Color.clear)
      }

      Section {
        VStack(alignment: .leading, spacing: 8) {
          Text("Let your AI assistant read your expenses, quotes, reports, and insights — scoped to exactly what you allow, revocable any time.")
            .font(.subheadline)
            .foregroundStyle(.secondary)
          Text("Norviq provides the tools; your AI client provides (and bills) the model.")
            .font(.footnote)
            .foregroundStyle(.secondary)
          Text("Data accessed through a connection or token goes to the AI client you connect, under that client's privacy terms.")
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
      }
      .listRowBackground(AppTheme.Colors.elevatedCardBackground(for: scheme))

      // Why connect: questions a key with the web's default ticks can answer.
      // Each names the norviq-mcp tool (internal/tools) that answers it. No
      // quotes (market:read is off by default), and no budget or goal tools.
      Section {
        exampleText("“How is my portfolio split right now?”") // tool: get_portfolio_summary
        exampleText("“Where did my money go last month?”") // tool: get_spending_report
        exampleText("“Which trades did I record this year?”") // tool: list_transactions
        Link(destination: MCPConnectMessage.guideURL) {
          Label("Learn more", systemImage: "arrow.up.right.square")
        }
      } header: {
        Text("What can it do?")
      } footer: {
        Text("Ask your AI assistant about your money in plain words. Included with Pro.")
      }
      .listRowBackground(AppTheme.Colors.elevatedCardBackground(for: scheme))

      Section("Server address") {
        HStack {
          Text(Self.mcpEndpoint)
            .font(.footnote.monospaced())
            .textSelection(.enabled)
          Spacer()
          Button {
            UIPasteboard.general.string = Self.mcpEndpoint
          } label: {
            Image(systemName: "doc.on.doc")
          }
          .accessibilityLabel("Copy server address")
        }
      }
      .listRowBackground(AppTheme.Colors.elevatedCardBackground(for: scheme))

      Section {
        stepText("Some assistants build the connection themselves when you send them a message. Included with Pro.")
        stepText("Step 1: create a key on the web (link at the bottom).")
        stepText("Step 2 (Muse): send it this message.")
        Text(Self.connectMessage)
          .font(.caption.monospaced())
          .textSelection(.enabled)
          .padding(8)
          .frame(maxWidth: .infinity, alignment: .leading)
          .background(AppTheme.Colors.pageBackground(for: scheme), in: .rect(cornerRadius: AppTheme.Radius.control))
        Button {
          UIPasteboard.general.string = Self.connectMessage
        } label: {
          Label("Copy message", systemImage: "doc.on.doc")
        }
        ShareLink(item: Self.connectMessage) {
          Label("Send setup to my computer", systemImage: "laptopcomputer.and.arrow.down")
        }
        stepText("Step 3: when it asks for the key, enter it in its secure prompt.")
      } header: {
        Text("Let your assistant set it up")
      } footer: {
        Text(MCPConnectMessage.safetyLine)
      }
      .listRowBackground(AppTheme.Colors.elevatedCardBackground(for: scheme))

      Section("1 · Claude (app & web)") {
        stepText("Settings → Connectors → Add custom connector.")
        stepText("Paste the server address and authorize in the browser with your Norviq login — no token needed.")
      }
      .listRowBackground(AppTheme.Colors.elevatedCardBackground(for: scheme))

      Section("2 · ChatGPT") {
        stepText("Settings → Connectors → Add. Paste the server address and complete the browser sign-in.")
      }
      .listRowBackground(AppTheme.Colors.elevatedCardBackground(for: scheme))

      Section("3 · Cursor / Claude Code (token)") {
        stepText("Create a personal access token on the web app (button below), then add the server with the token as a bearer header:")
        Text("claude mcp add --transport http norviq \(Self.mcpEndpoint) --header \"Authorization: Bearer nvq_pat_…\"")
          .font(.caption.monospaced())
          .textSelection(.enabled)
          .padding(8)
          .frame(maxWidth: .infinity, alignment: .leading)
          .background(AppTheme.Colors.pageBackground(for: scheme), in: .rect(cornerRadius: 8))
      }
      .listRowBackground(AppTheme.Colors.elevatedCardBackground(for: scheme))

      Section {
        Link(destination: Self.tokenPageURL) {
          Label("Manage keys on the web", systemImage: "key.fill")
        }
      } footer: {
        Text("Each key only reaches what you allow: expenses, budgets, goals, reports, portfolio, holdings, trades, watchlists, price targets, research notes, market data, insights, tax, and planning. Revoke it any time. Try it: ask your assistant to \u{201C}list my recent expenses\u{201D}.")
      }
      .listRowBackground(AppTheme.Colors.elevatedCardBackground(for: scheme))
    }
    .vigilListChrome()
    .vigilScreenBackground()
    .vigilNavigationTitle("Connect your AI assistant")
    .vigilInlineNavigationBar()
  }

  private func exampleText(_ question: LocalizedStringResource) -> some View {
    Text(question)
      .font(.subheadline)
  }

  private func stepText(_ text: String) -> some View {
    Text(text)
      .font(.subheadline)
      .foregroundStyle(.secondary)
  }
}
