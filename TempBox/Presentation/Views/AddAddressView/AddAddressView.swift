//
//  AddAddressView.swift
//  TempBox
//
//  Created by Rishi Singh on 01/05/25.
//

import SwiftUI

struct AddAddressView: View {
    @Environment(\.dismiss) var dismiss
    @Environment(\.colorScheme) var colorScheme
    
    @Environment(AddressStore.self) private var addressStore
    @Environment(AppStore.self) private var appStore
    @State var controller = AddAddressViewModel()
    
    var body: some View {
        let accentColor = appStore.accentColor(colorScheme: colorScheme)
        Group {
#if os(iOS)
            IOSAddAddressForm(accentColor)
#else
            MacOSAddAddressForm()
#endif
        }
        .sheet(isPresented: $controller.showNewFolderForm) {
            NewFolderView()
                .sheetAppearanceSetup(tint: accentColor)
        }
        .task {
            try? await Task.sleep(for: .seconds(0.4))
            await controller.loadDomains(using: addressStore)
        }
    }
    
#if os(iOS)
    @ViewBuilder
    private func IOSAddAddressForm(_ accentColor: Color) -> some View {
        NavigationView {
            Form {
                if let message = controller.domainBannerMessage {
                    Section {
                        DomainsBannerBuilder(message)
                    }
                    .listRowBackground(Color.yellow.opacity(0.2))
                }
                
                Section(footer: Text("Address name appears on the addresses list screen.")) {
                    TextField("Address name (Optional)", text: $controller.addressName)
                }
                
                Group {
                    switch controller.selectedAuthMode {
                    case .create:
                        IOSCreateBuilder()
                    case .login:
                        IOSLoginBuilder()
                    }
                }
                .compositingGroup()
            }
            .navigationTitle("Add Address")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") {
                        dismiss()
                    }
                }
                
                ToolbarItem(placement: .confirmationAction) {
                    if controller.isLoading {
                        ProgressView()
                    } else {
                        Button(controller.submitBtnText, systemImage: "checkmark") {
                            Task {
                                await handleSubmit()
                            }
                        }
                        .tint(accentColor)
                        .disabled(!controller.canSubmit)
                    }
                }
                ToolbarItem(placement: .principal) {
                    Picker("Select auth mode", selection: $controller.selectedAuthMode.animation(.bouncy)) {
                        ForEach(AuthTypes.allCases) { authType in
                            Text(authType.displayName).tag(authType)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 170)
                }
                
            }
            .alert(isPresented: $controller.showErrorAlert) {
                Alert(title: Text("Alert!"), message: Text(controller.errorMessage))
            }
        }
    }
    
    @ViewBuilder
    private func IOSCreateBuilder() -> some View {
        Group {
            Section {
                Picker(selection: $controller.selectedDomain) {
                    DomainOptions()
                } label: {
                    TextField("Address", text: $controller.address)
                        .autocapitalization(.none)
                }
                Button("Random address") {
                    controller.generateRandomAddress()
                }
                .help("Generate random address")
            }
            
            Section {
                if !controller.shouldUseRandomPassword || controller.selectedAuthMode == .login {
                    SecureField("Password", text: $controller.password)
                        .keyboardType(.asciiCapable) // This avoids suggestions bar on the keyboard.
                        .autocorrectionDisabled(true)
                }
                
                Toggle("Use random password", isOn: $controller.shouldUseRandomPassword.animation())
            }
            
            Section {
                FolderPickerView(selectedFolder: $controller.selectedFolder, showAddFolder: $controller.showNewFolderForm)
            }
            
            HStack {
                Image(systemName: "info.square.fill")
                    .font(.title2)
                    .foregroundColor(.yellow)
                    .background(RoundedRectangle(cornerRadius: 5).fill(.white))
                Text("The password once set can not be reset or changed.")
            }
            .listRowBackground(Color.yellow.opacity(0.2))
        }
    }
    
    @ViewBuilder
    private func IOSLoginBuilder() -> some View {
        Section {
            TextField("Email", text: $controller.address)
                .keyboardType(.emailAddress)
            if !controller.shouldUseRandomPassword || controller.selectedAuthMode == .login {
                SecureField("Password", text: $controller.password)
                    .keyboardType(.asciiCapable) // This avoids suggestions bar on the keyboard.
                    .autocorrectionDisabled(true)
            }
        }
        
        Section {
            FolderPickerView(selectedFolder: $controller.selectedFolder, showAddFolder: $controller.showNewFolderForm)
        }
    }
#endif
    
#if os(macOS)
    @ViewBuilder
    private func MacOSAddAddressForm() -> some View {
        // using this authModeSelectionBinding binding because simply binding the "settingsViewModel.selectedExportType" gave error "Publishing changes from within view updates is not allowed, this will cause undefined behavior."
        let authModeSelectionBinding = Binding {
            controller.selectedAuthMode
        } set: { newVal in
            Task { @MainActor in
                withAnimation {
                    controller.selectedAuthMode = newVal
                }
            }
        }
        VStack {
            HStack {
                Text("Add Address")
                    .font(.title.bold())
                Spacer()
                Picker("", selection: authModeSelectionBinding) {
                    ForEach(AuthTypes.allCases) { authType in
                        Text(authType.displayName).tag(authType)
                    }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 200)
            }
            .padding()
            if let message = controller.domainBannerMessage {
                DomainsBannerBuilder(message)
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.yellow.opacity(0.2)))
                    .padding(.horizontal)
            }
            ScrollView {
                MacCustomSection(footer: "Address name appears in the sidebar.") {
                    HStack {
                        Text("Address name (Optional)")
                            .frame(width: 200, alignment: .leading)
                        Spacer()
                        TextField("", text: $controller.addressName)
                            .textFieldStyle(.roundedBorder)
                    }
                }
                
                ZStack {
                    if controller.selectedAuthMode == .create {
                        MacOSCreateBuilder()
                            .transition(.blurReplace)
                    } else {
                        MacOSLoginBuilder()
                            .transition(.blurReplace)
                    }
                }
                
                MacCustomSection {
                    FolderPickerView(selectedFolder: $controller.selectedFolder, showAddFolder: $controller.showNewFolderForm)
                }
                .padding(.bottom, controller.selectedAuthMode == .login ? 20 : 0)
                
                if controller.selectedAuthMode == .create {
                    HStack {
                        Image(systemName: "info.square.fill")
                            .font(.title2)
                            .foregroundColor(.yellow)
                            .background(RoundedRectangle(cornerRadius: 5).fill(.white))
                        Text("The password once set can not be reset or changed.")
                    }
                    .padding(.vertical, 20)
                    .transition(.opacity)
                }
            }
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") {
                    dismiss()
                }
            }
            
            ToolbarItem(placement: .confirmationAction) {
                if controller.isLoading {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Button {
                        Task {
                            await handleSubmit()
                        }
                    } label: {
                        Text(controller.submitBtnText)
                            .font(.headline)
                    }
                    .help("Submit form")
                    .disabled(!controller.canSubmit)
                }
            }
        }
        .alert(isPresented: $controller.showErrorAlert) {
            Alert(title: Text("Alert!"), message: Text(controller.errorMessage))
        }
    }
    
    @ViewBuilder
    private func MacOSCreateBuilder() -> some View {
        MacCustomSection {
            HStack {
                Text("Address")
                    .frame(width: 100, alignment: .leading)
                Spacer()
                TextField("", text: $controller.address)
                    .textFieldStyle(.roundedBorder)
                
                Button {
                    controller.generateRandomAddress()
                } label: {
                    Image(systemName: "arrow.2.circlepath")
                }
                .help("Generate new address")
            }
            
            HStack(alignment: .center) {
                Text("Domain")
                    .frame(width: 100, alignment: .leading)
                Spacer()
                Picker("", selection: $controller.selectedDomain) {
                    DomainOptions()
                }
            }
            
            HStack {
                Text("Password")
                    .frame(width: 100, alignment: .leading)
                Spacer()
                TextField("", text: $controller.password)
                    .textFieldStyle(.roundedBorder)
                
                Button {
                    controller.generateRandomPass()
                } label: {
                    Image(systemName: "arrow.2.circlepath")
                }
                .help("Generate new password")
            }
        }
    }
    
    @ViewBuilder
    private func MacOSLoginBuilder() -> some View {
        MacCustomSection {
            HStack {
                Text("Email")
                    .frame(width: 100, alignment: .leading)
                Spacer()
                TextField("", text: $controller.address)
                    .textFieldStyle(.roundedBorder)
            }
            
            HStack {
                Text("Password")
                    .frame(width: 100, alignment: .leading)
                Spacer()
                TextField("", text: $controller.password)
                    .textFieldStyle(.roundedBorder)
            }
        }
    }
#endif
    
    @ViewBuilder
    private func DomainOptions() -> some View {
        if controller.domains.isEmpty {
            // The selection needs a matching row, or the picker is blank.
            Text(controller.domainsError == nil ? "Loading…" : "Unavailable")
                .tag(controller.selectedDomain)
        } else {
            ForEach(controller.domains, id: \.self) { domain in
                Text(domain.domain)
            }
        }
    }
    
    private func DomainsBannerBuilder(_ message: String) -> some View {
        DomainsBanner(message: message, isRetrying: controller.isLoadingDomains) {
            Task {
                await controller.loadDomains(using: addressStore)
            }
        }
    }
    
    private func handleSubmit() async {
        if controller.selectedAuthMode == .create {
            await createAddress()
        } else {
            await login()
        }
    }
    
    private func createAddress() async {
        if !controller.validateInput() { return }
        
        controller.isLoading = true
        defer { controller.isLoading = false }
        
        do {
            let (account, token) = try await addressStore.register(address: controller.getEmail(), password: controller.password)
            
            await addressStore.addAddress(
              account: account,
              token: token,
              password: controller.password,
              name: controller.addressName,
              folder: controller.selectedFolder
            )
            dismiss()
        } catch {
            controller.errorMessage = error.localizedDescription
            controller.showErrorAlert = true
        }
    }

    private func login() async {
        controller.isLoading = true
        defer { controller.isLoading = false }

        do {
            guard isAddressUnique() else { return }

            let (account, token) = try await addressStore.signIn(address: controller.getEmail(), password: controller.password)
            await addressStore.addAddress(
              account: account,
              token: token,
              password: controller.password,
              name: controller.addressName,
              folder: controller.selectedFolder
            )
            dismiss()
        } catch {
            controller.errorMessage = error.localizedDescription
            controller.showErrorAlert = true
        }
    }

    private func isAddressUnique() -> Bool {
        // check if the address is a new address
        let (isUnique, isArchived) = addressStore.isAddressUnique(email: controller.getEmail())
        guard isUnique else {
            controller.errorMessage = isArchived
                ? "This address has already been added and is present in the archived addresses section in settings."
                : "This site has already been added."
            controller.showErrorAlert = true
            return false
        }
        return true
    }
}

/// Explains why a new address can't be created, with a way to try again.
private struct DomainsBanner: View {
    let message: String
    let isRetrying: Bool
    let retry: () -> Void

    var body: some View {
        HStack {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.title2)
                .foregroundStyle(.yellow)
            Text(message)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if isRetrying {
                ProgressView()
                    .controlSize(.small)
            } else {
                // Borderless, so a tap elsewhere in the list row does not retry.
                Button("Retry", action: retry)
                    .buttonStyle(.borderless)
            }
        }
    }
}
