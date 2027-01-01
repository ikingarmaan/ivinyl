import AppKit
import SwiftUI

struct ControlPanelView: View {
    @ObservedObject var state: VinylState

    var body: some View {
        ZStack {
            VisualEffectBackdrop()
                .overlay(Color(red: 0.06, green: 0.06, blue: 0.07).opacity(0.76))
                .ignoresSafeArea()

            VStack(alignment: .leading, spacing: 10) {
                headerRow
                nowPlayingCard
                tabPicker
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 10) {
                        switch state.selectedSettingsTab {
                        case .scene:
                            sceneSection
                            vinylPressingSection
                            sceneAppearanceCard
                        case .lyrics:
                            lyricsSettingsCard
                        case .desktop:
                            desktopControlsCard
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, 6)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 10)
        }
        .frame(minWidth: 344, maxWidth: .infinity, minHeight: 420, maxHeight: .infinity, alignment: .top)
        .preferredColorScheme(.dark)
    }

    private var tabPicker: some View {
        HStack(spacing: 4) {
            ForEach(SettingsTab.allCases) { tab in
                tabButton(for: tab)
            }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.white.opacity(0.055))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.white.opacity(0.08), lineWidth: 0.75)
        )
    }

    private func tabButton(for tab: SettingsTab) -> some View {
        let isSelected = (state.selectedSettingsTab == tab)
        let fg: Color = isSelected ? .white : Color(white: 0.62)
        let bg: Color = isSelected ? Color.white.opacity(0.14) : Color.clear
        return Button {
            withAnimation(.easeInOut(duration: 0.16)) {
                state.selectedSettingsTab = tab
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: tab.iconName)
                    .font(.system(size: 11, weight: .semibold))
                Text(tab.title)
                    .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
            }
            .foregroundStyle(fg)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6.5)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(bg)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Header

    private var headerRow: some View {
        HStack(alignment: .center) {
            Text("iVinyl")
                .font(.system(size: 26, weight: .regular, design: .serif))
                .italic()
                .foregroundStyle(Color(white: 0.94))

            Spacer()

            if !state.track.hasTrack {
                Button {
                    state.toggleDemoMode()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: state.demoModeActive ? "stop.fill" : "play.fill")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text(state.demoModeActive ? "Stop Preview" : "Preview Spin")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(state.demoModeActive ? Color.black : Color(white: 0.88))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        Capsule()
                            .fill(state.demoModeActive ? Color(red: 0.91, green: 0.82, blue: 0.68) : Color.white.opacity(0.09))
                    )
                    .overlay(
                        Capsule()
                            .stroke(Color.white.opacity(0.10), lineWidth: 0.5)
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Now Playing Card

    private var nowPlayingCard: some View {
        let track = state.effectiveTrack

        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 11) {
                Group {
                    if let artwork = track.artwork {
                        Image(nsImage: artwork)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                    } else {
                        Image(nsImage: ProceduralArtwork.idleCoverImage())
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                    }
                }
                .frame(width: 48, height: 48)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .stroke(Color.white.opacity(0.12), lineWidth: 0.5)
                )

                VStack(alignment: .leading, spacing: 2.5) {
                    Text(track.hasTrack ? track.title : "Nothing Playing")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(Color(white: 0.95))
                        .lineLimit(1)

                    Text(track.hasTrack ? (track.artist.isEmpty ? "Unknown Artist" : track.artist) : "Play music in any app or browser")
                        .font(.system(size: 11.5, weight: .regular))
                        .foregroundStyle(Color(white: 0.58))
                        .lineLimit(1)

                    if track.hasTrack {
                        sourceBadge(track: track)
                            .padding(.top, 1)
                    }
                }

                Spacer(minLength: 4)

                if track.hasTrack && !track.isDemo {
                    HStack(spacing: 6) {
                        Button {
                            NowPlayingService.shared.previousTrack()
                        } label: {
                            Image(systemName: "backward.fill")
                                .font(.system(size: 10))
                                .frame(width: 22, height: 22)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Color(white: 0.72))

                        Button {
                            NowPlayingService.shared.togglePlayPause()
                        } label: {
                            Image(systemName: track.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 11.5))
                                .frame(width: 24, height: 24)
                                .background(Circle().fill(Color.white.opacity(0.10)))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Color(white: 0.94))

                        Button {
                            NowPlayingService.shared.nextTrack()
                        } label: {
                            Image(systemName: "forward.fill")
                                .font(.system(size: 10))
                                .frame(width: 22, height: 22)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Color(white: 0.72))
                    }
                }
            }

            NowPlayingProgressView(track: track)
        }
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.white.opacity(0.055))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.white.opacity(0.08), lineWidth: 0.75)
        )
    }

    @ViewBuilder
    private func sourceBadge(track: NowPlayingTrack) -> some View {
        Button {
            if !track.isDemo {
                NowPlayingService.activateSourceApp(bundleId: track.bundleId, pid: track.pid)
            }
        } label: {
            HStack(spacing: 4) {
                if let icon = NowPlayingService.iconForSource(bundleId: track.bundleId, pid: track.pid) {
                    Image(nsImage: icon)
                        .resizable()
                        .frame(width: 12, height: 12)
                        .clipShape(RoundedRectangle(cornerRadius: 2.5))
                } else {
                    Image(systemName: "music.note")
                        .font(.system(size: 9.5))
                }
                Text(track.appName)
                    .font(.system(size: 11, weight: .medium))
                if !track.isDemo {
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 8, weight: .semibold))
                        .opacity(0.65)
                }
            }
            .foregroundStyle(Color(white: 0.84))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Scene Selector (3x3 Grid)

    private var sceneSection: some View {
        let columns = [
            GridItem(.flexible(), spacing: 7),
            GridItem(.flexible(), spacing: 7),
            GridItem(.flexible(), spacing: 7)
        ]

        return VStack(alignment: .leading, spacing: 6) {
            Text("Scene & Architecture")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color(white: 0.72))

            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(VinylScenePreset.allCases) { preset in
                    sceneCard(for: preset)
                }
            }
        }
    }

    private func sceneCard(for preset: VinylScenePreset) -> some View {
        let isSelected = state.selectedScene == preset
        return Button {
            withAnimation(.easeInOut(duration: 0.2)) {
                state.selectedScene = preset
            }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Color.clear
                    .aspectRatio(1.95, contentMode: .fit)
                    .overlay(
                        Group {
                            if let thumb = state.sceneThumbnails[preset] {
                                Image(nsImage: thumb)
                                    .resizable()
                                    .aspectRatio(contentMode: .fill)
                            } else {
                                LinearGradient(
                                    colors: fallbackColors(for: preset),
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            }
                        }
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .stroke(isSelected ? Color.white.opacity(0.85) : Color.white.opacity(0.10), lineWidth: isSelected ? 1.5 : 0.75)
                    )

                HStack(spacing: 3) {
                    Text(preset.displayName)
                        .font(.system(size: 10.0, weight: isSelected ? .medium : .regular))
                        .foregroundStyle(isSelected ? Color.white : Color(white: 0.68))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 10.0))
                        .foregroundStyle(isSelected ? Color.white : Color.white.opacity(0.28))
                }
            }
            .padding(4.5)
            .background(
                RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                    .fill(Color.white.opacity(isSelected ? 0.08 : 0.035))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                    .stroke(Color.white.opacity(isSelected ? 0.22 : 0.06), lineWidth: 0.75)
            )
        }
        .buttonStyle(.plain)
    }

    private func fallbackColors(for preset: VinylScenePreset) -> [Color] {
        switch preset {
        case .listeningRoom:
            return [Color(red: 0.68, green: 0.54, blue: 0.39), Color(red: 0.35, green: 0.22, blue: 0.12)]
        case .afterHours:
            return [Color(red: 0.16, green: 0.13, blue: 0.12), Color(red: 0.58, green: 0.32, blue: 0.14)]
        case .turntable:
            return [Color(red: 0.34, green: 0.21, blue: 0.11), Color(red: 0.14, green: 0.13, blue: 0.12)]
        case .midnightTokyo:
            return [Color(red: 0.07, green: 0.15, blue: 0.22), Color(red: 0.36, green: 0.10, blue: 0.24)]
        case .botanicalLoft:
            return [Color(red: 0.28, green: 0.38, blue: 0.25), Color(red: 0.52, green: 0.32, blue: 0.20)]
        case .brutalistStudio:
            return [Color(red: 0.45, green: 0.46, blue: 0.48), Color(red: 0.16, green: 0.17, blue: 0.19)]
        case .bauhaus:
            return [Color(red: 0.86, green: 0.84, blue: 0.80), Color(red: 0.11, green: 0.30, blue: 0.56)]
        case .kyotoZen:
            return [Color(red: 0.62, green: 0.46, blue: 0.28), Color(red: 0.14, green: 0.24, blue: 0.38)]
        case .spaceAge:
            return [Color(red: 0.90, green: 0.36, blue: 0.14), Color(red: 0.18, green: 0.12, blue: 0.22)]
        }
    }

    // MARK: - Vinyl Disc Pressing Selector

    private var vinylPressingSection: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("Vinyl Pressing")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color(white: 0.72))
                Spacer()
                Text(state.vinylDiscStyle.resolved(for: state.selectedScene).displayName)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Color(red: 0.95, green: 0.86, blue: 0.68))
            }

            HStack(spacing: 4) {
                ForEach(VinylDiscStyle.allCases) { disc in
                    let isSelected = state.vinylDiscStyle == disc
                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            state.vinylDiscStyle = disc
                        }
                    } label: {
                        VStack(spacing: 3) {
                            discSwatch(for: disc)
                                .frame(width: 20, height: 20)
                                .overlay(
                                    Circle()
                                        .stroke(isSelected ? Color.white : Color.white.opacity(0.22), lineWidth: isSelected ? 1.6 : 0.7)
                                )
                            Text(disc.displayName)
                                .font(.system(size: 8.8, weight: isSelected ? .semibold : .regular))
                                .foregroundStyle(isSelected ? Color.white : Color(white: 0.62))
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .padding(.horizontal, 2)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(isSelected ? Color.white.opacity(0.11) : Color.white.opacity(0.03))
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder
    private func discSwatch(for disc: VinylDiscStyle) -> some View {
        switch disc {
        case .matchScene:
            Circle()
                .fill(LinearGradient(colors: [Color.white.opacity(0.55), Color(white: 0.25)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(Image(systemName: "wand.and.stars").font(.system(size: 9, weight: .semibold)).foregroundStyle(Color.white))
        case .classicBlack:
            Circle().fill(Color(red: 0.08, green: 0.08, blue: 0.09))
                .overlay(Circle().fill(Color.orange.opacity(0.85)).frame(width: 6, height: 6))
        case .pictureDisc:
            Circle()
                .fill(AngularGradient(colors: [.orange, .pink, .purple, .blue, .orange], center: .center))
                .overlay(Circle().fill(Color.black.opacity(0.35)).frame(width: 5, height: 5))
        case .frostedClear:
            Circle().fill(LinearGradient(colors: [Color.white.opacity(0.85), Color(red: 0.75, green: 0.84, blue: 0.92).opacity(0.55)], startPoint: .topLeading, endPoint: .bottomTrailing))
        case .goldPressing:
            Circle().fill(LinearGradient(colors: [Color(red: 0.96, green: 0.82, blue: 0.36), Color(red: 0.68, green: 0.48, blue: 0.14)], startPoint: .topLeading, endPoint: .bottomTrailing))
        case .rubyGlass:
            Circle().fill(LinearGradient(colors: [Color(red: 0.90, green: 0.14, blue: 0.28), Color(red: 0.42, green: 0.04, blue: 0.10)], startPoint: .topLeading, endPoint: .bottomTrailing))
        case .emeraldMarble:
            Circle().fill(LinearGradient(colors: [Color(red: 0.20, green: 0.68, blue: 0.48), Color(red: 0.06, green: 0.26, blue: 0.20)], startPoint: .topLeading, endPoint: .bottomTrailing))
        }
    }

    // MARK: - Scene Appearance Card

    private var sceneAppearanceCard: some View {
        VStack(spacing: 0) {
            toggleRow(
                icon: "square.dashed",
                title: "Transparent background",
                isOn: $state.transparentBackground
            )
            rowDivider

            framingRow
        }
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.white.opacity(0.045))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.white.opacity(0.08), lineWidth: 0.75)
        )
    }

    // MARK: - Dedicated Lyrics Settings Tab

    private var lyricsSettingsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(spacing: 0) {
                toggleRow(
                    icon: "text.quote",
                    title: "Show lyrics on desktop",
                    isOn: $state.desktopLyricsEnabled
                )
                rowDivider
                lyricsSyncRow
            }
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.white.opacity(0.045))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.white.opacity(0.08), lineWidth: 0.75)
            )

            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text("Instagram Lyrics Formats")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color(white: 0.76))
                    Spacer()
                    Text("\(LyricDisplayStyle.allCases.count) styles")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(Color(red: 0.95, green: 0.86, blue: 0.68))
                }

                LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                    ForEach(LyricDisplayStyle.allCases) { style in
                        let selected = state.lyricStyle == style
                        Button {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                state.lyricStyle = style
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 5) {
                                    Image(systemName: style.iconName)
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .foregroundStyle(selected ? Color(red: 0.95, green: 0.86, blue: 0.68) : Color(white: 0.58))
                                    Text(style.displayName)
                                        .font(stylePreviewFont(for: style, selected: selected))
                                        .foregroundStyle(selected ? Color.white : Color(white: 0.82))
                                        .lineLimit(1)
                                    Spacer(minLength: 0)
                                    if selected {
                                        Image(systemName: "checkmark.circle.fill")
                                            .font(.system(size: 11))
                                            .foregroundStyle(Color(red: 0.95, green: 0.86, blue: 0.68))
                                    }
                                }
                                Text(styleSubtitle(for: style))
                                    .font(.system(size: 10, weight: .regular))
                                    .foregroundStyle(Color(white: 0.52))
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6.5)
                            .background(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(selected ? Color.white.opacity(0.13) : Color.white.opacity(0.04))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .stroke(selected ? Color(red: 0.95, green: 0.86, blue: 0.68).opacity(0.45) : Color.white.opacity(0.07), lineWidth: 0.85)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            // Background Quran Verses Section
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Background Quran Verses")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color(white: 0.76))
                    Spacer()
                    if state.backgroundQuranEnabled {
                        Button {
                            withAnimation(.easeInOut(duration: 0.35)) {
                                state.advanceQuranVerse()
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text("Next Verse")
                                    .font(.system(size: 10.5, weight: .medium))
                                Image(systemName: "arrow.forward.circle")
                                    .font(.system(size: 10))
                            }
                            .foregroundStyle(Color(red: 0.95, green: 0.86, blue: 0.68))
                        }
                        .buttonStyle(.plain)
                    }
                }

                VStack(spacing: 0) {
                    toggleRow(
                        icon: "moon.stars",
                        title: "Fade Quran verses in background",
                        isOn: $state.backgroundQuranEnabled
                    )

                    if state.backgroundQuranEnabled {
                        rowDivider
                        quranFadeRow
                        rowDivider
                        toggleRow(
                            icon: "character.book.closed",
                            title: "English translation",
                            isOn: $state.quranShowTranslation
                        )
                    }
                }
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.white.opacity(0.045))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Color.white.opacity(0.08), lineWidth: 0.75)
                )
            }
        }
    }

    private var quranFadeRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "sparkles")
                .font(.system(size: 12))
                .foregroundStyle(Color(white: 0.58))
                .frame(width: 18)

            Text("Fade intensity")
                .font(.system(size: 12.5, weight: .regular))
                .foregroundStyle(Color(white: 0.90))

            Spacer()

            HStack(spacing: 2) {
                ForEach(QuranFadeStyle.allCases) { style in
                    let selected = state.quranFadeStyle == style
                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            state.quranFadeStyle = style
                        }
                    } label: {
                        Text(style.displayName)
                            .font(.system(size: 10.8, weight: selected ? .semibold : .regular))
                            .foregroundStyle(selected ? Color.white : Color(white: 0.56))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(selected ? Color.white.opacity(0.14) : Color.clear)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(2)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.black.opacity(0.30))
            )
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
    }

    private func styleSubtitle(for style: LyricDisplayStyle) -> String {
        switch style {
        case .editorial: return "Classic serif italic · 3 lines"
        case .karaoke: return "Word-by-word highlight"
        case .typewriter: return "Reel monospace cursor"
        case .neon: return "Luminous glow headline"
        case .card: return "Frosted story lyric card"
        case .minimal: return "Subtle floating caption"
        }
    }

    // MARK: - Desktop & Behavior Controls Tab

    private var desktopControlsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(spacing: 0) {
                toggleRow(
                    icon: "display",
                    title: "Desktop artwork",
                    isOn: $state.desktopArtworkEnabled
                )
                rowDivider

                toggleRow(
                    icon: "display.2",
                    title: "Show on all displays",
                    isOn: $state.showOnAllDisplays
                )
                rowDivider

                toggleRow(
                    icon: "hand.tap",
                    title: "Home Desktop touch zones",
                    isOn: $state.desktopControlsEnabled
                )
                rowDivider

                toggleRow(
                    icon: "waveform.badge.magnifyingglass",
                    title: "Auto-open on song",
                    isOn: $state.autoOpenOnSong
                )
                rowDivider

                toggleRow(
                    icon: "moon.zzz",
                    title: "Quit after 1m paused",
                    isOn: $state.autoQuitWhenPaused
                )
                rowDivider

                toggleRow(
                    icon: "pause.circle",
                    title: "Hide artwork on pause",
                    isOn: $state.hideArtworkOnPause
                )
                rowDivider

                toggleRow(
                    icon: "power",
                    title: "Launch at login",
                    isOn: $state.launchAtLogin
                )
            }
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.white.opacity(0.045))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.white.opacity(0.08), lineWidth: 0.75)
            )

            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "record.circle")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color(red: 0.95, green: 0.86, blue: 0.68))
                    .padding(.top, 1)
                Text("On Home Desktop (without covering icons/art): click Left side of album poster = Previous · Center = Play/Pause · Right = Next · drag/click tonearm to spin or stop.")
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(Color(white: 0.60))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.white.opacity(0.035))
            )
        }
    }

    private func toggleRow(icon: String, title: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 13))
                .foregroundStyle(Color(white: 0.58))
                .frame(width: 18)

            Text(title)
                .font(.system(size: 12.5, weight: .regular))
                .foregroundStyle(Color(white: 0.90))

            Spacer()

            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .tint(Color(red: 0.86, green: 0.84, blue: 0.80))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    private var framingRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.up.left.and.arrow.down.right")
                .font(.system(size: 12))
                .foregroundStyle(Color(white: 0.58))
                .frame(width: 18)

            Text("Framing")
                .font(.system(size: 12.5, weight: .regular))
                .foregroundStyle(Color(white: 0.90))

            Spacer()

            HStack(spacing: 2) {
                ForEach(FramingMode.allCases) { mode in
                    let selected = state.framingMode == mode
                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            state.framingMode = mode
                        }
                    } label: {
                        Text(mode.displayName)
                            .font(.system(size: 11, weight: selected ? .semibold : .regular))
                            .foregroundStyle(selected ? Color.white : Color(white: 0.56))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(selected ? Color.white.opacity(0.14) : Color.clear)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(2)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.black.opacity(0.30))
            )
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7.5)
    }

    private var lyricsStyleSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 10) {
                Image(systemName: "sparkles")
                    .font(.system(size: 12))
                    .foregroundStyle(Color(white: 0.58))
                    .frame(width: 18)

                Text("Lyrics format")
                    .font(.system(size: 12.5, weight: .regular))
                    .foregroundStyle(Color(white: 0.90))

                Spacer()

                Text("Instagram styles")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Color(white: 0.45))
            }

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 5), GridItem(.flexible(), spacing: 5), GridItem(.flexible(), spacing: 5)], spacing: 5) {
                ForEach(LyricDisplayStyle.allCases) { style in
                    let selected = state.lyricStyle == style
                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            state.lyricStyle = style
                        }
                    } label: {
                        HStack(spacing: 4.5) {
                            Image(systemName: style.iconName)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(selected ? Color(red: 0.95, green: 0.86, blue: 0.68) : Color(white: 0.58))
                            Text(style.displayName)
                                .font(stylePreviewFont(for: style, selected: selected))
                                .foregroundStyle(selected ? Color.white : Color(white: 0.72))
                                .lineLimit(1)
                                .minimumScaleFactor(0.82)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .padding(.horizontal, 4)
                        .background(
                            RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                .fill(selected ? Color.white.opacity(0.15) : Color.black.opacity(0.24))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                .stroke(selected ? Color(red: 0.95, green: 0.86, blue: 0.68).opacity(0.42) : Color.white.opacity(0.06), lineWidth: 0.75)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.leading, 18)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private func stylePreviewFont(for style: LyricDisplayStyle, selected: Bool) -> Font {
        let w: Font.Weight = selected ? .semibold : .medium
        switch style {
        case .editorial: return .system(size: 11, weight: w, design: .serif).italic()
        case .karaoke: return .system(size: 11, weight: .bold, design: .rounded).italic()
        case .typewriter: return .system(size: 10.0, weight: w, design: .monospaced)
        case .neon: return .system(size: 10.5, weight: .bold, design: .rounded)
        case .card, .minimal: return .system(size: 11, weight: w, design: .default)
        }
    }

    private var lyricsSyncRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "timer")
                .font(.system(size: 12))
                .foregroundStyle(Color(white: 0.58))
                .frame(width: 18)

            Text("Lyrics sync")
                .font(.system(size: 12.5, weight: .regular))
                .foregroundStyle(Color(white: 0.90))

            Spacer()

            HStack(spacing: 2) {
                Button {
                    state.nudgeLyricSync(by: -0.25)
                } label: {
                    Text("-0.25s")
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(Color(white: 0.78))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3.5)
                }
                .buttonStyle(.plain)

                Button {
                    state.resetLyricSync()
                } label: {
                    let sign = state.lyricSyncOffset > 0 ? "+" : ""
                    Text("\(sign)\(String(format: "%.2fs", state.lyricSyncOffset))")
                        .font(.system(size: 10.5, weight: state.lyricSyncOffset == 0 ? .regular : .semibold, design: .monospaced))
                        .foregroundStyle(state.lyricSyncOffset == 0 ? Color(white: 0.55) : Color(red: 0.95, green: 0.86, blue: 0.70))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3.5)
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(Color.white.opacity(state.lyricSyncOffset == 0 ? 0.05 : 0.14))
                        )
                }
                .buttonStyle(.plain)

                Button {
                    state.nudgeLyricSync(by: 0.25)
                } label: {
                    Text("+0.25s")
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(Color(white: 0.78))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3.5)
                }
                .buttonStyle(.plain)
            }
            .padding(2)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.black.opacity(0.30))
            )
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7.5)
    }

    private var rowDivider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.06))
            .frame(height: 0.5)
            .padding(.leading, 40)
    }
}

private struct NowPlayingProgressView: View {
    let track: NowPlayingTrack

    var body: some View {
        TimelineView(.periodic(from: .now, by: track.isPlaying ? 0.5 : 3600)) { context in
            let elapsed = track.currentElapsed(at: context.date)
            let duration = max(0, track.duration)
            let progress = duration > 0.5 ? min(1.0, max(0.0, elapsed / duration)) : 0.0

            VStack(spacing: 4) {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.white.opacity(0.12))
                            .frame(height: 2.5)
                        Capsule()
                            .fill(Color.white.opacity(track.hasTrack ? 0.65 : 0.15))
                            .frame(width: max(0, geo.size.width * progress), height: 2.5)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { loc in
                        guard track.hasTrack && !track.isDemo && duration > 1 else { return }
                        let ratio = min(1.0, max(0.0, loc.x / max(1, geo.size.width)))
                        NowPlayingService.shared.seek(to: ratio * duration)
                    }
                }
                .frame(height: 8)

                HStack {
                    Text(track.hasTrack ? formatTime(elapsed) : "0:00")
                    Spacer()
                    Text(track.hasTrack && duration > 0 ? formatTime(duration) : "--:--")
                }
                .font(.system(size: 10, weight: .regular, design: .monospaced))
                .foregroundStyle(Color(white: 0.48))
            }
        }
    }

    private func formatTime(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        let mins = total / 60
        let secs = total % 60
        return String(format: "%d:%02d", mins, secs)
    }
}

struct VisualEffectBackdrop: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        view.appearance = NSAppearance(named: .darkAqua)
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}
