import SwiftUI

struct EpisodeButtons: View {
    let prompt: EpisodePrompt
    let canCancel: Bool
    let ended: Bool
    let skip: (Double) -> Void
    let cancel: () -> Void
    let advance: () -> Void

    var body: some View {
        HStack(spacing: 9) {
            switch prompt {
            case let .skip(kind, end):
                Button { skip(end) } label: {
                    Label(kind.rawValue, systemImage: "forward.end.fill")
                        .padding(.horizontal, 16).frame(minHeight: 44)
                        .foregroundStyle(.black).background(.white, in: .rect(cornerRadius: 8))
                }.accessibilityIdentifier("skipSegment")
            case .next(let seconds):
                if canCancel {
                    Button(action: cancel) {
                        Text(ended ? "Stay Here" : "Watch Credits")
                            .padding(.horizontal, 12).frame(minHeight: 44)
                            .foregroundStyle(.white)
                            .background(.black.opacity(0.6), in: .rect(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(0.45)))
                    }.accessibilityIdentifier("cancelNext")
                }
                Button(action: advance) {
                    HStack(spacing: 7) {
                        Image(systemName: "play.fill")
                        Text("Next Episode")
                        if let seconds {
                            Text("\(seconds)").monospacedDigit().font(.caption.bold())
                                .frame(width: 23, height: 23).foregroundStyle(.white).background(.black, in: .circle)
                        }
                    }
                    .padding(.horizontal, 13).frame(minHeight: 44)
                    .foregroundStyle(.black).background(.white, in: .rect(cornerRadius: 8))
                }
                .accessibilityLabel("Next Episode")
                .accessibilityValue(seconds.map { "Starts in \($0) seconds" } ?? "")
                .accessibilityIdentifier("playNext")
            }
        }
        .font(.subheadline.weight(.semibold)).buttonStyle(.plain)
        .lineLimit(1).minimumScaleFactor(0.78)
        .shadow(color: .black.opacity(0.35), radius: 5, y: 2)
    }
}

#if DEBUG
struct EpisodeControls_Previews: PreviewProvider {
    static var previews: some View {
        let series = Entry(show: .tide, ep: Show.tide.first)
        let movie = Show(id: "vale:preview-film", name: "The Crossing", background: "art3")
        let film = Entry(show: movie, ep: movie.first)
        return VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Continue Watching").font(.title3.bold())
                HStack(alignment: .top, spacing: 10) {
                    ResumeTile(entry: series, history: History(entry: series, elapsed: 790, length: 2300))
                    ResumeTile(entry: film, history: History(entry: film, elapsed: 4400, length: 6160))
                }
            }
            ForEach([false, true], id: \.self) { isNext in
                Art(isNext ? "art0" : "art1").frame(width: 362, height: 204).clipped()
                    .overlay(alignment: .bottomTrailing) {
                        EpisodeButtons(prompt: isNext ? .next(seconds: 5) : .skip(.intro, 91),
                                       canCancel: true, ended: false, skip: { _ in }, cancel: {}, advance: {})
                            .padding(14)
                    }
            }
        }
        .preferredColorScheme(.dark).previewDisplayName("Continue Watching & episode controls")
    }
}
#endif
