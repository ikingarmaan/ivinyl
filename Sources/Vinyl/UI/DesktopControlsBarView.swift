import AppKit
import SwiftUI

final class DesktopControlsInteractionModel: ObservableObject {
    @Published var isDockRevealed = true
    @Published var isBarHovered = false
    @Published var isTimelineHovered = false
    @Published var hoveredButtonId: String? = nil
    @Published var styleToastText: String? = nil

    private var styleToastDismissWork: DispatchWorkItem?

    func flashStyleToast(_ title: String) {
        styleToastDismissWork?.cancel()
        withAnimation(.spring(response: 0.28, dampingFraction: 0.78)) {
            styleToastText = title
        }
        let work = DispatchWorkItem { [weak self] in
            withAnimation(.easeOut(duration: 0.22)) {
                self?.styleToastText = nil
            }
        }
        styleToastDismissWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.35, execute: work)
    }
}

struct DesktopControlsBarView: View {
    @ObservedObject var state: VinylState
    @ObservedObject var interaction: DesktopControlsInteractionModel = DesktopControlsInteractionModel()
    let viewportWidth: CGFloat

    private static let capsuleWidth: CGFloat = 50
    private static let warmGold = Color(red: 0.95, green: 0.86, blue: 0.68)

    var body: some View {
        let track = state.effectiveTrack
        let showSideCard = interaction.isBarHovered
            || !(state.tonearmHintText?.isEmpty ?? true)
            || !(interaction.styleToastText?.isEmpty ?? true)

        TimelineView(.periodic(from: .now, by: (track.isPlaying && interaction.isDockRevealed) ? 0.08 : 3600)) { context in
            let elapsed = track.currentElapsed(at: context.date)
            let duration = max(0, track.duration)
            let progress = duration > 0.5 ? min(1.0, max(0.0, elapsed / duration)) : 0.0
            let phase = context.date.timeIntervalSinceReferenceDate

            HStack(alignment: .center, spacing: 10) {
                verticalRail(track: track, progress: progress, phase: phase)
                    .padding(.leading, 6)

                if showSideCard && interaction.isDockRevealed {
                    floatingDetailCard(track: track, elapsed: elapsed, duration: duration)
                        .transition(
                            .asymmetric(
                                insertion: .opacity
                                    .combined(with: .move(edge: .leading))
                                    .combined(with: .scale(scale: 0.92, anchor: .leading)),
                                removal: .opacity
                                    .combined(with: .scale(scale: 0.95, anchor: .leading))
                            )
                        )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .offset(x: interaction.isDockRevealed ? 0 : -26)
            .scaleEffect(interaction.isDockRevealed ? 1.0 : 0.92, anchor: .leading)
            .opacity(interaction.isDockRevealed ? 1.0 : 0.0)
            .animation(
                interaction.isDockRevealed
                    ? .spring(response: 0.30, dampingFraction: 0.78)
                    : .easeInOut(duration: 0.32),
                value: interaction.isDockRevealed
            )
            .animation(.spring(response: 0.34, dampingFraction: 0.78), value: showSideCard)
            .animation(.spring(response: 0.30, dampingFraction: 0.76), value: track.isPlaying)
            .animation(.easeInOut(duration: 0.20), value: state.tonearmHintText)
            .animation(.easeInOut(duration: 0.20), value: interaction.styleToastText)
        }
        .preferredColorScheme(.dark)
    }

    // MARK: - Minimal Vertical Capsule

    @ViewBuilder
    private func verticalRail(track: NowPlayingTrack, progress: Double, phase: TimeInterval) -> some View {
        let discAngleDeg: Double = track.isPlaying ? (phase * 28.0).truncatingRemainder(dividingBy: 360.0) : 0.0
        let pulseGlow: Double = track.isPlaying ? (0.48 + 0.28 * sin(phase * 3.1)) : 0.0

        VStack(spacing: 8) {
            // Rotating mini album vinyl wrapped by a sleek circular progress arc
            Button {
                MenuBarController.shared.toggleControlWindow()
            } label: {
                ZStack {
                    Circle()
                        .stroke(Color.white.opacity(0.12), lineWidth: 2.0)
                        .frame(width: 36, height: 36)

                    if track.hasTrack && track.duration > 0.5 {
                        Circle()
                            .trim(from: 0, to: progress)
                            .stroke(
                                Self.warmGold,
                                style: StrokeStyle(lineWidth: 2.1, lineCap: .round)
                            )
                            .rotationEffect(.degrees(-90))
                            .frame(width: 36, height: 36)
                            .animation(.linear(duration: 0.20), value: progress)
                    }

                    Group {
                        if let art = track.artwork {
                            Image(nsImage: art)
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                        } else {
                            Image(nsImage: ProceduralArtwork.idleCoverImage())
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                        }
                    }
                    .frame(width: 29, height: 29)
                    .clipShape(Circle())
                    .rotationEffect(.degrees(discAngleDeg))
                    .overlay(
                        Circle()
                            .fill(Color.black.opacity(0.55))
                            .frame(width: 6, height: 6)
                            .overlay(
                                Circle()
                                    .fill(Self.warmGold.opacity(track.isPlaying ? 0.92 : 0.55))
                                    .frame(width: 2.2, height: 2.2)
                            )
                    )
                    .shadow(color: Self.warmGold.opacity(pulseGlow * 0.45), radius: 7, x: 0, y: 0)
                }
                .contentShape(Circle())
            }
            .buttonStyle(ScalePressButtonStyle())
            .help("Open iVinyl controls")

            // Kinetic 3-bar micro equalizer when playing; clean hairline dash when paused
            MicroEqualizerDivider(isPlaying: track.isPlaying, phase: phase)
                .frame(height: 10)

            // Vertical transport cluster
            VStack(spacing: 4) {
                DeckIconButton(
                    id: "prev",
                    systemName: "backward.fill",
                    size: 10.5,
                    diameter: 28,
                    hoverOffsetY: -1.5,
                    isEnabled: track.hasTrack && !track.isDemo,
                    helpText: "Previous Track",
                    interaction: interaction
                ) {
                    NowPlayingService.shared.previousTrack()
                }

                Button {
                    state.requestTogglePlayback()
                } label: {
                    ZStack {
                        if track.isPlaying {
                            Circle()
                                .stroke(Self.warmGold.opacity(0.24 + pulseGlow * 0.25), lineWidth: 1.5)
                                .frame(width: 37, height: 37)
                        }

                        Image(systemName: track.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 12.5, weight: .semibold))
                            .offset(x: track.isPlaying ? 0 : 0.9)
                            .contentTransition(.symbolEffect(.replace.downUp))
                            .foregroundStyle(track.isPlaying ? Color(red: 0.10, green: 0.08, blue: 0.06) : Color.white.opacity(0.95))
                            .frame(width: 33, height: 33)
                            .background(
                                Circle()
                                    .fill(
                                        track.isPlaying
                                            ? Self.warmGold
                                            : Color.white.opacity(interaction.hoveredButtonId == "play" ? 0.24 : 0.13)
                                    )
                            )
                            .overlay(
                                Circle()
                                    .stroke(Color.white.opacity(track.isPlaying ? 0.38 : 0.18), lineWidth: 0.75)
                            )
                    }
                    .frame(width: 38, height: 38)
                }
                .buttonStyle(ScalePressButtonStyle())
                .onHover { hovering in
                    withAnimation(.spring(response: 0.22, dampingFraction: 0.74)) {
                        interaction.hoveredButtonId = hovering ? "play" : (interaction.hoveredButtonId == "play" ? nil : interaction.hoveredButtonId)
                    }
                }
                .help(track.isPlaying ? "Pause (lift needle off disk)" : "Play (place needle on disk)")

                DeckIconButton(
                    id: "next",
                    systemName: "forward.fill",
                    size: 10.5,
                    diameter: 28,
                    hoverOffsetY: 1.5,
                    isEnabled: track.hasTrack && !track.isDemo,
                    helpText: "Next Track",
                    interaction: interaction
                ) {
                    NowPlayingService.shared.nextTrack()
                }
            }

            // Minimal vertical scrub rail
            if track.hasTrack {
                verticalScrubRail(track: track, progress: progress)
            }

            Capsule()
                .fill(Color.white.opacity(0.10))
                .frame(width: 18, height: 1)

            // Quick utility trio
            VStack(spacing: 3) {
                DeckIconButton(
                    id: "lyrics",
                    systemName: "text.quote",
                    size: 11.0,
                    diameter: 26,
                    isEnabled: true,
                    isActiveTint: state.desktopLyricsEnabled,
                    helpText: state.desktopLyricsEnabled ? "Hide Lyrics" : "Show Lyrics",
                    interaction: interaction
                ) {
                    state.desktopLyricsEnabled.toggle()
                }

                DeckIconButton(
                    id: "style",
                    systemName: state.lyricStyle.iconName,
                    size: 10.5,
                    diameter: 26,
                    isEnabled: state.desktopLyricsEnabled,
                    isActiveTint: false,
                    helpText: "Lyrics Format: \(state.lyricStyle.displayName) (Click to switch)",
                    interaction: interaction
                ) {
                    state.cycleLyricStyle()
                    interaction.flashStyleToast(state.lyricStyle.displayName)
                }

                DeckIconButton(
                    id: "settings",
                    systemName: "slider.horizontal.3",
                    size: 11.0,
                    diameter: 26,
                    isEnabled: true,
                    helpText: "Open iVinyl Settings",
                    interaction: interaction
                ) {
                    MenuBarController.shared.toggleControlWindow()
                }
            }
        }
        .padding(.vertical, 9)
        .frame(width: Self.capsuleWidth)
        .background(
            ZStack {
                VisualEffectBackdrop()
                    .clipShape(Capsule())
                Capsule()
                    .fill(Color(red: 0.06, green: 0.06, blue: 0.07).opacity(interaction.isBarHovered ? 0.78 : 0.64))
            }
        )
        .overlay(
            Capsule()
                .stroke(
                    LinearGradient(
                        colors: [
                            track.isPlaying ? Self.warmGold.opacity(interaction.isBarHovered ? 0.42 : 0.24) : Color.white.opacity(interaction.isBarHovered ? 0.26 : 0.14),
                            Color.white.opacity(interaction.isBarHovered ? 0.18 : 0.08)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.85
                )
        )
        .scaleEffect(interaction.isBarHovered ? 1.02 : 1.0)
        .shadow(color: Color.black.opacity(interaction.isBarHovered ? 0.50 : 0.38), radius: interaction.isBarHovered ? 20 : 14, x: 4, y: 6)
        .contentShape(Capsule())
        .onHover { hovering in
            withAnimation(.spring(response: 0.30, dampingFraction: 0.78)) {
                interaction.isBarHovered = hovering
            }
        }
    }

    // MARK: - Vertical Scrub Rail

    @ViewBuilder
    private func verticalScrubRail(track: NowPlayingTrack, progress: Double) -> some View {
        let trackWidth: CGFloat = interaction.isTimelineHovered ? 5.0 : 3.0
        let knobSize: CGFloat = interaction.isTimelineHovered ? 8.5 : 5.5

        GeometryReader { geo in
            let railH = geo.size.height
            let fillH = max(trackWidth, railH * progress)
            let knobY = min(max(knobSize * 0.5, railH * progress), railH - knobSize * 0.5)

            ZStack(alignment: .top) {
                Capsule()
                    .fill(Color.white.opacity(0.14))
                    .frame(width: trackWidth, height: railH)

                Capsule()
                    .fill(Self.warmGold.opacity(0.92))
                    .frame(width: trackWidth, height: fillH)

                Circle()
                    .fill(Color.white)
                    .frame(width: knobSize, height: knobSize)
                    .shadow(color: Self.warmGold.opacity(0.75), radius: 4, x: 0, y: 0)
                    .offset(y: knobY - knobSize * 0.5)
                    .opacity(interaction.isTimelineHovered || track.isPlaying ? 1.0 : 0.0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onEnded { val in
                        guard !track.isDemo, track.duration > 1 else { return }
                        let ratio = min(1.0, max(0.0, val.location.y / max(1, railH)))
                        NowPlayingService.shared.seek(to: ratio * track.duration)
                    }
            )
        }
        .frame(width: 26, height: 42)
        .onHover { hovering in
            withAnimation(.spring(response: 0.20, dampingFraction: 0.78)) {
                interaction.isTimelineHovered = hovering
            }
        }
        .help("Drag vertically to seek")
    }

    // MARK: - Slide-Out Track & Hint Callout (Visible on Hover / Tonearm Drag)

    @ViewBuilder
    private func floatingDetailCard(track: NowPlayingTrack, elapsed: Double, duration: Double) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let hint = state.tonearmHintText, !hint.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: track.isPlaying ? "record.circle.fill" : "hand.draw")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Self.warmGold)
                    Text(hint)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.94))
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(
                    Capsule()
                        .fill(Color(red: 0.07, green: 0.07, blue: 0.08).opacity(0.86))
                )
                .overlay(
                    Capsule()
                        .stroke(Color.white.opacity(0.16), lineWidth: 0.75)
                )
                .shadow(color: Color.black.opacity(0.45), radius: 10, x: 0, y: 4)
            }

            if interaction.isBarHovered {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 8) {
                        Group {
                            if let art = track.artwork {
                                Image(nsImage: art)
                                    .resizable()
                                    .aspectRatio(contentMode: .fill)
                            } else {
                                Image(nsImage: ProceduralArtwork.idleCoverImage())
                                    .resizable()
                                    .aspectRatio(contentMode: .fill)
                            }
                        }
                        .frame(width: 30, height: 30)
                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .stroke(Color.white.opacity(0.16), lineWidth: 0.7)
                        )

                        VStack(alignment: .leading, spacing: 1.5) {
                            Text(track.hasTrack ? track.title : "iVinyl Turntable")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Color.white.opacity(0.95))
                                .lineLimit(1)

                            Text(track.hasTrack ? (track.artist.isEmpty ? track.appName : track.artist) : "Drop needle on wax or press Play")
                                .font(.system(size: 10.5, weight: .regular))
                                .foregroundStyle(Color.white.opacity(0.60))
                                .lineLimit(1)
                        }
                    }

                    if track.hasTrack {
                        HStack(spacing: 6) {
                            Text("\(formatTime(elapsed)) / \(duration > 0.5 ? formatTime(duration) : "--:--")")
                                .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                                .foregroundStyle(Self.warmGold.opacity(0.88))

                            if state.desktopLyricsEnabled {
                                Text("·")
                                    .foregroundStyle(Color.white.opacity(0.32))
                                Text(state.lyricStyle.displayName)
                                    .font(.system(size: 9.5, weight: .medium))
                                    .foregroundStyle(Color.white.opacity(0.68))
                            }
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .frame(maxWidth: 218, alignment: .leading)
                .background(
                    ZStack {
                        VisualEffectBackdrop()
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Color(red: 0.06, green: 0.06, blue: 0.07).opacity(0.82))
                    }
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(Color.white.opacity(0.16), lineWidth: 0.8)
                )
                .shadow(color: Color.black.opacity(0.42), radius: 14, x: 4, y: 6)
            } else if let toast = interaction.styleToastText, !toast.isEmpty {
                HStack(spacing: 5) {
                    Image(systemName: state.lyricStyle.iconName)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Self.warmGold)
                    Text("Lyrics: \(toast)")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.92))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    Capsule()
                        .fill(Color(red: 0.07, green: 0.07, blue: 0.08).opacity(0.84))
                )
                .overlay(
                    Capsule()
                        .stroke(Color.white.opacity(0.16), lineWidth: 0.75)
                )
                .shadow(color: Color.black.opacity(0.38), radius: 8, x: 2, y: 4)
            }
        }
        .allowsHitTesting(false)
    }

    private func formatTime(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        let mins = total / 60
        let secs = total % 60
        return String(format: "%d:%02d", mins, secs)
    }
}

private struct MicroEqualizerDivider: View {
    let isPlaying: Bool
    let phase: TimeInterval

    private static let gold = Color(red: 0.95, green: 0.86, blue: 0.68)

    var body: some View {
        if isPlaying {
            HStack(alignment: .center, spacing: 2.5) {
                ForEach(0..<3, id: \.self) { idx in
                    let wave = 0.5 + 0.5 * sin(phase * (5.4 + Double(idx) * 1.7) + Double(idx) * 1.9)
                    Capsule()
                        .fill(Self.gold.opacity(0.88))
                        .frame(width: 2.0, height: 3.0 + CGFloat(wave) * 6.5)
                }
            }
        } else {
            Capsule()
                .fill(Color.white.opacity(0.12))
                .frame(width: 16, height: 1)
        }
    }
}

private struct ScalePressButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.90 : 1.0)
            .animation(.spring(response: 0.20, dampingFraction: 0.72), value: configuration.isPressed)
    }
}

private struct DeckIconButton: View {
    let id: String
    let systemName: String
    let size: CGFloat
    let diameter: CGFloat
    var hoverOffsetY: CGFloat = 0
    var isEnabled: Bool = true
    var isActiveTint: Bool = false
    let helpText: String
    @ObservedObject var interaction: DesktopControlsInteractionModel
    let action: () -> Void

    var body: some View {
        let hovered = interaction.hoveredButtonId == id
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: size, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(
                    !isEnabled
                        ? Color.white.opacity(0.24)
                        : (isActiveTint ? Color(red: 0.95, green: 0.86, blue: 0.68) : Color.white.opacity(hovered ? 0.98 : 0.74))
                )
                .offset(y: (hovered && isEnabled) ? hoverOffsetY : 0)
                .scaleEffect((hovered && isEnabled) ? 1.12 : 1.0)
                .frame(width: diameter, height: diameter)
                .background(
                    Circle()
                        .fill(
                            isActiveTint
                                ? Color(red: 0.95, green: 0.86, blue: 0.68).opacity(hovered ? 0.26 : 0.16)
                                : (hovered && isEnabled ? Color.white.opacity(0.14) : Color.clear)
                        )
                )
                .contentShape(Circle())
        }
        .buttonStyle(ScalePressButtonStyle())
        .disabled(!isEnabled)
        .help(helpText)
        .onHover { entering in
            withAnimation(.spring(response: 0.22, dampingFraction: 0.74)) {
                if entering {
                    interaction.hoveredButtonId = id
                } else if interaction.hoveredButtonId == id {
                    interaction.hoveredButtonId = nil
                }
            }
        }
    }
}
