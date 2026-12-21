import SwiftUI

private let backdrop = LinearGradient(
    colors: [Color(white: 0.08), .black], startPoint: .topLeading, endPoint: .bottomTrailing)

private func note(_ text: String) -> some View {
    Text(text).font(.system(size: 29)).lineSpacing(5).fixedSize(horizontal: false, vertical: true)
        .foregroundStyle(Color(white: 0.85)).padding(.horizontal, 12).padding(.top, 14)
}

// Settings → General → Trakt & Simkl. Each profile connects its own accounts.
struct TVAccounts: View {
    @EnvironmentObject var app: TVLibrary
    @State private var signing: WatchService?
    @State private var leaving: WatchService?
    @State private var enabling: WatchService?
    @State private var write = false
    private func setSync(_ service: WatchService, enabled: Bool) {
        do { try app.watch.setTwoWay(service, enabled: enabled) } catch { app.notice = error.localizedDescription }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(app.watch.accountsTitle).font(.system(size: 72, weight: .bold)).frame(height: 102).padding(.bottom, 30)
            ScrollView {
                VStack(alignment: .leading, spacing: 15) {
                    ForEach(WatchService.allCases.filter(app.watch.available)) { service in
                        if let list = app.watch.list(service) {
                            Button {
                                leaving = service
                            } label: {
                                HStack(spacing: 22) {
                                    Text(service.name)
                                    Spacer()
                                    Text(list.user.isEmpty ? "Connected" : list.user)
                                    Text(list.checked == nil ? "Refresh to load" : "\(list.items.count) titles")
                                        .foregroundStyle(.secondary)
                                    Image(systemName: "checkmark.circle.fill")
                                }
                            }
                            .buttonStyle(TVRowStyle()).focusEffectDisabled()
                            .accessibilityHint("Disconnect \(service.name)")
                            Button {
                                if list.target != nil {
                                    setSync(service, enabled: false)
                                } else {
                                    enabling = service
                                }
                            } label: {
                                HStack {
                                    Text("Two-way sync with \(service.name)")
                                    Spacer()
                                    Text(list.target == nil ? "Off" : "On")
                                }
                            }.buttonStyle(TVRowStyle()).focusEffectDisabled()
                            note(service.syncExplanation)
                        } else {
                            Button {
                                write = false
                                signing = service
                            } label: {
                                HStack(spacing: 22) {
                                    Text("Connect \(service.name)")
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                }
                            }.buttonStyle(TVRowStyle()).focusEffectDisabled()
                        }
                    }
                    Button("Refresh Watchlists") { app.syncWatchlists(force: true) }
                        .buttonStyle(TVRowStyle()).focusEffectDisabled()
                    note(
                        "Connected watchlists appear on Home and in Library for \(app.member.name). Imports start read-only. Enable two-way sync separately for each account."
                    )
                    if app.watch.available(.trakt) {
                        note("Vale uses Trakt but is not endorsed or certified by Trakt.")
                    }
                }
                .frame(width: 1150, alignment: .leading).padding(.bottom, 45)
            }
            .scrollIndicators(.hidden)
        }
        .padding(.horizontal, 90).padding(.top, 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(backdrop.ignoresSafeArea())
        .fullScreenCover(item: $signing) { service in
            TVWatchSignIn(service: service, write: write).environmentObject(app)
        }
        .confirmationDialog(
            "Disconnect \(leaving?.name ?? "")?",
            isPresented: Binding(get: { leaving != nil }, set: { if !$0 { leaving = nil } }),
            titleVisibility: .visible, presenting: leaving
        ) { service in
            Button("Disconnect", role: .destructive) { app.watch.disconnect(service) }
            Button("Cancel", role: .cancel) {}
        } message: { service in
            Text(
                "Your \(service.listName) stays on \(service.site). It no longer appears in Vale for \(app.member.name)."
            )
        }
        .confirmationDialog(
            "Enable two-way sync with \(enabling?.name ?? "")?",
            isPresented: Binding(get: { enabling != nil }, set: { if !$0 { enabling = nil } }),
            titleVisibility: .visible, presenting: enabling
        ) { service in
            Button(service == .trakt ? "Enable Sync" : "Approve Private Lists") {
                if service == .simkl {
                    write = true
                    signing = service
                } else {
                    setSync(service, enabled: true)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { service in
            Text(service.syncExplanation)
        }
        .onAppear { app.syncWatchlists() }
    }
}

struct TVWatchSignIn: View {
    @EnvironmentObject var app: TVLibrary
    @Environment(\.dismiss) private var dismiss
    let service: WatchService
    var write = false
    @StateObject private var link = WatchLink()

    // auth.trakt.tv/activate reads better than the full address.
    private func short(_ address: String) -> String {
        guard let url = URL(string: address), var host = url.host else { return address }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        return host + (url.path == "/" ? "" : url.path)
    }

    var body: some View {
        HStack(alignment: .center, spacing: 110) {
            ZStack {
                RoundedRectangle(cornerRadius: 30).fill(Color.white.opacity(0.08))
                switch link.stage {
                case .starting:
                    ProgressView()
                case .waiting(let code):
                    if let image = WatchQR.image(code.direct) {
                        Image(decorative: image, scale: 1).interpolation(.none).resizable()
                            .padding(30).background(.white, in: .rect(cornerRadius: 30))
                            .accessibilityHidden(true)
                    }
                case .done:
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 190)).foregroundStyle(.green)
                case .failed:
                    Image(systemName: "exclamationmark.triangle").font(.system(size: 150)).foregroundStyle(.orange)
                }
            }
            .frame(width: 520, height: 520)

            VStack(alignment: .leading, spacing: 30) {
                Text("Connect \(service.name)").font(.system(size: 66, weight: .bold))
                switch link.stage {
                case .starting:
                    Text("Getting a code…").font(.system(size: 34)).foregroundStyle(Color(white: 0.85))
                case .waiting(let code):
                    Text("Scan the code with your phone, or go to \(short(code.page)) and enter:")
                        .font(.system(size: 34)).foregroundStyle(Color(white: 0.85))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(code.user)
                        .font(.system(size: 100, weight: .bold, design: .monospaced)).tracking(6)
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .accessibilityLabel(code.user.map(String.init).joined(separator: " "))
                    HStack(spacing: 18) {
                        ProgressView()
                        Text("Waiting for approval").font(.system(size: 30)).foregroundStyle(Color(white: 0.75))
                    }
                case .done(let name):
                    Text(name.isEmpty ? "\(service.name) is connected." : "Connected as \(name).")
                        .font(.system(size: 40, weight: .semibold))
                    Text(
                        write
                            ? "Two-way sync is enabled for your private Vale lists."
                            : "Your \(service.listName) now appears on Home and in Library."
                    )
                    .font(.system(size: 34)).foregroundStyle(Color(white: 0.85))
                case .failed(let problem):
                    Text(problem).font(.system(size: 34)).foregroundStyle(Color(white: 0.85))
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 24) {
                    switch link.stage {
                    case .done:
                        Button("Done") { dismiss() }.buttonStyle(TVPill(primary: true))
                    case .failed:
                        Button("Try Again") { link.start(service, with: app.watch, write: write) }.buttonStyle(
                            TVPill(primary: true))
                        Button("Cancel") { dismiss() }.buttonStyle(TVPill())
                    default:
                        Button("Cancel") { dismiss() }.buttonStyle(TVPill())
                    }
                }
                .padding(.top, 20)
            }
            .frame(width: 900, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(backdrop.ignoresSafeArea())
        .onAppear { link.start(service, with: app.watch, write: write) }
        .onDisappear { link.stop() }
    }
}
