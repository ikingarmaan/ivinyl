import AppKit
import SwiftUI

final class DesktopControlsInteractionModel: ObservableObject {
    @Published var isBarHovered = false
    @Published var isTimelineHovered = false
    @Published var hoveredButtonId: String? = nil
}

struct DesktopControlsBarView: View {
    @ObservedObject var state: VinylState
    @ObservedObject var interaction: DesktopControlsInteractionModel = DesktopControlsInteractionModel()
    let viewportWidth: CGFloat

    var body: some View {
        let track = state.effectiveTrack
        let barWidth = min(615, max(410, viewportWidth * 0.44))

        VStack(spacing: 7) {
            if let hint = state.tonearmHintText, !hint.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: track.isPlaying ? "record.circle.fill" : "hand.draw")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Color(red: 0.96, green: 0.85, blue: 0.64))
                    Text(hint)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.92))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(
                    Capsule()
                        .fill(Color(red: 0.08, green: 0.08, blue: 0.09).opacity(0.84))
                )
                .overlay(
                    Capsule()
                        .stroke(Color.white.opacity(0.16), lineWidth: 0.75)
                )
                .shadow(color: Color.black.opacity(0.45), radius: 10, x: 0, y: 4)
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            }

            HStack(spacing: 11) {
                // Clickable artwork + track info opens Vinyl settings panel
                Button {
                    MenuBarController.shared.toggleControlWindow()
                } label: {
                    HStack(spacing: 9) {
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
                        .frame(width: 36, height: 36)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(track.isPlaying ? Color(red: 0.96, green: 0.85, blue: 0.64).opacity(0.55) : Color.white.opacity(0.14), lineWidth: 0.8)
                        )

                        VStack(alignment: .leading, spacing: 1.5) {
                            Text(track.hasTrack ? track.title : "iVinyl Turntable")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(Color.white.opacity(0.95))
                                .lineLimit(1)

                            Text(track.hasTrack ? (track.artist.isEmpty ? track.appName : track.artist) : "Put arm on disk or press Play")
                                .font(.system(size: 10.5, weight: .regular))
                                .foregroundStyle(Color.white.opacity(0.56))
                                .lineLimit(1)
                        }
                        .frame(minWidth: 100, maxWidth: 185, alignment: .leading)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Open iVinyl controls")

                Spacer(minLength: 4)

                // Interactive playback transport controls
                HStack(spacing: 4) {
                    DeckIconButton(
                        id: "prev",
                        systemName: "backward.fill",
                        size: 11,
                        diameter: 28,
                        isEnabled: track.hasTrack && !track.isDemo,
                        helpText: "Previous Track",
                        interaction: interaction
                    ) {
                        NowPlayingService.shared.previousTrack()
                    }

                    Button {
                        state.requestTogglePlayback()
                    } label: {
                        Image(systemName: track.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .offset(x: track.isPlaying ? 0 : 0.8)
                            .foregroundStyle(track.isPlaying ? Color(red: 0.10, green: 0.08, blue: 0.06) : Color.white.opacity(0.95))
                            .frame(width: 34, height: 34)
                            .background(
                                Circle()
                                    .fill(
                                        track.isPlaying
                                            ? Color(red: 0.95, green: 0.86, blue: 0.68)
                                            : Color.white.opacity(interaction.hoveredButtonId == "play" ? 0.22 : 0.14)
                                    )
                            )
                            .overlay(
                                Circle()
                                    .stroke(Color.white.opacity(track.isPlaying ? 0.35 : 0.18), lineWidth: 0.75)
                            )
                    }
                    .buttonStyle(ScalePressButtonStyle())
                    .onHover { hovering in
                        withAnimation(.easeInOut(duration: 0.12)) {
                            interaction.hoveredButtonId = hovering ? "play" : (interaction.hoveredButtonId == "play" ? nil : interaction.hoveredButtonId)
                        }
                    }
                    .help(track.isPlaying ? "Pause (lift needle off disk)" : "Play (place needle on disk)")

                    DeckIconButton(
                        id: "next",
                        systemName: "forward.fill",
                        size: 11,
                        diameter: 28,
                        isEnabled: track.hasTrack && !track.isDemo,
                        helpText: "Next Track",
                        interaction: interaction
                    ) {
                        NowPlayingService.shared.nextTrack()
                    }
                }

                // Scrubbable timeline progress bar
                if track.hasTrack {
                    TimelineView(.periodic(from: .now, by: track.isPlaying ? 0.5 : 3600)) { context in
                        let elapsed = track.currentElapsed(at: context.date)
                        let duration = max(0, track.duration)
                        let progress = duration > 0.5 ? min(1.0, max(0.0, elapsed / duration)) : 0.0

                        VStack(alignment: .trailing, spacing: 3) {
                            HStack(spacing: 4) {
                                Text(formatTime(elapsed))
                                Text("/")
                                    .foregroundStyle(Color.white.opacity(0.32))
                                Text(duration > 0.5 ? formatTime(duration) : "--:--")
                            }
                            .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(Color.white.opacity(0.60))

                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule()
                                        .fill(Color.white.opacity(0.16))
                                        .frame(height: interaction.isTimelineHovered ? 4.5 : 3.0)
                                    Capsule()
                                        .fill(Color(red: 0.95, green: 0.86, blue: 0.68).opacity(0.92))
                                        .frame(width: max(0, geo.size.width * progress), height: interaction.isTimelineHovered ? 4.5 : 3.0)
                                }
                                .frame(maxHeight: .infinity, alignment: .center)
                                .contentShape(Rectangle())
                                .gesture(
                                    DragGesture(minimumDistance: 0)
                                        .onEnded { val in
                                            guard !track.isDemo, duration > 1 else { return }
                                            let ratio = min(1.0, max(0.0, val.location.x / max(1, geo.size.width)))
                                            NowPlayingService.shared.seek(to: ratio * duration)
                                        }
                                )
                            }
                            .frame(width: 84, height: 14)
                            .onHover { hovering in
                                withAnimation(.easeInOut(duration: 0.14)) {
                                    interaction.isTimelineHovered = hovering
                                }
                            }
                        }
                    }
                    .padding(.leading, 2)
                }

                // Quick Lyrics + Format + Settings toggles
                HStack(spacing: 3) {
                    DeckIconButton(
                        id: "lyrics",
                        systemName: "text.quote",
                        size: 11.5,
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
                        size: 11.0,
                        diameter: 26,
                        isEnabled: state.desktopLyricsEnabled,
                        isActiveTint: false,
                        helpText: "Lyrics Format: \(state.lyricStyle.displayName) (Click to switch)",
                        interaction: interaction
                    ) {
                        state.cycleLyricStyle()
                    }

                    DeckIconButton(
                        id: "settings",
                        systemName: "slider.horizontal.3",
                        size: 11.5,
                        diameter: 26,
                        isEnabled: true,
                        helpText: "Open iVinyl Settings",
                        interaction: interaction
                    ) {
                        MenuBarController.shared.toggleControlWindow()
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .frame(width: barWidth)
            .background(
                ZStack {
                    VisualEffectBackdrop()
                        .clipShape(Capsule())
                    Capsule()
                        .fill(Color(red: 0.06, green: 0.06, blue: 0.07).opacity(interaction.isBarHovered ? 0.72 : 0.62))
                }
            )
            .overlay(
                Capsule()
                    .stroke(Color.white.opacity(interaction.isBarHovered ? 0.22 : 0.13), lineWidth: 0.85)
            )
            .shadow(color: Color.black.opacity(0.42), radius: 18, x: 0, y: 8)
            .onHover { hovering in
                withAnimation(.easeInOut(duration: 0.18)) {
                    interaction.isBarHovered = hovering
                }
            }
        }
        .animation(.easeInOut(duration: 0.18), value: state.tonearmHintText)
        .preferredColorScheme(.dark)
    }

    private func formatTime(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        let mins = total / 60
        let secs = total % 60
        return String(format: "%d:%02d", mins, secs)
    }
}

private struct ScalePressButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1.0)
            .animation(.easeOut(duration: 0.10), value: configuration.isPressed)
    }
}

private struct DeckIconButton: View {
    let id: String
    let systemName: String
    let size: CGFloat
    let diameter: CGFloat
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
                .foregroundStyle(
                    !isEnabled
                        ? Color.white.opacity(0.24)
                        : (isActiveTint ? Color(red: 0.95, green: 0.86, blue: 0.68) : Color.white.opacity(hovered ? 0.96 : 0.76))
                )
                .frame(width: diameter, height: diameter)
                .background(
                    Circle()
                        .fill(
                            isActiveTint
                                ? Color(red: 0.95, green: 0.86, blue: 0.68).opacity(hovered ? 0.24 : 0.16)
                                : (hovered && isEnabled ? Color.white.opacity(0.14) : Color.clear)
                        )
                )
                .contentShape(Circle())
        }
        .buttonStyle(ScalePressButtonStyle())
        .disabled(!isEnabled)
        .help(helpText)
        .onHover { entering in
            withAnimation(.easeInOut(duration: 0.12)) {
                if entering {
                    interaction.hoveredButtonId = id
                } else if interaction.hoveredButtonId == id {
                    interaction.hoveredButtonId = nil
                }
            }
        }
    }
}
