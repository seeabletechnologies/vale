import SwiftUI

// Library → Trakt & Simkl.
struct WatchAccounts: View {
    @EnvironmentObject var app: Store
    var body: some View {
        List {
            ForEach(WatchService.allCases.filter(app.watch.available)) { service in
                Section {
                    WatchAccountRow(service: service)
                }
            }
            Section {
            } footer: {
                VStack(alignment: .leading, spacing: 10) {
                    Text(
                        "Imports appear on Home and in My List. They start read-only. Enable two-way sync separately for each account to share future My List changes."
                    )
                    if app.watch.available(.trakt) {
                        Text("Vale uses Trakt but is not endorsed or certified by Trakt.")
                    }
                }
            }
        }
        .navigationTitle(app.watch.accountsTitle)
        .refreshable { if let problem = await app.watch.sync(force: true) { app.message = problem } }
    }
}

private struct WatchAccountRow: View {
    @EnvironmentObject var app: Store
    let service: WatchService
    @State private var signing = false
    @State private var confirming = false
    @State private var requestingWrite = false
    @State private var upgrading = false
    private func setSync(_ enabled: Bool) {
        do { try app.watch.setTwoWay(service, enabled: enabled) } catch { app.message = error.localizedDescription }
    }
    var body: some View {
        if let list = app.watch.list(service) {
            LabeledContent {
                Text(list.checked == nil ? "Refresh to load" : "\(list.items.count) titles")
            } label: {
                Text(service.name)
                Text(list.user.isEmpty ? "Connected" : "Connected as \(list.user)")
            }
            Toggle(
                "Two-way sync",
                isOn: Binding(
                    get: { list.target != nil },
                    set: { enabled in
                        if enabled { requestingWrite = true } else { setSync(false) }
                    }
                )
            )
            .confirmationDialog(
                "Enable two-way sync with \(service.name)?", isPresented: $requestingWrite,
                titleVisibility: .visible
            ) {
                Button(service == .trakt ? "Enable Sync" : "Approve Private Lists") {
                    if service == .simkl { upgrading = true } else { setSync(true) }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(service.syncExplanation)
            }
            .sheet(isPresented: $upgrading) { WatchSignIn(service: service, write: true) }
            Text(service.syncExplanation).font(.footnote).foregroundStyle(.secondary)
            Button("Disconnect \(service.name)", role: .destructive) { confirming = true }
                .confirmationDialog(
                    "Disconnect \(service.name)?", isPresented: $confirming, titleVisibility: .visible
                ) {
                    Button("Disconnect", role: .destructive) { app.watch.disconnect(service) }
                } message: {
                    Text("Your \(service.listName) stays on \(service.site). It no longer appears in Vale.")
                }
        } else {
            Button {
                signing = true
            } label: {
                LabeledContent {
                    Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                } label: {
                    Text("Connect \(service.name)").foregroundStyle(.primary)
                    Text("Show your \(service.listName) in Vale")
                }
            }
            .sheet(isPresented: $signing) { WatchSignIn(service: service) }
        }
    }
}

struct WatchSignIn: View {
    @EnvironmentObject var app: Store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    let service: WatchService
    var write = false
    @StateObject private var link = WatchLink()
    @State private var copied = false
    var body: some View {
        NavigationStack {
            VStack(spacing: 22) {
                switch link.stage {
                case .starting:
                    ProgressView("Getting a code…")
                case .waiting(let code):
                    Text("Approve Vale on \(service.site) with this code")
                        .font(.headline).multilineTextAlignment(.center)
                    Text(code.user)
                        .font(.system(size: 40, weight: .bold, design: .monospaced))
                        .textSelection(.enabled)
                        .accessibilityLabel(code.user.map(String.init).joined(separator: " "))
                    Button {
                        UIPasteboard.general.string = code.user
                        if let url = URL(string: code.direct) { openURL(url) }
                    } label: {
                        // The app tints everything white, so prominent buttons need dark text.
                        Label("Copy Code and Open \(service.site)", systemImage: "safari")
                            .frame(maxWidth: .infinity).foregroundStyle(.black)
                    }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                    Button(copied ? "Copied" : "Copy Code") {
                        UIPasteboard.general.string = code.user
                        copied = true
                    }
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Waiting for approval. Come back here when you’ve finished.")
                    }
                    .font(.footnote).foregroundStyle(.secondary)
                case .done(let name):
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 56)).foregroundStyle(.green)
                    Text(
                        write
                            ? "Two-way sync enabled"
                            : (name.isEmpty ? "\(service.name) is connected" : "Connected as \(name)")
                    )
                    .font(.headline)
                    Button {
                        dismiss()
                    } label: {
                        Text("Done").foregroundStyle(.black).padding(.horizontal, 24)
                    }.buttonStyle(.borderedProminent).controlSize(.large)
                case .failed(let problem):
                    Image(systemName: "exclamationmark.triangle").font(.system(size: 44)).foregroundStyle(.orange)
                    Text(problem).multilineTextAlignment(.center)
                    Button {
                        link.start(service, with: app.watch, write: write)
                    } label: {
                        Text("Try Again").foregroundStyle(.black)
                    }.buttonStyle(.borderedProminent)
                }
            }
            .padding(24)
            .frame(maxWidth: 420)
            .navigationTitle("Connect \(service.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if case .done = link.stage {} else { Button("Cancel") { dismiss() } }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .onAppear { link.start(service, with: app.watch, write: write) }
        .onDisappear { link.stop() }
    }
}
