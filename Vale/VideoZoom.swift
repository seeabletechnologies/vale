import Foundation

/// Both playback engines start with an aspect-fitted picture.
struct VideoZoom {
    var fillsScreen = false

    mutating func finishPinch(_ magnification: CGFloat) {
        // Ignore small changes in finger spacing when lifting a second finger.
        guard magnification.isFinite, magnification > 0 else { return }
        if magnification >= 1.06 { fillsScreen = true }
        if magnification <= 0.94 { fillsScreen = false }
    }

    func scale(video: CGSize, viewport: CGSize, pinch: CGFloat) -> CGFloat {
        guard video.width > 0, video.height > 0, viewport.width > 0, viewport.height > 0 else { return 1 }
        let horizontal = viewport.width / video.width
        let vertical = viewport.height / video.height
        let fill = max(horizontal, vertical) / min(horizontal, vertical)
        guard fill.isFinite else { return 1 }
        let base = fillsScreen ? fill : 1
        guard pinch.isFinite, pinch > 0 else { return base }
        return min(fill, max(1, base * pinch))
    }
}
