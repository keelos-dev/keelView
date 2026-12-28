import SwiftUI
import VisionKit

/// Scans the code shown on the NAS's page, asks the NAS to let this device in, and waits until someone
/// accepts it there.
struct PairView: View {
    let onPaired: (Connection) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var state: PairState = .scanning
    @State private var work: Task<Void, Never>?

    private enum PairState: Equatable {
        case scanning, connecting
        case waiting(name: String, check: String)
        case failed(String)
    }

    private var busy: Bool {
        switch state {
        case .connecting, .waiting: true
        default: false
        }
    }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottom) {
                if Scanner.isUsable {
                    Scanner { text in
                        guard !busy else { return }
                        pair(text)
                    }
                    .ignoresSafeArea()
                } else {
                    ContentUnavailableView {
                        Label("The camera cannot be used", systemImage: "camera")
                    } description: {
                        Text("Allow keelView to use the camera in the Settings app, or type the address in by hand.")
                    }
                    .frame(maxHeight: .infinity)
                }
                Group {
                    switch state {
                    case .scanning:
                        Text("Point the camera at the keelView code on the keelNAS page.")
                    case .connecting:
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Connecting…")
                        }
                    case .waiting(let name, let check):
                        VStack(spacing: 8) {
                            Text("Now accept “\(UIDevice.current.name)” on the page of \(name), and choose the folder it may show.")
                            if !check.isEmpty {
                                Text("The page shows the same number:")
                                Text(check)
                                    .font(.system(size: 44, weight: .semibold, design: .rounded))
                                    .monospacedDigit()
                                    .accessibilityIdentifier("check")
                            }
                            ProgressView()
                        }
                    case .failed(let message):
                        Text(message).foregroundStyle(.red)
                    }
                }
                .font(.callout)
                .multilineTextAlignment(.center)
                .padding(16)
                .frame(maxWidth: 520)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                .padding(24)
            }
            .navigationTitle("Scan a code")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .onDisappear { work?.cancel() }
        #if DEBUG
        .task {
            // KV_PAIRCODE: the text of a pairing code, as if it had been scanned.
            if let text = ProcessInfo.processInfo.environment["KV_PAIRCODE"], !busy { pair(text) }
        }
        #endif
    }

    private func pair(_ text: String) {
        do {
            let code = try Pairing.parse(text)
            state = .connecting
            work = Task {
                do {
                    let pending = try await Pairing.ask(code)
                    state = .waiting(name: code.name.isEmpty ? "keelNAS" : code.name, check: pending.check)
                    let conn = try await Pairing.wait(pending)
                    onPaired(conn)
                    dismiss()
                } catch is CancellationError {
                } catch {
                    state = .failed(error.localizedDescription)
                }
            }
        } catch {
            state = .failed(error.localizedDescription)
        }
    }
}

/// The camera, looking for QR codes.
private struct Scanner: UIViewControllerRepresentable {
    let onCode: (String) -> Void

    @MainActor static var isUsable: Bool {
        DataScannerViewController.isSupported && DataScannerViewController.isAvailable
    }

    func makeCoordinator() -> Coordinator { Coordinator(onCode: onCode) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.qr])], qualityLevel: .balanced,
            recognizesMultipleItems: false, isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        try? scanner.startScanning()
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
        context.coordinator.onCode = onCode
    }

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) {
        scanner.stopScanning()
    }

    @MainActor final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        var onCode: (String) -> Void
        private var last = ""
        private var lastTime = Date.distantPast

        init(onCode: @escaping (String) -> Void) {
            self.onCode = onCode
        }

        func dataScanner(_ scanner: DataScannerViewController, didAdd added: [RecognizedItem], allItems: [RecognizedItem]) {
            for item in added {
                guard case .barcode(let code) = item, let text = code.payloadStringValue else { continue }
                // The same code stays in view: once every few seconds is enough.
                if text == last, Date().timeIntervalSince(lastTime) < 4 { continue }
                last = text
                lastTime = Date()
                onCode(text)
            }
        }
    }
}
