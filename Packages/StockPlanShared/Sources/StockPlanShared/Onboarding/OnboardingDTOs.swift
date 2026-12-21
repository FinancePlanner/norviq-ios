import Foundation

// Server-owned onboarding progress. The contract is docs/guided-start.md.

/// Where a user is in the first-run funnel. Carried on the wire as a string so
/// an older client never fails to decode a step a newer one wrote.
public enum OnboardingFunnelStep: String, Codable, Sendable, CaseIterable {
    case questionnaire
    case paywall
    case welcome
    case `import`
    case budget
    case done
}

public struct OnboardingStateDTO: Codable, Sendable, Equatable {
    public let funnelStep: String?
    public let funnelCompletedAt: Date?
    public let addHoldingCompleted: Bool
    public let firstHoldingAt: Date?
    public let setBudgetCompleted: Bool
    public let firstBudgetAt: Date?
    public let setGoalCompleted: Bool
    public let firstGoalAt: Date?
    public let guidedStartDismissedAt: Date?
    /// The guided-start step ids in the order to show them. The server derives
    /// it from the user's onboarding goal. Nil from a server that predates it,
    /// and strings so a step id this client does not know never fails a decode.
    public let guidedStartOrder: [String]?

    public init(
        funnelStep: String? = nil,
        funnelCompletedAt: Date? = nil,
        addHoldingCompleted: Bool = false,
        firstHoldingAt: Date? = nil,
        setBudgetCompleted: Bool = false,
        firstBudgetAt: Date? = nil,
        setGoalCompleted: Bool = false,
        firstGoalAt: Date? = nil,
        guidedStartDismissedAt: Date? = nil,
        guidedStartOrder: [String]? = nil
    ) {
        self.funnelStep = funnelStep
        self.funnelCompletedAt = funnelCompletedAt
        self.addHoldingCompleted = addHoldingCompleted
        self.firstHoldingAt = firstHoldingAt
        self.setBudgetCompleted = setBudgetCompleted
        self.firstBudgetAt = firstBudgetAt
        self.setGoalCompleted = setGoalCompleted
        self.firstGoalAt = firstGoalAt
        self.guidedStartDismissedAt = guidedStartDismissedAt
        self.guidedStartOrder = guidedStartOrder
    }
}

/// The first-run questionnaire answers, as `PUT /v1/onboarding/answers` takes
/// them. Enum raw values only, never free text; the server rejects anything
/// off its allowlists. These say what the user wants from the app. They are
/// not an investor profile.
public struct OnboardingAnswersRequest: Codable, Sendable, Equatable {
    public let goal: String?
    public let painPoints: [String]
    public let holdingsPreference: [String]
    public let spendingPreference: [String]
    /// The explicit edit. Nil or false keeps answers that are already stored:
    /// the first write wins, so the upload after sign-up can never overwrite
    /// an existing account's answers.
    public let replace: Bool?

    public init(
        goal: String? = nil,
        painPoints: [String] = [],
        holdingsPreference: [String] = [],
        spendingPreference: [String] = [],
        replace: Bool? = nil
    ) {
        self.goal = goal
        self.painPoints = painPoints
        self.holdingsPreference = holdingsPreference
        self.spendingPreference = spendingPreference
        self.replace = replace
    }

    public var isEmpty: Bool {
        goal == nil && painPoints.isEmpty && holdingsPreference.isEmpty && spendingPreference.isEmpty
    }
}

/// What the server has stored. Values are strings: the web asks the same
/// questions with different options, and a client treats a value it does not
/// know as no answer.
public struct OnboardingAnswersDTO: Codable, Sendable, Equatable {
    public let goal: String?
    public let painPoints: [String]
    public let holdingsPreference: [String]
    public let spendingPreference: [String]
    public let updatedAt: Date?

    public init(
        goal: String? = nil,
        painPoints: [String] = [],
        holdingsPreference: [String] = [],
        spendingPreference: [String] = [],
        updatedAt: Date? = nil
    ) {
        self.goal = goal
        self.painPoints = painPoints
        self.holdingsPreference = holdingsPreference
        self.spendingPreference = spendingPreference
        self.updatedAt = updatedAt
    }
}

/// The only fields a client may write. Guided-start latches are absent on
/// purpose: the server sets them as a side effect of the real action.
public struct OnboardingPatchRequest: Codable, Sendable, Equatable {
    public let funnelStep: String?
    /// One-way. The server rejects `false`.
    public let funnelCompleted: Bool?
    public let guidedStartDismissed: Bool?

    public init(funnelStep: String? = nil, funnelCompleted: Bool? = nil, guidedStartDismissed: Bool? = nil) {
        self.funnelStep = funnelStep
        self.funnelCompleted = funnelCompleted
        self.guidedStartDismissed = guidedStartDismissed
    }
}
