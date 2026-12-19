import AppKit
import CoreGraphics
import CoreText
import Foundation

enum LyricFrameRenderer {
    /// Renders a crisp transparent RGBA CGImage for one lyric line in the chosen Instagram-inspired format (RTL-safe).
    static func renderLineImage(
        text: String,
        isActive: Bool,
        isRTL: Bool,
        words: [LyricWord] = [],
        activeWordIndex: Int? = nil,
        inkColor: NSColor,
        glowColor: NSColor? = nil,
        style: LyricDisplayStyle = .editorial,
        subtitle: String? = nil,
        pixelWidth: Int = 840,
        pixelHeight: Int = 250
    ) -> CGImage? {
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelWidth,
            pixelsHigh: pixelHeight,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )
        guard let rep else { return nil }
        rep.size = NSSize(width: pixelWidth, height: pixelHeight)

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        guard let ctx = NSGraphicsContext.current?.cgContext else {
            NSGraphicsContext.restoreGraphicsState()
            return nil
        }

        ctx.clear(CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))

        var displayText = text
        if style == .neon && !isRTL {
            let upper = text.uppercased()
            if (upper as NSString).length == (text as NSString).length {
                displayText = upper
            }
        }

        let isCard = (style == .card && isActive)
        let effectiveInk: NSColor
        if isCard {
            effectiveInk = NSColor(calibratedRed: 0.97, green: 0.95, blue: 0.91, alpha: 0.98)
        } else {
            effectiveInk = inkColor
        }

        let finalFont = resolvedFont(for: style, isActive: isActive, isRTL: isRTL)

        let para = NSMutableParagraphStyle()
        para.alignment = .center
        para.lineBreakMode = .byWordWrapping
        para.lineHeightMultiple = (style == .karaoke || style == .neon) ? 1.04 : 1.08
        para.baseWritingDirection = isRTL ? .rightToLeft : .leftToRight

        var attrs: [NSAttributedString.Key: Any] = [
            .font: finalFont,
            .foregroundColor: effectiveInk,
            .paragraphStyle: para
        ]
        if style == .neon && !isRTL {
            attrs[.kern] = NSNumber(value: isActive ? 2.6 : 1.2)
        }

        let attrStr = NSMutableAttributedString(string: displayText, attributes: attrs)

        let totalUTF16 = (displayText as NSString).length
        if isActive && !words.isEmpty && totalUTF16 > 0 {
            let dimAlpha: CGFloat
            let sungAlpha: CGFloat
            switch style {
            case .typewriter:
                dimAlpha = 0.14
                sungAlpha = 0.95
            case .karaoke:
                dimAlpha = 0.28
                sungAlpha = 0.92
            case .neon:
                dimAlpha = 0.30
                sungAlpha = 0.90
            case .card:
                dimAlpha = 0.36
                sungAlpha = 0.90
            case .minimal:
                dimAlpha = 0.24
                sungAlpha = 0.78
            case .editorial:
                dimAlpha = 0.34
                sungAlpha = 0.86
            }

            let dimmedInk = effectiveInk.withAlphaComponent(max(0.10, effectiveInk.alphaComponent * dimAlpha))
            let sungInk = effectiveInk.withAlphaComponent(max(0.30, effectiveInk.alphaComponent * sungAlpha))

            // Dim upcoming words while keeping RTL / Devanagari ligature runs intact
            attrStr.addAttribute(.foregroundColor, value: dimmedInk, range: NSRange(location: 0, length: totalUTF16))

            if let aw = activeWordIndex, aw >= 0, aw < words.count {
                let current = words[aw]
                let sungEnd = min(totalUTF16, max(0, current.utf16Start))
                if sungEnd > 0 {
                    attrStr.addAttribute(.foregroundColor, value: sungInk, range: NSRange(location: 0, length: sungEnd))
                }
                if current.utf16Start >= 0 && current.utf16Start + current.utf16Length <= totalUTF16 {
                    attrStr.addAttribute(
                        .foregroundColor,
                        value: effectiveInk,
                        range: NSRange(location: current.utf16Start, length: current.utf16Length)
                    )
                }
            }
        }

        if isCard {
            drawStoryCardBackground(
                ctx: ctx,
                pixelWidth: pixelWidth,
                pixelHeight: pixelHeight,
                inkColor: inkColor,
                subtitle: subtitle
            )
        }

        let horizontalPad: CGFloat = isCard ? 54 : 28
        let topHeaderReserve: CGFloat = (isCard && !(subtitle ?? "").isEmpty) ? 72 : 16
        let bottomReserve: CGFloat = isCard ? 28 : 16
        let maxW = CGFloat(pixelWidth) - horizontalPad * 2
        let maxH = CGFloat(pixelHeight) - topHeaderReserve - bottomReserve

        let framesetter = CTFramesetterCreateWithAttributedString(attrStr)
        let suggested = CTFramesetterSuggestFrameSizeWithConstraints(
            framesetter,
            CFRangeMake(0, attrStr.length),
            nil,
            CGSize(width: maxW, height: maxH),
            nil
        )

        let drawH = min(maxH, ceil(suggested.height) + 8)
        let drawY = bottomReserve + (maxH - drawH) * 0.5
        let textRect = CGRect(x: horizontalPad, y: drawY, width: maxW, height: drawH)

        if style == .neon {
            let neonGlow = (glowColor ?? effectiveInk).withAlphaComponent(isActive ? 0.85 : 0.45)
            ctx.setShadow(offset: .zero, blur: isActive ? 18 : 8, color: neonGlow.cgColor)
        } else if let glowColor {
            ctx.setShadow(offset: CGSize(width: 0, height: -2), blur: 10, color: glowColor.cgColor)
        }

        let path = CGPath(rect: textRect, transform: nil)
        let frame = CTFramesetterCreateFrame(framesetter, CFRangeMake(0, attrStr.length), path, nil)
        CTFrameDraw(frame, ctx)

        NSGraphicsContext.restoreGraphicsState()
        return rep.cgImage
    }

    private static func resolvedFont(for style: LyricDisplayStyle, isActive: Bool, isRTL: Bool) -> NSFont {
        switch style {
        case .editorial:
            let size: CGFloat = isActive ? 64.0 : 44.0
            let base = NSFont.systemFont(ofSize: size, weight: isActive ? .semibold : .medium)
            if let serifDesc = base.fontDescriptor.withDesign(.serif) {
                var traits = serifDesc.symbolicTraits
                if isActive && !isRTL { traits.insert(.italic) }
                if let f = NSFont(descriptor: serifDesc.withSymbolicTraits(traits), size: size) {
                    return f
                }
            }
            return base

        case .karaoke:
            let size: CGFloat = isActive ? 66.0 : 42.0
            let base = NSFont.systemFont(ofSize: size, weight: isActive ? .heavy : .semibold)
            if !isRTL {
                var traits = base.fontDescriptor.symbolicTraits
                traits.insert(.italic)
                if let f = NSFont(descriptor: base.fontDescriptor.withSymbolicTraits(traits), size: size) {
                    return f
                }
            }
            return base

        case .typewriter:
            let size: CGFloat = isActive ? 50.0 : 35.0
            return NSFont.monospacedSystemFont(ofSize: size, weight: isActive ? .bold : .medium)

        case .neon:
            let size: CGFloat = isActive ? 58.0 : 40.0
            let base = NSFont.systemFont(ofSize: size, weight: isActive ? .bold : .semibold)
            if let roundedDesc = base.fontDescriptor.withDesign(.rounded),
               let f = NSFont(descriptor: roundedDesc, size: size) {
                return f
            }
            return base

        case .card:
            let size: CGFloat = isActive ? 54.0 : 38.0
            let base = NSFont.systemFont(ofSize: size, weight: .bold)
            if let roundedDesc = base.fontDescriptor.withDesign(.rounded),
               let f = NSFont(descriptor: roundedDesc, size: size) {
                return f
            }
            return base

        case .minimal:
            let size: CGFloat = isActive ? 56.0 : 38.0
            return NSFont.systemFont(ofSize: size, weight: isActive ? .medium : .regular)
        }
    }

    private static func drawStoryCardBackground(
        ctx: CGContext,
        pixelWidth: Int,
        pixelHeight: Int,
        inkColor: NSColor,
        subtitle: String?
    ) {
        let cardRect = CGRect(x: 24, y: 12, width: CGFloat(pixelWidth) - 48, height: CGFloat(pixelHeight) - 24)
        let cardPath = CGPath(roundedRect: cardRect, cornerWidth: 28, cornerHeight: 28, transform: nil)

        // Contrast-rich Instagram music card surface
        let isLightInk = (inkColor.usingColorSpace(.sRGB)?.brightnessComponent ?? 0.5) > 0.5
        let fillCol = isLightInk
            ? NSColor(calibratedRed: 0.05, green: 0.07, blue: 0.14, alpha: 0.88)
            : NSColor(calibratedRed: 0.10, green: 0.09, blue: 0.08, alpha: 0.88)

        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -4), blur: 12, color: NSColor.black.withAlphaComponent(0.32).cgColor)
        ctx.addPath(cardPath)
        ctx.setFillColor(fillCol.cgColor)
        ctx.fillPath()
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addPath(cardPath)
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.20).cgColor)
        ctx.setLineWidth(2.0)
        ctx.strokePath()
        ctx.restoreGState()

        if let subtitle, !subtitle.isEmpty {
            let subPara = NSMutableParagraphStyle()
            subPara.alignment = .center
            subPara.lineBreakMode = .byTruncatingTail
            let subAttr = NSAttributedString(
                string: subtitle.uppercased(),
                attributes: [
                    .font: NSFont.systemFont(ofSize: 21, weight: .semibold),
                    .foregroundColor: NSColor(calibratedRed: 0.94, green: 0.86, blue: 0.72, alpha: 0.82),
                    .kern: NSNumber(value: 1.4),
                    .paragraphStyle: subPara
                ]
            )
            let subRect = CGRect(x: 56, y: CGFloat(pixelHeight) - 66, width: CGFloat(pixelWidth) - 112, height: 30)
            let setter = CTFramesetterCreateWithAttributedString(subAttr)
            let p = CGPath(rect: subRect, transform: nil)
            let f = CTFramesetterCreateFrame(setter, CFRangeMake(0, subAttr.length), p, nil)
            CTFrameDraw(f, ctx)
        }
    }
}
