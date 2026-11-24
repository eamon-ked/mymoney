//
//  GettingStarted.swift
//  NokaelCore
//
//  The "Start here" steps on Home for someone new: what's done, and the one
//  thing to do next. Built from plain facts, so it can be tested on its own.
//

import Foundation

public enum StartStep: String, CaseIterable, Hashable, Sendable {
    case balance, payday, bills, spending, budget, saving

    /// Saving is a suggestion: the card is finished without it
    public var isOptional: Bool { self == .saving }
}

public struct StartFacts: Hashable, Sendable {
    public var balanceChecked: Bool
    public var hasPayday: Bool
    public var hasBills: Bool
    public var hasSpending: Bool
    public var hasBudget: Bool
    public var hasGoal: Bool

    public init(balanceChecked: Bool = false, hasPayday: Bool = false, hasBills: Bool = false,
                hasSpending: Bool = false, hasBudget: Bool = false, hasGoal: Bool = false) {
        self.balanceChecked = balanceChecked
        self.hasPayday = hasPayday
        self.hasBills = hasBills
        self.hasSpending = hasSpending
        self.hasBudget = hasBudget
        self.hasGoal = hasGoal
    }

    public func isDone(_ step: StartStep) -> Bool {
        switch step {
        case .balance: balanceChecked
        case .payday: hasPayday
        case .bills: hasBills
        case .spending: hasSpending
        case .budget: hasBudget
        case .saving: hasGoal
        }
    }
}

public struct StartPlan: Hashable, Sendable {
    public let steps: [(step: StartStep, done: Bool)]
    /// The first step not done yet; nil once every needed step is done
    public let next: StartStep?
    /// Needed steps done, out of `required`
    public let doneCount: Int
    public let required: Int

    public var isFinished: Bool { next == nil }

    public static func == (a: StartPlan, b: StartPlan) -> Bool {
        a.steps.map(\.step) == b.steps.map(\.step) && a.steps.map(\.done) == b.steps.map(\.done)
    }
    public func hash(into h: inout Hasher) { h.combine(steps.map(\.step)); h.combine(steps.map(\.done)) }
}

public enum GettingStarted {
    public static func plan(_ facts: StartFacts) -> StartPlan {
        let steps = StartStep.allCases.map { (step: $0, done: facts.isDone($0)) }
        let needed = steps.filter { !$0.step.isOptional }
        return StartPlan(steps: steps,
                         next: needed.first { !$0.done }?.step,
                         doneCount: needed.filter(\.done).count,
                         required: needed.count)
    }
}
