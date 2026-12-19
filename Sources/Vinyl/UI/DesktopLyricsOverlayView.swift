import AppKit
import SwiftUI

struct LyricsPalette {
    let activeText: Color
    let contextText: Color
    let accentGlow: Color
    let shadowColor: Color
    let needsBackdropScrim: Bool

    static func `for`(preset: VinylScenePreset, transparent: Bool) -> LyricsPalette {
        if transparent {
            return LyricsPalette(
                activeText: Color.white.opacity(0.98),
                contextText: Color.white.opacity(0.62),
                accentGlow: Color.white.opacity(0.42),
                shadowColor: Color.black.opacity(0.75),
                needsBackdropScrim: true
            )
        }
        switch preset {
        case .listeningRoom:
            return LyricsPalette(
                activeText: Color(red: 1.0, green: 0.968, blue: 0.910),
                contextText: Color(red: 0.96, green: 0.87, blue: 0.74).opacity(0.64),
                accentGlow: Color(red: 0.98, green: 0.80, blue: 0.48).opacity(0.45),
                shadowColor: Color(red: 0.14, green: 0.06, blue: 0.01).opacity(0.70),
                needsBackdropScrim: false
            )
        case .afterHours:
            return LyricsPalette(
                activeText: Color(red: 1.0, green: 0.886, blue: 0.698),
                contextText: Color(red: 0.86, green: 0.66, blue: 0.42).opacity(0.58),
                accentGlow: Color(red: 1.0, green: 0.66, blue: 0.28).opacity(0.55),
                shadowColor: Color(red: 0.05, green: 0.02, blue: 0.00).opacity(0.84),
                needsBackdropScrim: false
            )
        case .turntable:
            return LyricsPalette(
                activeText: Color(red: 1.0, green: 0.972, blue: 0.922),
                contextText: Color(red: 0.94, green: 0.84, blue: 0.70).opacity(0.60),
                accentGlow: Color(red: 0.95, green: 0.78, blue: 0.50).opacity(0.42),
                shadowColor: Color(red: 0.12, green: 0.05, blue: 0.01).opacity(0.72),
                needsBackdropScrim: false
            )
        case .midnightTokyo:
            return LyricsPalette(
                activeText: Color(red: 0.91, green: 0.985, blue: 1.0),
                contextText: Color(red: 0.76, green: 0.84, blue: 0.96).opacity(0.56),
                accentGlow: Color(red: 0.30, green: 0.90, blue: 1.0).opacity(0.55),
                shadowColor: Color(red: 0.03, green: 0.02, blue: 0.08).opacity(0.86),
                needsBackdropScrim: false
            )
        case .botanicalLoft:
            return LyricsPalette(
                activeText: Color(red: 0.968, green: 0.976, blue: 0.925),
                contextText: Color(red: 0.82, green: 0.89, blue: 0.76).opacity(0.62),
                accentGlow: Color(red: 0.76, green: 0.90, blue: 0.68).opacity(0.42),
                shadowColor: Color(red: 0.08, green: 0.10, blue: 0.05).opacity(0.74),
                needsBackdropScrim: false
            )
        case .brutalistStudio:
            return LyricsPalette(
                activeText: Color(red: 0.96, green: 0.97, blue: 0.99),
                contextText: Color(red: 0.72, green: 0.76, blue: 0.82).opacity(0.60),
                accentGlow: Color(red: 0.80, green: 0.86, blue: 0.95).opacity(0.38),
                shadowColor: Color.black.opacity(0.78),
                needsBackdropScrim: false
            )
        case .bauhaus:
            return LyricsPalette(
                activeText: Color(red: 0.11, green: 0.12, blue: 0.15),
                contextText: Color(red: 0.25, green: 0.26, blue: 0.30).opacity(0.68),
                accentGlow: Color(red: 1.0, green: 1.0, blue: 1.0).opacity(0.38),
                shadowColor: Color.white.opacity(0.45),
                needsBackdropScrim: false
            )
        case .kyotoZen:
            return LyricsPalette(
                activeText: Color(red: 0.96, green: 0.91, blue: 0.80),
                contextText: Color(red: 0.84, green: 0.76, blue: 0.62).opacity(0.64),
                accentGlow: Color(red: 0.98, green: 0.72, blue: 0.32).opacity(0.46),
                shadowColor: Color(red: 0.06, green: 0.04, blue: 0.02).opacity(0.82),
                needsBackdropScrim: false
            )
        case .spaceAge:
            return LyricsPalette(
                activeText: Color(red: 0.99, green: 0.93, blue: 0.80),
                contextText: Color(red: 0.94, green: 0.72, blue: 0.48).opacity(0.66),
                accentGlow: Color(red: 0.98, green: 0.46, blue: 0.16).opacity(0.55),
                shadowColor: Color(red: 0.06, green: 0.03, blue: 0.08).opacity(0.85),
                needsBackdropScrim: false
            )
        }
    }
}

struct DesktopLyricsOverlayView: View {
    @ObservedObject var state: VinylState
    let dockBottomInset: CGFloat
    let viewportSize: CGSize

    var body: some View {
        let track = state.effectiveTrack
        let lyrics = state.effectiveLyrics
        let palette = LyricsPalette.for(preset: state.selectedScene, transparent: state.transparentBackground)

        let showBottomOverlay = state.shouldShowDesktopLyrics && !state.usesWallFrameLyrics

        Group {
            if showBottomOverlay, let lyrics, !lyrics.isInstrumental, !lyrics.lines.isEmpty {
                TimelineView(.periodic(from: .now, by: track.isPlaying ? 0.06 : 3600)) { context in
                    let elapsed = max(0, track.currentElapsed(at: context.date) + state.lyricSyncOffset)
                    let activeIdx = lyrics.activeIndex(at: elapsed)
                    let activeWordIdx: Int? = activeIdx.flatMap { idx in
                        guard idx >= 0, idx < lyrics.lines.count else { return nil }
                        return lyrics.lines[idx].activeWordIndex(at: elapsed)
                    }
                    lyricsStage(
                        track: track,
                        lyrics: lyrics,
                        activeIndex: activeIdx,
                        activeWordIndex: activeWordIdx,
                        style: state.lyricStyle,
                        isPlaying: track.isPlaying,
                        palette: palette
                    )
                }
                .transition(.opacity.combined(with: .scale(scale: 0.97)))
            } else if showBottomOverlay, let lyrics, lyrics.isInstrumental {
                instrumentalPill(palette: palette)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .padding(.bottom, max(24, dockBottomInset + (state.shouldShowDesktopControls ? 82 : 16)))
        .padding(.horizontal, 48)
        .allowsHitTesting(false)
        .animation(.easeInOut(duration: 0.45), value: showBottomOverlay)
        .animation(.easeInOut(duration: 0.35), value: state.lyricStyle)
        .animation(.easeInOut(duration: 0.45), value: state.selectedScene)
        .animation(.easeInOut(duration: 0.45), value: state.transparentBackground)
    }

    @ViewBuilder
    private func lyricsStage(
        track: NowPlayingTrack,
        lyrics: LyricsPayload,
        activeIndex: Int?,
        activeWordIndex: Int?,
        style: LyricDisplayStyle,
        isPlaying: Bool,
        palette: LyricsPalette
    ) -> some View {
        let scale = max(0.88, min(1.35, viewportSize.height / 900.0))
        let activeFontSize: CGFloat = {
            switch style {
            case .karaoke: return 26.0 * scale
            case .typewriter: return 20.5 * scale
            case .neon: return 23.0 * scale
            case .card: return 20.0 * scale
            case .minimal: return 22.0 * scale
            case .editorial: return 24.0 * scale
            }
        }()
        let contextFontSize: CGFloat = (style == .typewriter ? 13.0 : 14.5) * scale

        let currentLine: LyricLine? = activeIndex.map { lyrics.lines[$0] }
        let prevLine: LyricLine? = style.showsContextLines ? {
            guard let idx = activeIndex, idx > 0 else { return nil }
            return lyrics.lines[idx - 1]
        }() : nil
        let nextLine: LyricLine? = style.showsContextLines ? {
            if let idx = activeIndex {
                return (idx + 1 < lyrics.lines.count) ? lyrics.lines[idx + 1] : nil
            }
            return lyrics.lines.first
        }() : nil

        if style == .card {
            // Instagram Story Card format: compact dark/tinted sticker card with mini artwork & song header
            VStack(alignment: .leading, spacing: 8 * scale) {
                HStack(spacing: 8 * scale) {
                    if let art = track.artwork {
                        Image(nsImage: art)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                            .frame(width: 28 * scale, height: 28 * scale)
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(track.title)
                            .font(.system(size: 11.5 * scale, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.95))
                            .lineLimit(1)
                        Text(track.artist.isEmpty ? track.appName : track.artist)
                            .font(.system(size: 10 * scale, weight: .regular))
                            .foregroundStyle(Color.white.opacity(0.62))
                            .lineLimit(1)
                    }
                }

                if let currentLine {
                    wordHighlightedText(
                        line: currentLine,
                        activeWordIndex: activeWordIdxIndexOrNil(activeWordIndex),
                        fontSize: activeFontSize,
                        style: style,
                        palette: palette
                    )
                    .id("card-active-\(currentLine.id)")
                    .multilineTextAlignment(currentLine.isRTL ? .trailing : .leading)
                    .lineLimit(2)
                    .minimumScaleFactor(0.78)
                    .environment(\.layoutDirection, currentLine.isRTL ? .rightToLeft : .leftToRight)
                    .transition(.asymmetric(
                        insertion: .opacity.combined(with: .offset(y: 6)),
                        removal: .opacity.combined(with: .offset(y: -6))
                    ))
                } else {
                    HStack(spacing: 6) {
                        ForEach(0..<3, id: \.self) { _ in
                            Circle().fill(Color.white.opacity(0.65)).frame(width: 5, height: 5)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            .padding(.horizontal, 18 * scale)
            .padding(.vertical, 12 * scale)
            .frame(maxWidth: min(560, viewportSize.width * 0.56), alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color(red: 0.08, green: 0.08, blue: 0.09).opacity(0.84))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Color.white.opacity(0.16), lineWidth: 0.85)
            )
            .shadow(color: Color.black.opacity(0.45), radius: 14, x: 0, y: 6)
            .opacity(isPlaying ? 1.0 : 0.65)
            .animation(.spring(response: 0.28, dampingFraction: 0.86), value: activeIndex)
            .animation(.easeInOut(duration: 0.35), value: isPlaying)
        } else {
            VStack(spacing: 5 * scale) {
                if let prevLine {
                    contextLineText(prevLine, fontSize: contextFontSize, style: style)
                        .id("prev-\(prevLine.id)")
                        .foregroundStyle(palette.contextText.opacity(0.68))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .shadow(color: palette.shadowColor, radius: 4, x: 0, y: 1.5)
                        .transition(.asymmetric(
                            insertion: .opacity.combined(with: .offset(y: 8)),
                            removal: .opacity.combined(with: .offset(y: -8))
                        ))
                }

                if let currentLine {
                    wordHighlightedText(
                        line: currentLine,
                        activeWordIndex: activeWordIndex,
                        fontSize: activeFontSize,
                        style: style,
                        palette: palette
                    )
                    .id("active-\(currentLine.id)")
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.75)
                    .environment(\.layoutDirection, currentLine.isRTL ? .rightToLeft : .leftToRight)
                    .shadow(color: palette.accentGlow, radius: style == .neon ? 18 : 12, x: 0, y: 0)
                    .shadow(color: palette.shadowColor, radius: 6, x: 0, y: 2)
                    .transition(.asymmetric(
                        insertion: .opacity
                            .combined(with: .scale(scale: style == .karaoke ? 0.90 : 0.94))
                            .combined(with: .offset(y: 12)),
                        removal: .opacity
                            .combined(with: .scale(scale: style == .karaoke ? 0.90 : 0.94))
                            .combined(with: .offset(y: -12))
                    ))
                } else {
                    // Waiting for first lyric timestamp
                    HStack(spacing: 6) {
                        ForEach(0..<3, id: \.self) { i in
                            Circle()
                                .fill(palette.activeText.opacity(0.65))
                                .frame(width: 5, height: 5)
                                .opacity(0.45 + 0.35 * Double(i == 1 ? 1 : 0))
                        }
                    }
                    .padding(.vertical, 6)
                }

                if let nextLine {
                    contextLineText(nextLine, fontSize: contextFontSize, style: style)
                        .id("next-\(nextLine.id)")
                        .foregroundStyle(palette.contextText)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .shadow(color: palette.shadowColor, radius: 4, x: 0, y: 1.5)
                        .transition(.asymmetric(
                            insertion: .opacity.combined(with: .offset(y: 10)),
                            removal: .opacity.combined(with: .offset(y: -8))
                        ))
                }
            }
            .frame(maxWidth: min(920, viewportSize.width * 0.74))
            .padding(.horizontal, palette.needsBackdropScrim ? 22 : 12)
            .padding(.vertical, palette.needsBackdropScrim ? 10 : 4)
            .background {
                if palette.needsBackdropScrim {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Color.black.opacity(0.28))
                        .blur(radius: 1.5)
                }
            }
            .opacity(isPlaying ? 1.0 : 0.62)
            .animation(.spring(response: 0.30, dampingFraction: 0.86), value: activeIndex)
            .animation(.easeInOut(duration: 0.35), value: isPlaying)
        }
    }

    private func activeWordIdxIndexOrNil(_ idx: Int?) -> Int? { idx }

    private func contextLineText(_ line: LyricLine, fontSize: CGFloat, style: LyricDisplayStyle) -> Text {
        switch style {
        case .typewriter:
            return Text(line.text).font(.system(size: fontSize, weight: .medium, design: .monospaced))
        case .karaoke:
            return Text(line.text).font(.system(size: fontSize, weight: .semibold, design: .rounded)).italic()
        case .neon, .minimal, .card:
            return Text(line.text).font(.system(size: fontSize, weight: .medium, design: .rounded))
        case .editorial:
            return Text(line.text).font(.system(size: fontSize, weight: .regular, design: .serif))
        }
    }

    private func instrumentalPill(palette: LyricsPalette) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "waveform")
                .font(.system(size: 11, weight: .medium))
            Text("Instrumental")
                .font(.system(size: 12, weight: .medium, design: .serif))
                .italic()
        }
        .foregroundStyle(palette.contextText)
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .shadow(color: palette.shadowColor, radius: 4, x: 0, y: 1.5)
    }

    private func wordHighlightedText(
        line: LyricLine,
        activeWordIndex: Int?,
        fontSize: CGFloat,
        style: LyricDisplayStyle,
        palette: LyricsPalette
    ) -> Text {
        let finalFont: NSFont = {
            switch style {
            case .editorial:
                let base = NSFont.systemFont(ofSize: fontSize, weight: .semibold)
                if let serifDesc = base.fontDescriptor.withDesign(.serif) {
                    var traits = serifDesc.symbolicTraits
                    if !line.isRTL { traits.insert(.italic) }
                    if let f = NSFont(descriptor: serifDesc.withSymbolicTraits(traits), size: fontSize) {
                        return f
                    }
                }
                return base
            case .karaoke:
                let base = NSFont.systemFont(ofSize: fontSize, weight: .heavy)
                if !line.isRTL {
                    var traits = base.fontDescriptor.symbolicTraits
                    traits.insert(.italic)
                    if let f = NSFont(descriptor: base.fontDescriptor.withSymbolicTraits(traits), size: fontSize) {
                        return f
                    }
                }
                return base
            case .typewriter:
                return NSFont.monospacedSystemFont(ofSize: fontSize, weight: .bold)
            case .neon, .card:
                let base = NSFont.systemFont(ofSize: fontSize, weight: .bold)
                if let d = base.fontDescriptor.withDesign(.rounded), let f = NSFont(descriptor: d, size: fontSize) {
                    return f
                }
                return base
            case .minimal:
                return NSFont.systemFont(ofSize: fontSize, weight: .medium)
            }
        }()

        var displayStr = line.text
        if style == .neon && !line.isRTL {
            let up = line.text.uppercased()
            if (up as NSString).length == (line.text as NSString).length {
                displayStr = up
            }
        }

        let baseColor = (style == .card) ? NSColor.white : NSColor(palette.activeText)
        var attrs: [NSAttributedString.Key: Any] = [
            .font: finalFont,
            .foregroundColor: baseColor
        ]
        if style == .neon && !line.isRTL {
            attrs[.kern] = NSNumber(value: 2.0)
        }

        let nsMutable = NSMutableAttributedString(string: displayStr, attributes: attrs)

        let totalUTF16 = (displayStr as NSString).length
        if !line.words.isEmpty && totalUTF16 > 0 {
            let dimMul: CGFloat = (style == .typewriter) ? 0.16 : (style == .minimal ? 0.28 : 0.36)
            let sungMul: CGFloat = (style == .typewriter) ? 0.96 : 0.86

            let fullColor = baseColor
            let sungColor = fullColor.withAlphaComponent(max(0.35, fullColor.alphaComponent * sungMul))
            let upcomingColor = fullColor.withAlphaComponent(max(0.14, fullColor.alphaComponent * dimMul))

            nsMutable.addAttribute(.foregroundColor, value: upcomingColor, range: NSRange(location: 0, length: totalUTF16))
            if let aw = activeWordIndex, aw >= 0, aw < line.words.count {
                let w = line.words[aw]
                let sungEnd = min(totalUTF16, max(0, w.utf16Start))
                if sungEnd > 0 {
                    nsMutable.addAttribute(.foregroundColor, value: sungColor, range: NSRange(location: 0, length: sungEnd))
                }
                if w.utf16Start >= 0 && w.utf16Start + w.utf16Length <= totalUTF16 {
                    nsMutable.addAttribute(.foregroundColor, value: fullColor, range: NSRange(location: w.utf16Start, length: w.utf16Length))
                }
            }
        }
        return Text(AttributedString(nsMutable))
    }
}
