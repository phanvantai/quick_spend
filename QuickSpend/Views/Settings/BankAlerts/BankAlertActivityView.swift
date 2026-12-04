import SwiftUI

/// "Recent activity": each run of the "Add from Bank Alert" action and what
/// became of it. When nothing gets recorded, this shows why: no run at all (the
/// automation isn't firing), an empty Alert Text box, or text that wasn't read.
struct BankAlertActivityView: View {
    @Environment(AppConfigViewModel.self) private var appConfig
    @Environment(\.scenePhase) private var scenePhase

    let store: BankAlertStore

    @State private var entries: [BankAlertActivity] = BankAlertActivityLog.shared.entries
    @State private var confirmClear = false

    private var language: String { appConfig.language }
    private func t(_ key: String) -> String { L10n.tr(key, language) }

    var body: some View {
        List {
            if entries.isEmpty {
                Section {
                    EmptyDataView(icon: "clock.arrow.circlepath", message: t("bank_alert.activity.empty"), minHeight: 160)
                        .listRowBackground(Color.clear)
                } footer: {
                    Text(t("bank_alert.activity.empty_hint"))
                }
            } else {
                Section {
                    ForEach(entries) { entry in
                        row(entry)
                    }
                } footer: {
                    Text(t("bank_alert.activity.footer"))
                }
            }
        }
        .navigationTitle(t("bank_alert.activity.title"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !entries.isEmpty {
                ToolbarItem(placement: .primaryAction) {
                    Button(t("bank_alert.activity.clear"), role: .destructive) { confirmClear = true }
                }
            }
        }
        .confirmationDialog(t("bank_alert.activity.clear_confirm"), isPresented: $confirmClear, titleVisibility: .visible) {
            Button(t("bank_alert.activity.clear"), role: .destructive) {
                BankAlertActivityLog.shared.clear()
                reload()
            }
            Button(t("common.cancel"), role: .cancel) { }
        }
        .onAppear(perform: reload)
        .onReceive(NotificationCenter.default.publisher(for: .bankAlertInboxDidChange)) { _ in reload() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { reload() }
        }
    }

    private func reload() {
        entries = BankAlertActivityLog.shared.entries
    }

    private func row(_ entry: BankAlertActivity) -> some View {
        let style = Self.style(for: entry.outcome)
        return VStack(alignment: .leading, spacing: AppTheme.spacing4) {
            HStack {
                Label(t("bank_alert.activity.outcome.\(entry.outcome.rawValue)"), systemImage: style.icon)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(style.color)
                Spacer()
                Text(entry.date.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if entry.outcome == .empty {
                Text(t("bank_alert.activity.empty_text_hint"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text(entry.snippet)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(4)
                if entry.outcome == .unrecognized {
                    NavigationLink {
                        BankAlertTryView(store: store, initialText: entry.snippet)
                    } label: {
                        Text(t("bank_alert.activity.try_this"))
                            .font(.caption.weight(.semibold))
                    }
                }
            }
        }
        .padding(.vertical, 2)
    }

    private static func style(for outcome: BankAlertActivity.Outcome) -> (icon: String, color: Color) {
        switch outcome {
        case .saved: return ("checkmark.circle.fill", AppTheme.incomeColor)
        case .queued: return ("tray.full.fill", AppTheme.accentOrange)
        case .duplicate: return ("doc.on.doc", .secondary)
        case .unrecognized: return ("questionmark.circle.fill", AppTheme.accentOrange)
        case .empty: return ("exclamationmark.triangle.fill", AppTheme.expenseColor)
        case .disabled: return ("pause.circle.fill", .secondary)
        case .unsupportedCurrency: return ("exclamationmark.triangle.fill", AppTheme.expenseColor)
        }
    }
}
