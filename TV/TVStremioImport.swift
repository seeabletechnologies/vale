import SwiftUI

private let backdrop = LinearGradient(
    colors: [Color(red: 0.12, green: 0.09, blue: 0.2), .black, .black], startPoint: .topLeading,
    endPoint: .bottomTrailing)

/// Settings → Add-ons → Import from Stremio: scan a code, approve Vale, pick the add-ons.
struct TVStremioImport: View {
    @EnvironmentObject var app: TVLibrary
    @Environment(\.dismiss) private var dismiss
    @StateObject private var importer = StremioImport()
    @State private var importingFor: String?

    // link.stremio.com/ABCD reads better than the full address.
    private func short(_ address: String) -> String {
        guard let url = URL(string: address), let host = url.host else { return address }
        return host + (url.path == "/" ? "" : url.path)
    }

    var body: some View {
        Group {
            switch importer.stage {
            case .choosing:
                choosing
            default:
                signIn
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(backdrop.ignoresSafeArea())
        .onAppear {
            guard !app.kids else {
                dismiss()
                return
            }
            importingFor = app.member.id
            importer.start(installed: app.profile.addons)
        }
        .onChange(of: app.member.id) { _, _ in
            importer.stop()
            dismiss()
        }
        .onDisappear { importer.stop() }
        .onExitCommand { dismiss() }
        // The simulator sends its BACK button as Escape.
        .onKeyPress(.escape) {
            dismiss()
            return .handled
        }
    }

    private var signIn: some View {
        HStack(alignment: .center, spacing: 110) {
            ZStack {
                RoundedRectangle(cornerRadius: 30).fill(Color.white.opacity(0.08))
                switch importer.stage {
                case .waiting(let code):
                    if let image = QRImage.make(code.page) {
                        Image(decorative: image, scale: 1).interpolation(.none).resizable()
                            .padding(30).background(.white, in: .rect(cornerRadius: 30))
                            .accessibilityHidden(true)
                    }
                case .done:
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 190)).foregroundStyle(.green)
                case .failed:
                    Image(systemName: "exclamationmark.triangle").font(.system(size: 150)).foregroundStyle(.orange)
                default:
                    ProgressView()
                }
            }
            .frame(width: 520, height: 520)

            VStack(alignment: .leading, spacing: 30) {
                Text("Import from Stremio").font(.system(size: 66, weight: .bold))
                switch importer.stage {
                case .waiting(let code):
                    Text("Scan the code with your phone, or go to this address, then sign in and approve Vale:")
                        .font(.system(size: 34)).foregroundStyle(Color(white: 0.85))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(short(code.page))
                        .font(.system(size: 64, weight: .bold, design: .monospaced))
                        .lineLimit(1).minimumScaleFactor(0.5)
                    HStack(spacing: 18) {
                        ProgressView()
                        Text("Waiting for approval").font(.system(size: 30)).foregroundStyle(Color(white: 0.75))
                    }
                    Text("Vale reads your add-on list once and doesn’t keep your Stremio sign-in.")
                        .font(.system(size: 26)).foregroundStyle(Color(white: 0.6))
                        .fixedSize(horizontal: false, vertical: true)
                case .loading:
                    Text("Loading your add-ons…").font(.system(size: 34)).foregroundStyle(Color(white: 0.85))
                case .done(let count):
                    Text(count == 1 ? "Added 1 add-on." : "Added \(count) add-ons.")
                        .font(.system(size: 40, weight: .semibold))
                    Text("They’re in Add-ons, where you can turn them off or remove them.")
                        .font(.system(size: 34)).foregroundStyle(Color(white: 0.85))
                case .failed(let problem):
                    Text(problem).font(.system(size: 34)).foregroundStyle(Color(white: 0.85))
                        .fixedSize(horizontal: false, vertical: true)
                default:
                    Text("Getting a code…").font(.system(size: 34)).foregroundStyle(Color(white: 0.85))
                }
                HStack(spacing: 24) {
                    switch importer.stage {
                    case .done:
                        Button("Done") { dismiss() }.buttonStyle(TVPill(primary: true))
                    case .failed:
                        Button("Try Again") { importer.start(installed: app.profile.addons) }
                            .buttonStyle(TVPill(primary: true))
                        Button("Cancel") { dismiss() }.buttonStyle(TVPill())
                    default:
                        Button("Cancel") { dismiss() }.buttonStyle(TVPill())
                    }
                }
                .padding(.top, 20)
            }
            .frame(width: 900, alignment: .leading)
        }
    }

    private var choosing: some View {
        VStack(alignment: .leading, spacing: 26) {
            Text("Your Stremio Add-ons").font(.system(size: 66, weight: .bold))
            Text(
                importer.found.isEmpty
                    ? "Your Stremio account has no add-ons that Vale can use."
                    : "Only \(app.member.name) can use these imports. Choose trusted add-ons because their links may include private keys."
            )
            .font(.system(size: 30)).foregroundStyle(Color(white: 0.8))
            .fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(spacing: 14) {
                    ForEach(importer.found) { item in
                        let picked = importer.picked.contains(item.id)
                        Button {
                            importer.toggle(item.id)
                        } label: {
                            HStack(spacing: 24) {
                                Image(
                                    systemName: item.status == .installed
                                        ? "checkmark.circle" : picked ? "checkmark.circle.fill" : "circle")
                                Text(item.addon.name)
                                Spacer(minLength: 30)
                                Text(
                                    item.note.isEmpty
                                        ? [item.host, item.kinds].filter { !$0.isEmpty }.joined(separator: "  ·  ")
                                        : item.note
                                )
                                .font(.system(size: 26)).opacity(0.7)
                            }
                        }
                        .buttonStyle(TVRowStyle(selected: picked))
                        .disabled(item.status == .installed)
                        .opacity(item.status == .installed ? 0.5 : 1)
                    }
                }
                .padding(.vertical, 20).padding(.horizontal, 10)
            }
            HStack(spacing: 24) {
                let count = importer.chosen.count
                if importer.importable {
                    Button(count == 1 ? "Import 1 Add-on" : "Import \(count) Add-ons") {
                        guard importingFor == app.member.id, !app.kids else {
                            dismiss()
                            return
                        }
                        app.profile.importStremio(importer.finish())
                        Task { await app.update() }
                    }
                    .buttonStyle(TVPill(primary: true))
                    .disabled(count == 0)
                }
                Button("Cancel") { dismiss() }.buttonStyle(TVPill())
            }
        }
        .frame(width: 1500, alignment: .leading)
        .padding(.vertical, 60)
    }
}
