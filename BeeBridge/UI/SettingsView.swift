import SwiftUI
import ServiceManagement
import ApplicationServices

// MARK: - SettingsView

struct SettingsView: View {
    @EnvironmentObject var appState: AppState

    var body: some View {
        TabView {
            GeneralSettingsTab()
                .tabItem { Label("General", systemImage: "gear") }
                .environmentObject(appState)
            HiveSettingsTab()
                .tabItem { Label("Hive", systemImage: "network") }
            LayoutSettingsTab()
                .tabItem { Label("Layout", systemImage: "rectangle.3.group") }
            LogViewerView()
                .tabItem { Label("Logs", systemImage: "doc.text") }
            InstructionsView()
                .tabItem { Label("Instructions", systemImage: "questionmark.circle") }
        }
        .frame(width: 600, height: 500)
    }
}

// MARK: - GeneralSettingsTab

struct GeneralSettingsTab: View {
    @EnvironmentObject var appState: AppState

    @AppStorage("app.minimizeOnStart") private var minimizeOnStart: Bool = false
    @State private var launchAtLogin: Bool = false

    var body: some View {
        Form {
            // ── Startup ─────────────────────────────────────────────────────
            Section("Startup") {
                Toggle("Launch at Login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { newValue in
                        toggleLaunchAtLogin(newValue)
                    }

                Toggle("Start minimized (no Settings window on launch)", isOn: $minimizeOnStart)
            }

            // ── Accessibility ────────────────────────────────────────────────
            Section("Permissions") {
                HStack {
                    Image(systemName: appState.accessibilityGranted
                          ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundColor(appState.accessibilityGranted ? .green : .red)
                    Text(appState.accessibilityGranted
                         ? "Accessibility access granted"
                         : "Accessibility access required for keyboard & mouse sharing")
                        .foregroundColor(appState.accessibilityGranted ? .primary : .red)
                    Spacer()
                    if !appState.accessibilityGranted {
                        Button("Grant Access") {
                            // Re-check with prompt this time
                            let opts: NSDictionary = [
                                kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true
                            ]
                            let granted = AXIsProcessTrustedWithOptions(opts)
                            AppState.shared.accessibilityGranted = granted
                            if !granted {
                                NSWorkspace.shared.open(URL(string:
                                    "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                            }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
            }

            // ── About ────────────────────────────────────────────────────────
            Section("About") {
                HStack {
                    Text("BeeBridge")
                        .fontWeight(.semibold)
                    Spacer()
                    Text(AppVersion.display)
                        .foregroundColor(.secondary)
                }
                Text("Bluetooth KVM — share keyboard, mouse & clipboard across your Macs.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear {
            launchAtLogin = (SMAppService.mainApp.status == .enabled)
        }
    }

    private func toggleLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register()   }
            else  { try SMAppService.mainApp.unregister() }
        } catch {
            logger(category: .ui).error("SMAppService error: \(error.localizedDescription)")
        }
    }
}

// MARK: - HiveSettingsTab

struct HiveSettingsTab: View {

    @AppStorage("hive.name")      private var hiveName:  String = ""
    @AppStorage("hive.maxBees")   private var maxBees:   Int    = 3
    @AppStorage("hive.role")      private var hiveRole:  String = ""   // "create" | "join"

    @State private var hivePassword:        String = ""
    @State private var confirmPassword:     String = ""
    @State private var passwordMismatch:    Bool   = false
    @State private var savedConfirmation:   Bool   = false

    private var isConfigured: Bool { !hiveName.isEmpty && !(KeychainHelper.shared.loadHivePassword() ?? "").isEmpty }

    var body: some View {
        Form {
            // ── Role picker ─────────────────────────────────────────────────
            if !isConfigured || hiveRole.isEmpty {
                Section {
                    rolePickerBanner
                }
            }

            if hiveRole == "create" || (isConfigured && hiveRole == "create") {
                createHiveSection
            } else if hiveRole == "join" || (isConfigured && hiveRole == "join") {
                joinHiveSection
            }

            // ── Current config summary ──────────────────────────────────────
            if isConfigured {
                Section("Active Hive") {
                    LabeledContent("Hive Name", value: hiveName)
                    LabeledContent("Role", value: hiveRole == "create" ? "Creator" : "Member")
                    LabeledContent("Max Bees", value: "\(maxBees)")

                    Button("Change Hive…") {
                        hiveRole = ""
                        hiveName = ""
                        hivePassword = ""
                        confirmPassword = ""
                        KeychainHelper.shared.deleteHivePassword()
                        AppState.shared.hiveStatus = .disconnected
                    }
                    .foregroundColor(.red)
                }
            }

            // ── Hive size ───────────────────────────────────────────────────
            if isConfigured {
                Section("Advanced") {
                    Stepper("Max Bees in Hive: \(maxBees)", value: $maxBees, in: 2...5)
                    if maxBees == 4 {
                        Text("Adding a 4th Bee increases Bluetooth load; latency may increase slightly.")
                            .font(.caption).foregroundColor(.secondary)
                    } else if maxBees == 5 {
                        Text("5 Bees is the maximum. Watch the status icon — reduce to 3 if you see 🟡 yellow.")
                            .font(.caption).foregroundColor(.orange)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            hivePassword = KeychainHelper.shared.loadHivePassword() ?? ""
        }
    }

    // MARK: Sub-views

    private var rolePickerBanner: some View {
        VStack(spacing: 12) {
            Text("Set up your Hive")
                .font(.headline)
            Text("A Hive is a named, password-protected group of Macs that share keyboard, mouse, and clipboard. Every Mac in the Hive must use the same name and password.")
                .font(.callout)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
            HStack(spacing: 16) {
                Button {
                    hiveRole = "create"
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: "plus.circle.fill")
                            .font(.largeTitle)
                        Text("Create a Hive")
                            .fontWeight(.semibold)
                        Text("Start a new Hive on this Mac")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding()
                    .background(Color.accentColor.opacity(0.08))
                    .cornerRadius(10)
                    .overlay(RoundedRectangle(cornerRadius: 10)
                        .stroke(Color.accentColor, lineWidth: 1.5))
                }
                .buttonStyle(.plain)

                Button {
                    hiveRole = "join"
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: "person.2.circle.fill")
                            .font(.largeTitle)
                        Text("Join a Hive")
                            .fontWeight(.semibold)
                        Text("Connect to an existing Hive")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding()
                    .background(Color(nsColor: .controlBackgroundColor))
                    .cornerRadius(10)
                    .overlay(RoundedRectangle(cornerRadius: 10)
                        .stroke(Color(nsColor: .separatorColor), lineWidth: 1))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 8)
    }

    private var createHiveSection: some View {
        Section("Create a New Hive") {
            TextField("Hive Name (e.g. Home Office)", text: $hiveName)
                .textFieldStyle(.roundedBorder)

            SecureField("Password", text: $hivePassword)
                .textFieldStyle(.roundedBorder)

            SecureField("Confirm Password", text: $confirmPassword)
                .textFieldStyle(.roundedBorder)

            if passwordMismatch {
                Text("Passwords don't match.")
                    .foregroundColor(.red)
                    .font(.caption)
            }

            if savedConfirmation {
                Label("Hive created! Run BeeBridge on your other Macs and use the same name and password to connect.", systemImage: "checkmark.circle.fill")
                    .foregroundColor(.green)
                    .font(.caption)
            }

            Button("Create Hive") {
                saveHive(creating: true)
            }
            .buttonStyle(.borderedProminent)
            .disabled(hiveName.trimmingCharacters(in: .whitespaces).isEmpty
                       || hivePassword.isEmpty
                       || hivePassword != confirmPassword)
        }
    }

    private var joinHiveSection: some View {
        Section("Join an Existing Hive") {
            TextField("Hive Name", text: $hiveName)
                .textFieldStyle(.roundedBorder)

            SecureField("Hive Password", text: $hivePassword)
                .textFieldStyle(.roundedBorder)

            if savedConfirmation {
                Label("Settings saved! BeeBridge will connect automatically when a matching Hive is in range.", systemImage: "checkmark.circle.fill")
                    .foregroundColor(.green)
                    .font(.caption)
            }

            Button("Join Hive") {
                saveHive(creating: false)
            }
            .buttonStyle(.borderedProminent)
            .disabled(hiveName.trimmingCharacters(in: .whitespaces).isEmpty || hivePassword.isEmpty)
        }
    }

    // MARK: Save

    private func saveHive(creating: Bool) {
        guard !hiveName.trimmingCharacters(in: .whitespaces).isEmpty,
              !hivePassword.isEmpty else { return }

        if creating && hivePassword != confirmPassword {
            passwordMismatch = true
            return
        }
        passwordMismatch = false

        KeychainHelper.shared.saveHivePassword(hivePassword)
        UserDefaults.standard.set(hiveName.trimmingCharacters(in: .whitespaces),
                                   forKey: "hive.name")
        hiveRole = creating ? "create" : "join"

        savedConfirmation = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            savedConfirmation = false
        }

        logger(category: .hive).info("Hive \(creating ? "created" : "joined"): \(hiveName)")
    }
}

// MARK: - LayoutSettingsTab

struct LayoutSettingsTab: View {
    var body: some View {
        ScreenLayoutView()
            .padding()
    }
}
