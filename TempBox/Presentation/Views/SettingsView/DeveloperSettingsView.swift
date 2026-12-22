//
//  DeveloperSettingsView.swift
//  TempBox
//

#if DEBUG
import SwiftUI

/// Debug builds only: reset saved flags and look at what is stored.
struct DeveloperSettingsView: View {
    @Environment(AppStore.self) private var appStore
    @EnvironmentObject private var iapManager: IAPManager

    @State private var confirmResetAll = false
    /// Bumped when defaults change, so the list of saved values redraws.
    @State private var refresh = 0

    private var savedValues: [(key: String, value: String)] {
        _ = refresh
        guard let id = Bundle.main.bundleIdentifier,
              let domain = UserDefaults.standard.persistentDomain(forName: id) else { return [] }
        return domain.keys.sorted().map { ($0, Self.describe(domain[$0])) }
    }

    var body: some View {
        Form {
            Section {
                ForEach(AppStore.DefaultsGroup.allCases) { group in
                    Button("Reset \(group.rawValue)") { appStore.resetDefaults(group) }
                }
                Button("Reset All", role: .destructive) { confirmResetAll = true }
            } header: {
                Text("Saved Flags")
            } footer: {
                Text("Resets the flags in memory as well, so no relaunch is needed. Onboarding appears the next time a window opens. Custom colors, addresses and in-app purchase flags are not touched.")
            }

            Section {
                Button("Reset Tip Jar Flags") { iapManager.resetTipFlags() }
            } header: {
                Text("In-App Purchases")
            } footer: {
                Text("Only clears the saved flags. Tips owned by the Apple ID are applied again at the next purchase refresh (relaunch).")
            }

            Section("Saved Values") {
                if savedValues.isEmpty {
                    Text("Nothing saved").foregroundStyle(.secondary)
                }
                ForEach(savedValues, id: \.key) { item in
                    LabeledContent(item.key) {
                        Text(item.value)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
            }
        }
#if os(macOS)
        .formStyle(.grouped)
#endif
        .confirmationDialog("Reset all saved flags?", isPresented: $confirmResetAll, titleVisibility: .visible) {
            Button("Reset All", role: .destructive) { appStore.resetAllDefaults() }
        } message: {
            Text("In-app purchase flags are kept.")
        }
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: DispatchQueue.main)) { _ in refresh &+= 1 }
        .navigationTitle("Developer")
#if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
#endif
    }

    private static func describe(_ value: Any?) -> String {
        switch value {
        case let data as Data: return "\(data.count) bytes"
        case let date as Date: return date.formatted(date: .abbreviated, time: .standard)
        case let value?: return String(describing: value)
        case nil: return "nil"
        }
    }
}
#endif
