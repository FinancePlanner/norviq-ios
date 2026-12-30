import Foundation
import StockPlanShared

/// The two shapes the server draws. Raw values are its names.
nonisolated enum CadenceShareShape: String, CaseIterable, Sendable {
  case wide, portrait

  /// Width over height.
  var aspectRatio: CGFloat { self == .wide ? 16 / 9 : 4 / 5 }
}

/// The figures a user can add to the texts, in the order the server prints
/// them. Raw values are its line kinds; a kind not listed here stays hidden.
nonisolated enum CadenceSharePrivateKind: String, CaseIterable, Sendable {
  case amount, share, averagePrice
}

/// The text of each post, as on the web (`cadence/share/model.ts`). The server
/// writes the lines; a private one stays out until it is switched on.
nonisolated enum CadenceShareText {
  static let maxStocks = 10

  /// The private figures any of the posts can show: a switch for nothing is noise.
  static func offeredKinds(_ items: [CadenceShareItemDTO]) -> [CadenceSharePrivateKind] {
    CadenceSharePrivateKind.allCases.filter { kind in
      items.contains { $0.lines.contains { $0.isPrivate && $0.kind == kind.rawValue } }
    }
  }

  /// A post before any edit: the public lines, numbered when it is one of several.
  static func first(_ item: CadenceShareItemDTO, position: Int, of total: Int) -> String {
    let text = item.lines.filter { !$0.isPrivate }.map(\.text).joined(separator: "\n")
    return total > 1 ? "\(position). \(text)" : text
  }

  /// `text` with one private line added or removed. Everything the user typed
  /// stays: the line goes after the nearest earlier line still in the text.
  static func setting(
    _ kind: CadenceSharePrivateKind, on: Bool, in text: String, item: CadenceShareItemDTO
  ) -> String {
    guard let at = item.lines.firstIndex(where: { $0.isPrivate && $0.kind == kind.rawValue }) else { return text }
    let line = item.lines[at].text
    var rows = text.components(separatedBy: "\n").filter { !starts($0, with: label(line)) }
    guard on else { return rows.joined(separator: "\n") }
    var insertion = rows.count
    for earlier in item.lines[..<at].reversed() {
      let found = rows.firstIndex { row in
        earlier.isPrivate ? starts(row, with: label(earlier.text)) : row.hasSuffix(earlier.text)
      }
      if let found {
        insertion = found + 1
        break
      }
    }
    rows.insert(line, at: insertion)
    return rows.joined(separator: "\n")
  }

  /// "Amount invested:", which finds the line again after its figure was edited.
  private static func label(_ text: String) -> String {
    guard let colon = text.firstIndex(of: ":") else { return text }
    return String(text[...colon])
  }

  private static func starts(_ row: String, with label: String) -> Bool {
    row.drop(while: \.isWhitespace).hasPrefix(label)
  }
}
