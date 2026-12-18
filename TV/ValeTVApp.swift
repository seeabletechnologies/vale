import SwiftUI

@main struct ValeTVApp: App {
    @StateObject private var app = TVLibrary()
    var body: some Scene {
        WindowGroup {
            TVRoot().environmentObject(app)
                .modifier(ValeOpening())
                .preferredColorScheme(.dark)
        }
    }
}

struct TVRoot: View {
    @EnvironmentObject var app: TVLibrary
    @Environment(\.scenePhase) private var phase
    @State private var chosen: TVRequest?
    var body: some View {
        ZStack {
            if app.choosing {
                TVWho().transition(.opacity)
            } else {
                NavigationStack(path: $app.path) {
                    TVMain()
                        .navigationDestination(isPresented: $app.settings) {
                            TVSettings().environmentObject(app)
                        }
                        .navigationDestination(for: Show.self) { show in
                            TVDetails(show: show).environmentObject(app)
                        }
                }
                .id(app.member.id).transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.35), value: app.choosing)
        .environmentObject(app)
        .fullScreenCover(item: $app.playback) { request in
            TVCinema(request: request).id(request.id).environmentObject(app)
        }
        .onChange(of: app.settings) {
            if !app.settings && !app.choosing && app.cataloguesChanged { Task { await app.update() } }
        }
        .sheet(
            item: $app.sourceEntry,
            onDismiss: {
                if let selected = chosen {
                    chosen = nil
                    app.playback = selected
                }
            }
        ) { entry in
            TVSources(entry: entry) { stream in
                chosen = TVRequest(entry: entry, source: stream)
                app.sourceEntry = nil
            }.environmentObject(app)
        }
        .alert("Vale", isPresented: Binding(get: { app.notice != nil }, set: { if !$0 { app.notice = nil } })) {
            Button("OK") { app.notice = nil }
        } message: {
            Text(app.notice ?? "")
        }
        .task {
            guard !app.preview else { return }
            try? FileManager.default.removeItem(at: URL.cachesDirectory.appending(path: "Playback"))
            try? FileManager.default.removeItem(at: URL.cachesDirectory.appending(path: "ValeTorrents"))
            app.shelve()
            if !app.choosing { app.sync() }
            await app.update()
        }
        .onOpenURL { resume($0) }
        .onChange(of: phase) { app.moved(active: phase == .active) }
    }
    private func resume(_ url: URL) {
        guard let entry = app.resume(url) else { return }
        if app.playback != nil, let player = app.player, !player.stopped {
            if player.entry?.id == entry.id {
                // The video is paused behind the Home Screen. Continue once Vale is on screen again.
                player.resumes = phase != .active
                if phase == .active && player.started && !player.playing { player.toggle() }
                return
            }
            player.stop()
        }
        let request = TVRequest(entry: entry)
        if app.sourceEntry != nil {
            chosen = request
            app.sourceEntry = nil
        } else {
            app.playback = request
        }
    }
}
