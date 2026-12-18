import SwiftUI
import UIKit

// One owner per full-screen playback session. Replacing an episode doesn't end the session.
@MainActor
final class PlayerOrientation {
    static let preference = "playerLandscapeLock"
    private static let lockedWindows = NSHashTable<UIWindow>.weakObjects()
    private weak var window: UIWindow?
    private var original: UIInterfaceOrientation = .unknown

    static func supported(in window: UIWindow?) -> UIInterfaceOrientationMask {
        if let window, lockedWindows.contains(window) { return .landscape }
        return window?.traitCollection.userInterfaceIdiom == .pad ? .all : .allButUpsideDown
    }

    func update(window next: UIWindow, locked: Bool) {
        if !locked {
            restore()
            return
        }
        guard next !== window, let scene = next.windowScene else { return }
        restore()
        window = next
        original = scene.effectiveGeometry.interfaceOrientation
        Self.lockedWindows.add(next)
        request(.landscape, in: next)
    }

    func restore() {
        guard let window else { return }
        Self.lockedWindows.remove(window)
        self.window = nil
        let mask: UIInterfaceOrientationMask
        switch original {
        case .portrait: mask = .portrait
        case .portraitUpsideDown: mask = .portraitUpsideDown
        case .landscapeLeft: mask = .landscapeLeft
        case .landscapeRight: mask = .landscapeRight
        default: mask = Self.supported(in: window)
        }
        request(mask, in: window)
    }

    private func request(_ mask: UIInterfaceOrientationMask, in window: UIWindow) {
        var controller = window.rootViewController
        while let current = controller {
            current.setNeedsUpdateOfSupportedInterfaceOrientations()
            controller = current.presentedViewController
        }
        // A scene can refuse rotation in a fixed-size window. PlayerStage covers that case.
        window.windowScene?.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { _ in }
    }
}

extension BackgroundEvents {
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?)
        -> UIInterfaceOrientationMask
    {
        PlayerOrientation.supported(in: window)
    }
}

// Resolve the window that actually contains the player, including when several scenes exist.
struct PlayerWindow: UIViewRepresentable {
    let orientation: PlayerOrientation
    @AppStorage(PlayerOrientation.preference) private var locked = false

    final class Probe: UIView {
        var apply: ((UIWindow) -> Void)?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let window { apply?(window) }
        }
    }

    func makeUIView(context: Context) -> Probe {
        let view = Probe()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: Probe, context: Context) {
        view.apply = { window in orientation.update(window: window, locked: locked) }
        if let window = view.window { view.apply?(window) }
    }
}

// Keep the video, captions, scrubber and tap regions in a single coordinate space.
// Give UIKit time to rotate natively before applying a local quarter turn.
struct PlayerStage<Content: View>: View {
    let locked: Bool
    @ViewBuilder let content: (CGFloat, Bool) -> Content
    @State private var fallback = false

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let needsTurn = locked && size.height > size.width
            let turned = needsTurn && fallback
            let width = turned ? size.height : size.width
            let height = turned ? size.width : size.height
            content(width, turned)
                .frame(width: width, height: height)
                .rotationEffect(.degrees(turned ? 90 : 0))
                .position(x: size.width / 2, y: size.height / 2)
                .task(id: needsTurn) {
                    if needsTurn {
                        do { try await Task.sleep(for: .milliseconds(650)) } catch { return }
                    }
                    if !Task.isCancelled { fallback = needsTurn }
                }
        }
        .ignoresSafeArea(.container, edges: locked && fallback ? .all : [])
    }
}
