import Testing
import Foundation
@testable import QuickSpend

@Suite("BankAlertActivityLog Tests")
struct BankAlertActivityLogTests {

    private let log = BankAlertActivityLog(defaults: UserDefaults(suiteName: "BankAlertActivityLogTests-\(UUID().uuidString)")!)

    @Test("Long digit runs (account numbers) are masked; amounts and words stay")
    func masking() {
        let text = "Số dư TK VCB 0123456789 -25,000 VND lúc 21-11-2026 08:39:57.\nSố dư 1,234,567 VND. Ref MBVCB.11111111111.ABC"
        let masked = BankAlertActivityLog.mask(text)
        #expect(!masked.contains("0123456789"))
        #expect(!masked.contains("11111111111"))
        #expect(masked.contains("-25,000"))
        #expect(masked.contains("1,234,567"))
        #expect(masked.contains("21-11-2026"))
        #expect(!masked.contains("\n"))
    }

    @Test("A masked snippet is still read by the Vietcombank parser")
    func maskedSnippetStillParses() throws {
        let text = "Số dư TK VCB 0123456789 -25,000 VND lúc 21-11-2026 08:39:57. Số dư 1,234,567 VND. Ref MBVCB.1.2.NGUYEN VAN A chuyen tien.CT tu 0123456789 NGUYEN VAN A toi 9876543210 TRAN THI B tai TPBANK"
        let alert = try #require(BankAlertParser.parse(BankAlertActivityLog.mask(text)))
        #expect(alert.amount == 25_000)
        #expect(alert.note == "Tran Thi B (TPBANK)")
    }

    @Test("The snippet is capped")
    func snippetCap() {
        let long = String(repeating: "word ", count: 200)
        #expect(BankAlertActivityLog.mask(long).count == BankAlertActivityLog.snippetLength)
    }

    @Test("Runs are kept newest first with their length and outcome")
    func recording() {
        log.record(text: "", outcome: .empty, bankHinted: false, now: Date(timeIntervalSince1970: 1))
        log.record(text: "abc", outcome: .saved, bankHinted: true, now: Date(timeIntervalSince1970: 2))
        #expect(log.entries.map(\.outcome) == [.saved, .empty])
        #expect(log.entries.map(\.length) == [3, 0])
        #expect(log.entries.first?.bankHinted == true)
    }

    @Test("Only the last `capacity` runs are kept, and clear empties the log")
    func capacityAndClear() {
        for i in 0..<(BankAlertActivityLog.capacity + 5) {
            log.record(text: "run \(i)", outcome: .unrecognized, bankHinted: false)
        }
        #expect(log.entries.count == BankAlertActivityLog.capacity)
        #expect(log.entries.first?.snippet == "run \(BankAlertActivityLog.capacity + 4)")
        log.clear()
        #expect(log.entries.isEmpty)
    }

    @Test("Changes are announced so an open screen refreshes")
    func notifies() async {
        await confirmation { changed in
            let token = NotificationCenter.default.addObserver(forName: .bankAlertInboxDidChange, object: nil, queue: nil) { _ in changed() }
            log.record(text: "x", outcome: .saved, bankHinted: false)
            NotificationCenter.default.removeObserver(token)
        }
    }

    @Test("Every import result maps to an outcome")
    func outcomeMapping() {
        let item = PendingBankAlert(
            id: "q", bankId: nil, type: .income, amount: 1, date: .now, note: "n",
            categoryId: "other_income", walletId: Wallet.personalID, receivedAt: .now
        )
        #expect(BankAlertActivityLog.outcome(for: .queued(item)) == .queued)
        #expect(BankAlertActivityLog.outcome(for: .duplicate) == .duplicate)
        #expect(BankAlertActivityLog.outcome(for: .unrecognized) == .unrecognized)
        #expect(BankAlertActivityLog.outcome(for: .emptyInput) == .empty)
        #expect(BankAlertActivityLog.outcome(for: .disabled) == .disabled)
        #expect(BankAlertActivityLog.outcome(for: .unsupportedCurrency) == .unsupportedCurrency)
    }
}
