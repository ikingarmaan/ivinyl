import AppKit
import SwiftUI

private struct QuranWallPalette {
    let arabicColor: Color
    let englishColor: Color
    let glowColor: Color
    let shadowColor: Color
    let needsSoftScrim: Bool

    static func `for`(preset: VinylScenePreset, transparent: Bool) -> QuranWallPalette {
        if transparent {
            return QuranWallPalette(
                arabicColor: Color.white.opacity(0.96),
                englishColor: Color.white.opacity(0.76),
                glowColor: Color.white.opacity(0.32),
                shadowColor: Color.black.opacity(0.70),
                needsSoftScrim: true
            )
        }
        switch preset {
        case .listeningRoom:
            return QuranWallPalette(
                arabicColor: Color(red: 0.22, green: 0.15, blue: 0.09),
                englishColor: Color(red: 0.34, green: 0.24, blue: 0.16),
                glowColor: Color(red: 1.0, green: 0.90, blue: 0.72).opacity(0.55),
                shadowColor: Color(red: 1.0, green: 0.96, blue: 0.90).opacity(0.55),
                needsSoftScrim: false
            )
        case .bauhaus:
            return QuranWallPalette(
                arabicColor: Color(red: 0.13, green: 0.14, blue: 0.17),
                englishColor: Color(red: 0.28, green: 0.29, blue: 0.34),
                glowColor: Color.white.opacity(0.42),
                shadowColor: Color.white.opacity(0.40),
                needsSoftScrim: false
            )
        case .brutalistStudio:
            return QuranWallPalette(
                arabicColor: Color(red: 0.95, green: 0.96, blue: 0.98),
                englishColor: Color(red: 0.80, green: 0.83, blue: 0.88),
                glowColor: Color.white.opacity(0.28),
                shadowColor: Color.black.opacity(0.65),
                needsSoftScrim: false
            )
        case .botanicalLoft:
            return QuranWallPalette(
                arabicColor: Color(red: 0.97, green: 0.96, blue: 0.90),
                englishColor: Color(red: 0.86, green: 0.90, blue: 0.80),
                glowColor: Color(red: 0.85, green: 0.95, blue: 0.76).opacity(0.35),
                shadowColor: Color(red: 0.08, green: 0.12, blue: 0.06).opacity(0.68),
                needsSoftScrim: false
            )
        case .afterHours:
            return QuranWallPalette(
                arabicColor: Color(red: 0.99, green: 0.88, blue: 0.68),
                englishColor: Color(red: 0.88, green: 0.72, blue: 0.48),
                glowColor: Color(red: 1.0, green: 0.66, blue: 0.26).opacity(0.46),
                shadowColor: Color(red: 0.04, green: 0.02, blue: 0.01).opacity(0.82),
                needsSoftScrim: false
            )
        case .turntable:
            return QuranWallPalette(
                arabicColor: Color(red: 0.99, green: 0.96, blue: 0.90),
                englishColor: Color(red: 0.92, green: 0.84, blue: 0.70),
                glowColor: Color(red: 0.96, green: 0.78, blue: 0.48).opacity(0.38),
                shadowColor: Color(red: 0.10, green: 0.05, blue: 0.01).opacity(0.70),
                needsSoftScrim: false
            )
        case .midnightTokyo:
            return QuranWallPalette(
                arabicColor: Color(red: 0.90, green: 0.97, blue: 1.0),
                englishColor: Color(red: 0.74, green: 0.84, blue: 0.96),
                glowColor: Color(red: 0.26, green: 0.88, blue: 1.0).opacity(0.44),
                shadowColor: Color(red: 0.02, green: 0.02, blue: 0.08).opacity(0.85),
                needsSoftScrim: false
            )
        case .kyotoZen:
            return QuranWallPalette(
                arabicColor: Color(red: 0.98, green: 0.91, blue: 0.78),
                englishColor: Color(red: 0.86, green: 0.78, blue: 0.64),
                glowColor: Color(red: 0.98, green: 0.70, blue: 0.30).opacity(0.42),
                shadowColor: Color(red: 0.05, green: 0.03, blue: 0.02).opacity(0.82),
                needsSoftScrim: false
            )
        case .spaceAge:
            return QuranWallPalette(
                arabicColor: Color(red: 0.99, green: 0.93, blue: 0.80),
                englishColor: Color(red: 0.94, green: 0.74, blue: 0.50),
                glowColor: Color(red: 0.98, green: 0.46, blue: 0.16).opacity(0.48),
                shadowColor: Color(red: 0.06, green: 0.03, blue: 0.08).opacity(0.85),
                needsSoftScrim: false
            )
        }
    }
}

struct DesktopQuranOverlayView: View {
    @ObservedObject var state: VinylState
    let topMenuBarInset: CGFloat
    let viewportSize: CGSize

    var body: some View {
        let shouldShow = state.shouldShowBackgroundQuran
        let verse = state.activeQuranVerse
        let palette = QuranWallPalette.for(preset: state.selectedScene, transparent: state.transparentBackground)
        let usesTopLeadingWallZone = state.usesWallFrameLyrics
        let fadeStyle = state.quranFadeStyle
        let scale = max(0.84, min(1.30, viewportSize.height / 900.0))

        Group {
            if shouldShow {
                verseContent(
                    verse: verse,
                    palette: palette,
                    fadeStyle: fadeStyle,
                    showTranslation: state.quranShowTranslation,
                    usesTopLeadingWallZone: usesTopLeadingWallZone,
                    scale: scale
                )
                .id("quran-verse-\(verse.id)")
                .transition(.asymmetric(
                    insertion: .opacity.combined(with: .scale(scale: 0.985)),
                    removal: .opacity.combined(with: .scale(scale: 0.992))
                ))
            }
        }
        .frame(
            maxWidth: .infinity,
            maxHeight: .infinity,
            alignment: usesTopLeadingWallZone ? .topLeading : .top
        )
        .padding(.top, max(36, topMenuBarInset + (usesTopLeadingWallZone ? 22 : 18)))
        .padding(.leading, usesTopLeadingWallZone ? max(40, viewportSize.width * 0.05) : 48)
        .padding(.trailing, usesTopLeadingWallZone ? 32 : 48)
        .allowsHitTesting(false)
        .animation(.easeInOut(duration: 2.3), value: verse.id)
        .animation(.easeInOut(duration: 0.55), value: shouldShow)
        .animation(.easeInOut(duration: 0.5), value: state.selectedScene)
        .animation(.easeInOut(duration: 0.5), value: state.transparentBackground)
        .animation(.easeInOut(duration: 0.45), value: state.quranFadeStyle)
        .animation(.easeInOut(duration: 0.4), value: state.quranShowTranslation)
    }

    @ViewBuilder
    private func verseContent(
        verse: QuranVerse,
        palette: QuranWallPalette,
        fadeStyle: QuranFadeStyle,
        showTranslation: Bool,
        usesTopLeadingWallZone: Bool,
        scale: CGFloat
    ) -> some View {
        let arabicFontSize: CGFloat = (usesTopLeadingWallZone ? 27.0 : 32.0) * scale
        let englishFontSize: CGFloat = (usesTopLeadingWallZone ? 12.6 : 13.8) * scale
        let refFontSize: CGFloat = (usesTopLeadingWallZone ? 9.5 : 10.2) * scale
        let maxContainerW: CGFloat = usesTopLeadingWallZone
            ? min(490, viewportSize.width * 0.37)
            : min(820, viewportSize.width * 0.66)
        let textAlignment: HorizontalAlignment = usesTopLeadingWallZone ? .leading : .center
        let multiAlignment: TextAlignment = usesTopLeadingWallZone ? .leading : .center

        VStack(alignment: textAlignment, spacing: 7 * scale) {
            Text(arabicAttributedText(verse.arabic, fontSize: arabicFontSize, color: NSColor(palette.arabicColor)))
                .multilineTextAlignment(usesTopLeadingWallZone ? .trailing : .center)
                .lineLimit(2)
                .minimumScaleFactor(0.74)
                .environment(\.layoutDirection, .rightToLeft)
                .opacity(fadeStyle.primaryOpacity)
                .shadow(color: palette.glowColor, radius: 14, x: 0, y: 0)
                .shadow(color: palette.shadowColor, radius: palette.needsSoftScrim ? 10 : 5, x: 0, y: 1.5)

            ornamentDivider(
                color: palette.englishColor,
                centered: !usesTopLeadingWallZone,
                width: (usesTopLeadingWallZone ? 132 : 190) * scale
            )
            .opacity(fadeStyle.secondaryOpacity)

            if showTranslation {
                Text("“\(verse.english)”")
                    .font(.system(size: englishFontSize, weight: .regular, design: .serif))
                    .italic()
                    .foregroundStyle(palette.englishColor)
                    .multilineTextAlignment(multiAlignment)
                    .lineLimit(2)
                    .minimumScaleFactor(0.84)
                    .opacity(fadeStyle.secondaryOpacity)
                    .shadow(color: palette.shadowColor, radius: palette.needsSoftScrim ? 8 : 4, x: 0, y: 1.2)
            }

            Text(verse.reference.uppercased())
                .font(.system(size: refFontSize, weight: .semibold, design: .rounded))
                .tracking(1.6)
                .foregroundStyle(palette.englishColor.opacity(0.84))
                .opacity(fadeStyle.secondaryOpacity * 0.88)
                .shadow(color: palette.shadowColor, radius: palette.needsSoftScrim ? 6 : 3, x: 0, y: 1)
        }
        .frame(maxWidth: maxContainerW, alignment: usesTopLeadingWallZone ? .leading : .center)
        .padding(.horizontal, 14 * scale)
        .padding(.vertical, 8 * scale)
        .mask(
            LinearGradient(
                stops: [
                    .init(color: .white.opacity(0.80), location: 0.0),
                    .init(color: .white, location: 0.14),
                    .init(color: .white, location: 0.82),
                    .init(color: .white.opacity(0.64), location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }

    @ViewBuilder
    private func ornamentDivider(color: Color, centered: Bool, width: CGFloat) -> some View {
        if centered {
            Rectangle()
                .fill(
                    LinearGradient(
                        colors: [.clear, color.opacity(0.42), .clear],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .frame(width: width, height: 0.75)
        } else {
            Rectangle()
                .fill(
                    LinearGradient(
                        colors: [color.opacity(0.45), .clear],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .frame(width: width, height: 0.75)
        }
    }

    private func arabicAttributedText(_ text: String, fontSize: CGFloat, color: NSColor) -> AttributedString {
        let font = NSFont(name: "GeezaPro", size: fontSize)
            ?? NSFont(name: "Baghdad", size: fontSize)
            ?? NSFont.systemFont(ofSize: fontSize, weight: .regular)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color
        ]
        return AttributedString(NSAttributedString(string: text, attributes: attrs))
    }
}
