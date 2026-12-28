import SwiftUI
import VisionKit

/// Scans the code shown on the NAS's page and connects with what it says.
struct PairView: View {
    let onPaired: (Connection) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var state: PairState = .scanning

    private enum PairState: Equatable {
        case scanning, connecting
        case failed(String)
    }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottom) {
                if Scanner.isUsable {
                    Scanner { text in
                        guard state != .connecting else { return }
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
                        Text("On the keelNAS page, open the share and choose “Pair keelView”, then point the camera at the code.")
                    case .connecting:
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Connecting…")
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
    }

    private func pair(_ text: String) {
        do {
            let code = try Pairing.parse(text)
            state = .connecting
            Task {
                do {
                    let conn = try await Pairing.connect(code)
                    onPaired(conn)
                    dismiss()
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
