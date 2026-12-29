import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var draft = Connection()
    @State private var test: TestState = .none
    @State private var scanning = false

    private enum TestState: Equatable {
        case none, running
        case ok(folders: Int, photos: Int)
        case failed(String)
    }

    var body: some View {
        @Bindable var settings = app.settings
        NavigationStack {
            Form {
                Section {
                    Button {
                        scanning = true
                    } label: {
                        Label("Scan a code from keelNAS", systemImage: "qrcode.viewfinder")
                    }
                } footer: {
                    Text("The keelNAS page shows a keelView code: scan it, accept this device on that page, and everything below is filled in.")
                }

                if draft.kind == .keel {
                    Section {
                        LabeledContent("Folder", value: draft.name)
                        LabeledContent("Server", value: draft.url.replacingOccurrences(of: "https://", with: ""))
                        Button("Forget this NAS", role: .destructive) { draft = Connection() }
                    } header: {
                        Text("Paired with keelNAS")
                    } footer: {
                        Text("To stop this device from seeing the photos, remove it on the keelNAS page.")
                    }
                } else {
                    Section {
                        LabeledContent("Server") {
                            TextField("nas.local or 192.168.1.10", text: $draft.host)
                                .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                        }
                        LabeledContent("Share") {
                            TextField("photos", text: $draft.share)
                                .textInputAutocapitalization(.never).autocorrectionDisabled()
                        }
                        LabeledContent("Folder") {
                            TextField("Whole share", text: $draft.folder)
                                .textInputAutocapitalization(.never).autocorrectionDisabled()
                        }
                        LabeledContent("User") {
                            TextField("Guest", text: $draft.user)
                                .textInputAutocapitalization(.never).autocorrectionDisabled()
                        }
                        LabeledContent("Password") {
                            SecureField("", text: $draft.password)
                        }
                        Button {
                            runTest()
                        } label: {
                            HStack {
                                Text("Check the connection")
                                Spacer()
                                switch test {
                                case .none: EmptyView()
                                case .running: ProgressView()
                                case .ok: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                                case .failed: Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
                                }
                            }
                        }
                        .disabled(!draft.isComplete || test == .running)
                    } header: {
                        Text("Another NAS")
                    } footer: {
                        switch test {
                        case .ok(let folders, let photos):
                            Text("Connected. The folder holds \(folders) folders and \(photos) photos at its top.")
                        case .failed(let message):
                            Text(message).foregroundStyle(.red)
                        default:
                            Text("For a NAS without a pairing code: a shared folder over SMB. keelView only reads.")
                        }
                    }
                    .multilineTextAlignment(.trailing)

                }

                Section("Slideshow") {
                    Picker("Start after", selection: $settings.idleSeconds) {
                        ForEach(AppSettings.idleChoices, id: \.self) { Text(AppSettings.label(seconds: $0)).tag($0) }
                    }
                    Picker("Photos", selection: $settings.strip) {
                        Text("Drift across, filling the screen").tag(true)
                        Text("One at a time, whole").tag(false)
                    }
                    if settings.strip {
                        Picker("Speed", selection: $settings.stripSpeed) {
                            Text("Slow").tag(15)
                            Text("Medium").tag(30)
                            Text("Fast").tag(60)
                        }
                    } else {
                        Picker("Each photo stays", selection: $settings.slideSeconds) {
                            ForEach(AppSettings.slideChoices, id: \.self) { Text(AppSettings.label(seconds: $0)).tag($0) }
                        }
                    }
                    Toggle("Random order", isOn: $settings.shuffle)
                    Toggle("Show date and folder", isOn: $settings.showCaption)
                }

                Section {
                    Toggle("Rest at night", isOn: $settings.nightRest)
                    if settings.nightRest {
                        DatePicker("From", selection: Self.time($settings.nightFrom), displayedComponents: .hourAndMinute)
                        DatePicker("Until", selection: Self.time($settings.nightTo), displayedComponents: .hourAndMinute)
                    }
                } footer: {
                    Text("At night the screen goes black and dim instead of showing photos. A tap brings keelView back.")
                }

                Section {
                    LabeledContent("Photos") {
                        switch app.library.scan {
                        case .running(let found): Text("Looking… \(found)")
                        default: Text("\(app.library.all.count)")
                        }
                    }
                    if case .failed(let message) = app.library.scan {
                        Text(message).font(.footnote).foregroundStyle(.red)
                    }
                    Button("Look for new photos now") { app.library.rescan() }
                        .disabled(app.library.scan == .running(found: 0) || !app.library.connection.isComplete)
                    Button("Clear the saved thumbnails", role: .destructive) { ImageStore.clearThumbs() }
                } header: {
                    Text("Library")
                } footer: {
                    Text("keelView looks for new photos when it starts and every few minutes.")
                }

                Section {
                    LabeledContent("Version", value: Self.version)
                    Link("Source code", destination: URL(string: "https://github.com/keelos-dev/keelView")!)
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .sheet(isPresented: $scanning) {
            PairView { conn in
                draft = conn
                test = .none
            }
        }
        .onAppear { draft = app.settings.connection }
        .onDisappear {
            draft.host = draft.host.trimmingCharacters(in: .whitespaces)
            draft.share = draft.share.trimmingCharacters(in: CharacterSet(charactersIn: "/\\ "))
            draft.user = draft.user.trimmingCharacters(in: .whitespaces)
            if draft != app.settings.connection { app.settings.connection = draft }
            app.apply()
        }
    }

    private func runTest() {
        test = .running
        let conn = draft
        Task {
            let session = SMBSession(conn)
            do {
                let listing = try await session.list(conn.root)
                test = .ok(folders: listing.dirs.count, photos: listing.photos.count)
            } catch {
                test = .failed(error.localizedDescription)
            }
            await session.close()
        }
    }

    /// Minutes after midnight as a time of day for the picker.
    private static func time(_ minutes: Binding<Int>) -> Binding<Date> {
        Binding {
            Calendar.current.date(bySettingHour: minutes.wrappedValue / 60, minute: minutes.wrappedValue % 60, second: 0, of: Date()) ?? Date()
        } set: { date in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            minutes.wrappedValue = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        }
    }

    private static var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "") (\(info?["CFBundleVersion"] as? String ?? ""))"
    }
}
