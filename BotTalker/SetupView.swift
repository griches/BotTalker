import SwiftUI

struct SetupView: View {
    @Bindable var settings: AppSettings
    @State private var showOrb = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Server Connection") {
                    TextField("Server URL", text: $settings.serverURL)
                        .textContentType(.URL)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                        #endif

                    SecureField("Auth Token", text: $settings.authToken)
                }

                Section("Listening Mode") {
                    Toggle("Always Listening", isOn: $settings.alwaysListening)
                    Text("When enabled, the app continuously listens and auto-sends when you pause speaking. When disabled, tap the orb to start and it auto-stops after silence.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section {
                    Button("Start Talking") {
                        showOrb = true
                    }
                    .disabled(!settings.isConfigured)
                }
            }
            .navigationTitle("BotTalker")
            .fullScreenCover(isPresented: $showOrb) {
                OrbView(isPresented: $showOrb)
            }
        }
    }
}
