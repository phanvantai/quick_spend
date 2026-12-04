import Foundation

/// One run of the "Add from Bank Alert" action, kept so the user can see what
/// the automation delivered and why nothing was recorded.
struct BankAlertActivity: Codable, Identifiable, Equatable {
    enum Outcome: String, Codable {
        case saved, queued, duplicate, unrecognized, empty, disabled, unsupportedCurrency
    }

    let id: String
    let date: Date
    let outcome: Outcome
    /// Characters in the text the action received (0 = the Alert Text box was empty).
    let length: Int
    /// The start of the text with long digit runs (account numbers) masked.
    let snippet: String
    let bankHinted: Bool
}

/// The last few runs of the action, kept in UserDefaults on this device. The
/// text is masked (digit runs of 6+ become "•••"), capped at `capacity` runs
/// and can be cleared from Settings.
final class BankAlertActivityLog {
    static let shared = BankAlertActivityLog(defaults: .standard)
    static let capacity = 20
    static let snippetLength = 240

    private let defaults: UserDefaults
    private let key = "bank_alert_activity_log"

    init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    var entries: [BankAlertActivity] {
        guard let data = defaults.data(forKey: key),
              let list = try? JSONDecoder().decode([BankAlertActivity].self, from: data) else { return [] }
        return list
    }

    func record(text: String, outcome: BankAlertActivity.Outcome, bankHinted: Bool, now: Date = .now) {
        let entry = BankAlertActivity(
            id: UUID().uuidString, date: now, outcome: outcome,
            length: text.count, snippet: Self.mask(text), bankHinted: bankHinted
        )
        save(Array(([entry] + entries).prefix(Self.capacity)))
    }

    func clear() {
        save([])
    }

    /// Account numbers, phone numbers and long codes hidden; amounts (grouped by
    /// separators) and words stay, which is what is needed to see how the bank
    /// writes its alerts.
    static func mask(_ text: String) -> String {
        let masked = text
            .replacingOccurrences(of: #"\d{6,}"#, with: "•••", options: .regularExpression)
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return String(masked.prefix(snippetLength))
    }

    static func outcome(for result: BankAlertImportResult) -> BankAlertActivity.Outcome {
        switch result {
        case .saved: return .saved
        case .queued: return .queued
        case .duplicate: return .duplicate
        case .unrecognized: return .unrecognized
        case .emptyInput: return .empty
        case .disabled: return .disabled
        case .unsupportedCurrency: return .unsupportedCurrency
        }
    }

    private func save(_ list: [BankAlertActivity]) {
        if list.isEmpty {
            defaults.removeObject(forKey: key)
        } else if let data = try? JSONEncoder().encode(list) {
            defaults.set(data, forKey: key)
        }
        NotificationCenter.default.post(name: .bankAlertInboxDidChange, object: nil)
    }
}
