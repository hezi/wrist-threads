import SwiftUI
import UIKit

struct PairEnvironmentSheet: View {
    @Bindable var store: EnvironmentStore
    @Environment(\.dismiss) private var dismiss

    @State private var mode: EntryMode = .link
    @State private var pairingLink = ""
    @State private var manualHost = ""
    @State private var manualCode = ""
    @State private var showScanner = false
    @State private var isPairing = false
    @State private var errorMessage: String?

    enum EntryMode: String, CaseIterable {
        case link = "Pairing link"
        case manual = "URL + code"
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button {
                        showScanner = true
                    } label: {
                        Label("Scan QR Code", systemImage: "qrcode.viewfinder")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4)
                    }
                    .buttonStyle(.borderedProminent)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                }

                Section {
                    Picker("Method", selection: $mode) {
                        ForEach(EntryMode.allCases, id: \.self) { m in
                            Text(m.rawValue).tag(m)
                        }
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                }

                if mode == .link {
                    Section {
                        TextField("https://…", text: $pairingLink, axis: .vertical)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                            .lineLimit(2...4)

                        Button("Paste from Clipboard") {
                            if let pasted = UIPasteboard.general.string {
                                pairingLink = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
                            }
                        }
                    }
                } else {
                    Section {
                        TextField("Tunnel URL", text: $manualHost)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)

                        TextField("Pairing code", text: $manualCode)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .foregroundStyle(.red)
                            .font(.footnote)
                    }
                }
            }
            .navigationTitle("Add Environment")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isPairing {
                        ProgressView()
                    } else {
                        Button("Pair") {
                            pairNow()
                        }
                        .disabled(!canSubmit)
                    }
                }
            }
            .sheet(isPresented: $showScanner) {
                QRScannerSheet { code in
                    showScanner = false
                    mode = .link
                    pairingLink = code
                    pairNow()
                }
            }
        }
    }

    private var canSubmit: Bool {
        if isPairing { return false }
        switch mode {
        case .link:
            return !pairingLink.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .manual:
            return !manualHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                !manualCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    private func pairNow() {
        errorMessage = nil
        isPairing = true
        Task {
            defer { isPairing = false }
            do {
                let target: ResolvedPairingTarget
                switch mode {
                case .link:
                    target = try PairingParser.parse(pairingInput: pairingLink)
                case .manual:
                    target = try PairingParser.parseManual(host: manualHost, pairingCode: manualCode)
                }
                _ = try await store.pair(target: target)
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
