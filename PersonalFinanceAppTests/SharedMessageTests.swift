//
//  SharedMessageTests.swift
//  Nokael Money
//
//  A bank message the person shares or pastes in themselves: read and saved like a captured one,
//  without Plus and from any sender, without counting twice. Made-up messages and accounts only.
//

import Foundation
import Testing
import NokaelCore
@testable import PersonalFinanceApp

@MainActor
struct SharedMessageTests {
    static let purchase = "Purchase of AED 45.00 at CARREFOUR with card ending 2222."
    static let deposit = "A Cr. transaction of AED 300.00 on your account no. XXX560001 was successful.Available balance is AED10300.00."

    func id(_ run: CaptureService.Run) -> UUID? {
        switch run.outcome {
        case .saved(let id), .merged(let id), .joined(let id): id
        default: nil
        }
    }

    @Test func aSharedPurchaseIsSavedWithoutPlus() async throws {
        let b = try Baseline()
        let run = await CaptureService.runSharedMessage(Self.purchase, store: b.store, useAI: false)
        let saved = try #require(id(run))
        #expect(b.posted.count == 1 && b.bal(b.main) == Baseline.aed(9955))
        #expect(b.store.entryRecord(saved)?.source == .sms)
        #expect(run.trace.steps.first?.detail == "You shared it yourself")
        // The automation's own log stays as it was, so it doesn't look like the automation ran
        #expect(b.store.lastBankMessage == nil)
    }

    @Test func aMissedDepositSharedLaterGoesToItsAccount() async throws {
        let b = try Baseline()
        let run = await CaptureService.runSharedMessage(Self.deposit, store: b.store, useAI: false)
        let saved = try #require(id(run))
        #expect(b.store.entryRecord(saved)?.kind == .income)
        #expect(b.bal(b.main) == Baseline.aed(10300))
    }

    @Test func sharingAMessageTheAutomationAlreadySavedDoesNotCountItTwice() async throws {
        let b = try Baseline()
        let first = await CaptureService.runBankMessage(Self.purchase, sender: "ADCBAlert", store: b.store, isPlus: true, useAI: false)
        let again = await CaptureService.runSharedMessage(Self.purchase, store: b.store, useAI: false)
        #expect(id(first) != nil && id(again) == id(first))
        #expect(b.posted.count == 1 && b.bal(b.main) == Baseline.aed(9955))
    }

    @Test func textWithNoPaymentSavesNothing() async throws {
        let b = try Baseline()
        let run = await CaptureService.runSharedMessage("See you at 7 for dinner?", store: b.store, useAI: false)
        guard case .skipped = run.outcome else { Issue.record("expected skipped, got \(String(describing: run.outcome))"); return }
        #expect(b.posted.isEmpty)
    }
}
