import StockPlanShared

/// How a Quick Add expense is shared. The household's share can load after the
/// form is up; it is taken over only while the user has chosen nothing.
struct QuickExpenseSplit {
  private var currentMode = ExpenseSplitMode.personal
  private var currentPercent: Double
  /// Not told from the value: 100% can be what the user wants.
  private var isChosen = false

  init(defaultPercent: Double) {
    currentPercent = defaultPercent
  }

  /// Setting it is the user's choice, also of the share it then shows.
  var mode: ExpenseSplitMode {
    get { currentMode }
    set {
      guard newValue != currentMode else { return }
      currentMode = newValue
      isChosen = true
    }
  }

  /// Setting it is the user's choice.
  var userPercent: Double {
    get { currentPercent }
    set {
      currentPercent = newValue
      isChosen = true
    }
  }

  /// A personal expense is all the user's.
  var savedPercent: Double { currentMode == .shared ? currentPercent : 100 }

  mutating func shareDidLoad(_ percent: Double) {
    guard !isChosen else { return }
    currentPercent = percent
  }
}
