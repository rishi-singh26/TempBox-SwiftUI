//
//  GeneralSettingsView.swift
//  TempBox
//

import SwiftUI

struct GeneralSettingsView: View {
    @Environment(AppStore.self) private var appStore

    var body: some View {
        @Bindable var appStore = appStore
        Form {
            Section {
                Toggle("Show Images in Emails", isOn: $appStore.loadRemoteImages)
            } header: {
                Text("Emails")
            } footer: {
                Text("Many emails show pictures that are stored on the sender's servers. When this is on, those pictures are shown, and the sender can tell that you opened the email. When it is off, your email stays more private, but some emails may look incomplete.")
            }
        }
#if os(macOS)
        .formStyle(.grouped)
#endif
        .navigationTitle("General")
#if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
#endif
    }
}
