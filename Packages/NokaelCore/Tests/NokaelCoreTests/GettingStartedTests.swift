import Foundation
import Testing
@testable import NokaelCore

struct GettingStartedTests {
    @Test func newPersonStartsWithTheBalance() {
        let plan = GettingStarted.plan(StartFacts())
        #expect(plan.next == .balance)
        #expect(plan.doneCount == 0)
        #expect(plan.required == 5)
        #expect(!plan.isFinished)
    }

    @Test func nextIsTheFirstStepNotDone() {
        let plan = GettingStarted.plan(StartFacts(balanceChecked: true, hasBills: true))
        #expect(plan.next == .payday)
        #expect(plan.doneCount == 2)
    }

    @Test func savingIsOptional() {
        let plan = GettingStarted.plan(StartFacts(balanceChecked: true, hasPayday: true, hasBills: true,
                                                  hasSpending: true, hasBudget: true))
        #expect(plan.isFinished)
        #expect(plan.doneCount == 5)
        #expect(plan.steps.last?.step == .saving)
        #expect(plan.steps.last?.done == false)
    }

    @Test func aGoalAloneDoesNotCount() {
        let plan = GettingStarted.plan(StartFacts(hasGoal: true))
        #expect(plan.doneCount == 0)
        #expect(plan.next == .balance)
    }
}
