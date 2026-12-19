import SwiftUI
import UIKit

/// Add-ons → Import from Stremio: approve Vale on link.stremio.com, then pick which add-ons to add.
struct StremioImportSheet: View {
    @EnvironmentObject var app: Store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @StateObject private var importer = StremioImport()
    @State private var copied = false
    @State private var detent = PresentationDetent.medium

    var body: some View {
        NavigationStack {
            Group {
                switch importer.stage {
                case .starting:
                    ProgressView("Getting a code…")
                case .waiting(let code):
                    waiting(code)
                case .loading:
                    ProgressView("Loading your add-ons…")
                case .choosing:
                    choosing
                case .done(let count):
                    done(count)
                case .failed(let problem):
                    failed(problem)
                }
            }
            .navigationTitle("Import from Stremio")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if case .done = importer.stage {} else { Button("Cancel") { dismiss() } }
                }
            }
        }
        .tint(.white)
        .presentationDetents([.medium, .large], selection: $detent)
        .onChange(of: importer.stage) { _, stage in
            switch stage {
            case .choosing: detent = .large
            case .done: detent = .medium
            default: break
            }
        }
        .onAppear { importer.start(installed: app.prefs.addons) }
        .onDisappear { importer.stop() }
    }

    private func waiting(_ code: StremioCode) -> some View {
        ScrollView {
            VStack(spacing: 20) {
                Text("Sign in to Stremio and approve Vale with this code")
                    .font(.headline).multilineTextAlignment(.center)
                Text(code.code)
                    .font(.system(size: 40, weight: .bold, design: .monospaced)).tracking(4)
                    .accessibilityLabel(code.code.map(String.init).joined(separator: " "))
                Button {
                    if let url = URL(string: code.page) { openURL(url) }
                } label: {
                    // The app tints everything white, so prominent buttons need dark text.
                    Label("Open Stremio Sign-in", systemImage: "safari")
                        .frame(maxWidth: .infinity).foregroundStyle(.black)
                }
                .buttonStyle(.borderedProminent).controlSize(.large)
                Button(copied ? "Copied" : "Copy Link") {
                    UIPasteboard.general.string = code.page
                    copied = true
                }
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Waiting for approval")
                }
                .font(.footnote).foregroundStyle(.secondary)
                Text("Come back here once you’ve approved Vale. It reads your add-on list once and doesn’t keep your Stremio sign-in.")
                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(24)
            .frame(maxWidth: 420)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private var choosing: some View {
        List {
            if importer.found.isEmpty {
                ContentUnavailableView(
                    "No add-ons to import", systemImage: "puzzlepiece.extension",
                    description: Text("Your Stremio account has no add-ons that Vale can use."))
            } else {
                Section {
                    ForEach(importer.found) { item in
                        Button {
                            importer.toggle(item.id)
                        } label: {
                            StremioCandidateRow(item: item, picked: importer.picked.contains(item.id))
                        }
                        .disabled(item.status == .installed)
                    }
                } header: {
                    Text("Your Stremio add-ons")
                } footer: {
                    Text("Only import add-ons you trust. Their links can contain private keys, such as a debrid token.")
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if importer.importable {
                let count = importer.chosen.count
                Button {
                    let added = importer.finish().filter { item in !app.prefs.addons.contains { $0.id == item.id } }
                    app.prefs.addons.append(contentsOf: added)
                } label: {
                    Text(count == 0 ? "Choose Add-ons" : count == 1 ? "Import 1 Add-on" : "Import \(count) Add-ons")
                        .frame(maxWidth: .infinity).foregroundStyle(count == 0 ? .secondary : Color.black)
                }
                .buttonStyle(.borderedProminent).controlSize(.large)
                .disabled(count == 0)
                .padding(.horizontal, 20).padding(.vertical, 10)
                .background(.bar)
            }
        }
    }

    private func done(_ count: Int) -> some View {
        VStack(spacing: 18) {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 56)).foregroundStyle(.green)
            Text(count == 1 ? "Added 1 add-on" : "Added \(count) add-ons").font(.headline)
            Text("They’re in Add-ons, where you can turn them off or remove them.")
                .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button {
                dismiss()
            } label: {
                Text("Done").foregroundStyle(.black).padding(.horizontal, 24)
            }
            .buttonStyle(.borderedProminent).controlSize(.large)
        }
        .padding(24)
    }

    private func failed(_ problem: String) -> some View {
        VStack(spacing: 18) {
            Image(systemName: "exclamationmark.triangle").font(.system(size: 44)).foregroundStyle(.orange)
            Text(problem).multilineTextAlignment(.center)
            Button {
                importer.start(installed: app.prefs.addons)
            } label: {
                Text("Try Again").foregroundStyle(.black)
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(24)
    }
}

private struct StremioCandidateRow: View {
    let item: StremioCandidate
    let picked: Bool
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: item.status == .installed ? "checkmark.circle" : picked ? "checkmark.circle.fill" : "circle")
                .font(.title2)
                .foregroundStyle(item.status == .installed ? Color.secondary : picked ? Color.green : Color.secondary)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.addon.name).font(.body.weight(.semibold)).foregroundStyle(.primary)
                Text([item.host, item.kinds].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary)
                if !item.note.isEmpty {
                    Text(item.note).font(.caption).foregroundStyle(item.status == .sameName ? .orange : .secondary)
                }
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(picked ? .isSelected : [])
    }
}
