import SwiftUI

struct DetailView: View {
    let state: DetailState
    @EnvironmentObject var model: AppModel

    private var video: Video { state.video }

    var body: some View {
        let art = model.artFor(video)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header(art)
                VStack(alignment: .leading, spacing: 22) {
                    info
                    if video.isShow { episodes }
                    if !state.similars.isEmpty { similars }
                }
                .padding(.horizontal, 40)
                .padding(.top, 18)
                .padding(.bottom, 40)
            }
            .softScrollbar()
            .noSideways()
        }
        .coordinateSpace(name: "detail")
        // Keeps the scrollbar clear of the card's rounded corners.
        .contentMargins(.vertical, Theme.panelRadius, for: .scrollIndicators)
        .panel()
        .overlay(alignment: .topTrailing) {
            corner("xmark", "Close") { model.detail = nil }.keyboardShortcut(.cancelAction)
        }
        .overlay(alignment: .topLeading) {
            // Only after a recommendation was clicked: back to the title it was on.
            if let previous = model.detailBack.last {
                corner("chevron.left", "Back to \(previous.video.title)") { model.backDetail() }.transition(.opacity)
            }
        }
    }

    /// The round buttons in the popup's top corners.
    private func corner(_ icon: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 13, weight: .bold))
                .frame(width: 32, height: 32).background(Color.black.opacity(0.65), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
        .padding(14)
    }

    private func header(_ art: Art) -> some View {
        StretchyHeader(height: model.hideBanners ? 230 : 430, space: "detail") { stretch in
        ZStack(alignment: .bottomLeading) {
            if model.hideBanners {
                Theme.panel
            } else {
                // The picture itself fades out (rather than a gradient laid over it), so its bottom
                // row is fully transparent and no line of it can bleed through at a half-pixel edge.
                Theme.panel
                RemoteImage(url: art.backdrop ?? art.boxart, alignment: .top, maxPixel: 1920)
                    .scaleEffect(stretch, anchor: .top)   // before the mask, so the fade stays at the bottom edge
                    .mask(LinearGradient(stops: [.init(color: .black, location: 0.4), .init(color: .clear, location: 0.97)],
                                         startPoint: .top, endPoint: .bottom))
            }
            VStack(alignment: .leading, spacing: 16) {
                if let logo = art.logo {
                    RemoteImage(url: logo, contentMode: .fit, alignment: .bottomLeading, maxPixel: 900).frame(width: 320, height: 110)
                } else {
                    Text(video.title).font(.system(size: 36, weight: .heavy)).lineLimit(2).shadow(radius: 8)
                }
                HStack(spacing: 10) {
                    Button { model.play(video) } label: {
                        Label(state.resumable ? "Resume" : "Play", systemImage: "play.fill")
                    }
                    .buttonStyle(PillButtonStyle(prominent: true))
                    .disabled(!video.playable)
                    CircleButton(icon: model.inList(video) ? "checkmark" : "plus", help: model.inList(video) ? "Remove from My List" : "Add to My List") {
                        model.toggleMyList(video)
                    }
                    RatingButton(video: video)
                }
            }
            .padding(.horizontal, 40)
            .padding(.bottom, 20)
        }
        }
    }

    private var info: some View {
        HStack(alignment: .top, spacing: 36) {
            VStack(alignment: .leading, spacing: 12) {
                MetaLine(video: video)
                if !video.playable {
                    Text("Not available to play yet").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.accent)
                }
                if let day = model.lastDay[video.id] {
                    Text(day).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.accent)
                }
                Text(video.synopsis).font(.system(size: 15)).lineSpacing(4).foregroundStyle(Color.white.opacity(0.92))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .leading, spacing: 14) {
                people("Cast", video.cast)
                people("Genres", video.genres)
                people(video.isShow ? "Creators" : "Director", video.creators)
            }
            .frame(width: 250, alignment: .leading)
        }
    }

    /// A titled list.
    @ViewBuilder private func people(_ label: String, _ names: [String]) -> some View {
        if !names.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                SectionHeading(title: label).padding(.bottom, 3)
                ForEach(names.prefix(5), id: \.self) { Text($0).font(.system(size: 13)).lineLimit(1) }
            }
        }
    }

    private var episodes: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Episodes").font(.system(size: 21, weight: .bold))
            if state.seasons.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    PillPicker(items: state.seasons, selected: state.season, title: \.name) { model.selectSeason($0, fromPill: true) }
                }
                .clipShape(Capsule())
            }
            if state.loadingEpisodes || !state.seasonsLoaded {
                Spinner().frame(maxWidth: .infinity).padding(30)
            }
            ForEach(Array(state.episodes.enumerated()), id: \.element.id) { i, ep in
                EpisodeRow(number: ep.episode ?? i + 1, episode: ep)
                if i < state.episodes.count - 1 { EpisodeDivider() }
            }
        }
    }

    private var similars: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("More Like This").font(.system(size: 21, weight: .bold))
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 14) {
                ForEach(state.similars) { CardView(video: $0, model: model) }
            }
        }
    }
}

/// One smiley button that opens into dislike, like and love while the pointer is over it.
/// Once rated, it shows the chosen rating instead of the smiley.
struct RatingButton: View {
    let video: Video
    @EnvironmentObject var model: AppModel
    @State private var pointerInside = false
    /// Stays shut while a scroll is moving, so it doesn't pop open as it slides under the pointer.
    @ObservedObject private var scroll = ScrollActivity.shared
    private var open: Bool { pointerInside && !scroll.active }

    private static let choices: [(value: Int, icon: String, help: String)] = [
        (1, "hand.thumbsdown", "Not for me"), (2, "hand.thumbsup", "I like this"), (3, "heart", "I love this")
    ]

    var body: some View {
        let current = model.thumb(video)
        HStack(spacing: 10) {
            if open {
                ForEach(Self.choices, id: \.value) { choice in
                    CircleButton(icon: choice.icon, active: current == choice.value, help: choice.help) {
                        model.rate(video, choice.value)
                    }
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
                }
            } else {
                CircleButton(icon: Self.choices.first { $0.value == current }?.icon ?? "face.smiling",
                             active: current != 0, glyph: current == 0 ? 16.5 : 14, help: "Rate") {}
            }
        }
        .animation(Theme.pop, value: open)
        .onHover { pointerInside = $0 }
    }
}

struct EpisodeRow: View {
    let number: Int
    let episode: Video
    @EnvironmentObject var model: AppModel
    @State private var pointerInside = false
    /// Like the cards: no hover look while a scroll is moving, so rows sliding under a still
    /// pointer don't each light up on the way past.
    @ObservedObject private var scroll = ScrollActivity.shared
    private var hover: Bool { pointerInside && !scroll.active }

    var body: some View {
        Button { model.play(episode) } label: {
            HStack(spacing: 16) {
                Text("\(number)").font(.system(size: 20, weight: .medium)).foregroundStyle(Theme.dim).frame(width: 34)
                ZStack {
                    Theme.card
                    if let u = episode.art.boxart ?? episode.art.backdrop {
                        RemoteImage(url: u).blur(radius: model.blurUnwatched && episode.progress == nil ? 14 : 0)
                    }
                    if hover || (episode.art.boxart == nil && episode.art.backdrop == nil) {
                        Image(systemName: "play.circle.fill").font(.system(size: 30)).shadow(radius: 6)
                            .transition(.opacity)
                    }
                    if let p = episode.progress, !model.hideProgress {
                        VStack(spacing: 0) {
                            Spacer()
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Color.white.opacity(0.3)
                                    Theme.accent.frame(width: geo.size.width * p)
                                }
                            }
                            .frame(height: 3)
                        }
                    }
                }
                .frame(width: 150, height: 84)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(episode.title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                        Spacer()
                        if let r = episode.runtimeLabel { Text(r).font(.system(size: 13)).foregroundStyle(Theme.dim) }
                    }
                    Text(episode.synopsis).font(.system(size: 13)).foregroundStyle(Theme.dim).lineLimit(3).lineSpacing(2)
                        .multilineTextAlignment(.leading)
                }
            }
            .padding(.vertical, 12).padding(.horizontal, 10)
            .background(Color.white.opacity(hover ? 0.06 : 0), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // The highlight and play icon fade in and out.
        .animation(Theme.hover, value: hover)
        .onHover { pointerInside = $0 }
    }
}

/// The line between two episodes: it sweeps up into the episode above at the left end and
/// down into the one below at the right, like a stretched S. Takes a single point of height;
/// the curls draw past it.
private struct EpisodeDivider: View {
    var body: some View {
        Curl(radius: 10)
            .stroke(Color.white.opacity(0.1), lineWidth: 1)
            .frame(height: 1)
    }

    struct Curl: Shape {
        let radius: CGFloat

        func path(in rect: CGRect) -> Path {
            let y = rect.midY, r = radius
            var p = Path()
            p.move(to: CGPoint(x: rect.minX, y: y - r))
            p.addQuadCurve(to: CGPoint(x: rect.minX + r, y: y), control: CGPoint(x: rect.minX, y: y))
            p.addLine(to: CGPoint(x: rect.maxX - r, y: y))
            p.addQuadCurve(to: CGPoint(x: rect.maxX, y: y + r), control: CGPoint(x: rect.maxX, y: y))
            return p
        }
    }
}
