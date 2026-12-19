import AppKit
import CoreGraphics
import Foundation

enum ProceduralArtwork {
    private static let lock = NSLock()
    private static var memoryCache: [String: NSImage] = [:]

    private static var cacheDirectory: URL? = {
        guard let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            return nil
        }
        let dir = base.appendingPathComponent("com.armank.vinyl/v3", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    private static func cachedOrBuild(key: String, builder: () -> NSImage) -> NSImage {
        lock.lock()
        if let hit = memoryCache[key] {
            lock.unlock()
            return hit
        }
        lock.unlock()

        if let dir = cacheDirectory {
            let fileURL = dir.appendingPathComponent("\(key).png")
            if FileManager.default.fileExists(atPath: fileURL.path),
               let loaded = NSImage(contentsOf: fileURL) {
                lock.lock()
                memoryCache[key] = loaded
                lock.unlock()
                return loaded
            }
        }

        let built = builder()
        lock.lock()
        memoryCache[key] = built
        lock.unlock()

        if let dir = cacheDirectory {
            let fileURL = dir.appendingPathComponent("\(key).png")
            if let tiff = built.tiffRepresentation,
               let rep = NSBitmapImageRep(data: tiff),
               let png = rep.representation(using: .png, properties: [:]) {
                try? png.write(to: fileURL, options: .atomic)
            }
        }
        return built
    }

    // MARK: - Cached Scene Thumbnails

    static func loadCachedThumbnail(for preset: VinylScenePreset) -> NSImage? {
        guard let dir = cacheDirectory else { return nil }
        let url = dir.appendingPathComponent("thumb_\(preset.rawValue).png")
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return NSImage(contentsOf: url)
    }

    static func saveCachedThumbnail(_ image: NSImage, for preset: VinylScenePreset) {
        guard let dir = cacheDirectory else { return }
        let url = dir.appendingPathComponent("thumb_\(preset.rawValue).png")
        if let tiff = image.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: url, options: .atomic)
        }
    }

    // MARK: - PBR Surface Maps

    static func oakWoodDiffuse() -> NSImage {
        cachedOrBuild(key: "oak_diffuse_512") {
            makeWoodTexture(
                size: 512,
                baseR: 0.63, baseG: 0.36, baseB: 0.16,
                darkR: 0.39, darkG: 0.20, darkB: 0.08,
                streakFreq: 36.0,
                seed: 17
            )
        }
    }

    static func oakWoodNormal() -> NSImage {
        cachedOrBuild(key: "oak_normal_512") {
            makeWoodNormalMap(size: 512, seed: 17)
        }
    }

    static func walnutPlinthDiffuse() -> NSImage {
        cachedOrBuild(key: "walnut_diffuse_512") {
            makeWoodTexture(
                size: 512,
                baseR: 0.40, baseG: 0.24, baseB: 0.12,
                darkR: 0.21, darkG: 0.11, darkB: 0.05,
                streakFreq: 42.0,
                seed: 42
            )
        }
    }

    static func darkSlateDiffuse() -> NSImage {
        cachedOrBuild(key: "slate_diffuse_512") {
            makeMineralTexture(
                size: 512,
                baseR: 0.18, baseG: 0.19, baseB: 0.21,
                variance: 0.035,
                seed: 211
            )
        }
    }

    static func terrazzoDeskDiffuse() -> NSImage {
        cachedOrBuild(key: "terrazzo_diffuse_512") {
            let size = 512
            return renderBitmap(width: size, height: size) { ctx in
                ctx.setFillColor(NSColor(calibratedRed: 0.90, green: 0.88, blue: 0.84, alpha: 1.0).cgColor)
                ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))

                let chips: [NSColor] = [
                    NSColor(calibratedRed: 0.16, green: 0.28, blue: 0.48, alpha: 0.65),
                    NSColor(calibratedRed: 0.78, green: 0.30, blue: 0.20, alpha: 0.65),
                    NSColor(calibratedRed: 0.80, green: 0.64, blue: 0.28, alpha: 0.60),
                    NSColor(calibratedRed: 0.22, green: 0.23, blue: 0.26, alpha: 0.55),
                    NSColor(calibratedRed: 0.72, green: 0.70, blue: 0.66, alpha: 0.75)
                ]
                var rng = SeededRNG(seed: 909)
                for i in 0..<720 {
                    let cx = rng.nextCGFloat() * CGFloat(size)
                    let cy = rng.nextCGFloat() * CGFloat(size)
                    let r = 3.0 + rng.nextCGFloat() * 10.0
                    let sides = 3 + Int(rng.next() % 3)
                    let path = CGMutablePath()
                    for k in 0..<sides {
                        let a = (CGFloat(k) / CGFloat(sides)) * .pi * 2.0 + rng.nextCGFloat() * 0.6
                        let rr = r * (0.65 + rng.nextCGFloat() * 0.55)
                        let pt = CGPoint(x: cx + cos(a) * rr, y: cy + sin(a) * rr)
                        if k == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
                    }
                    path.closeSubpath()
                    ctx.addPath(path)
                    ctx.setFillColor(chips[i % chips.count].cgColor)
                    ctx.fillPath()
                }
            }
        }
    }

    static func charredCedarDiffuse() -> NSImage {
        cachedOrBuild(key: "charred_cedar_512") {
            makeWoodTexture(
                size: 512,
                baseR: 0.16, baseG: 0.12, baseB: 0.09,
                darkR: 0.08, darkG: 0.05, darkB: 0.04,
                streakFreq: 52.0,
                seed: 612
            )
        }
    }

    static func hinokiWoodDiffuse() -> NSImage {
        cachedOrBuild(key: "hinoki_diffuse_512") {
            makeWoodTexture(
                size: 512,
                baseR: 0.78, baseG: 0.63, baseB: 0.43,
                darkR: 0.62, darkG: 0.46, darkB: 0.28,
                streakFreq: 46.0,
                seed: 719
            )
        }
    }

    static func travertineDeskDiffuse() -> NSImage {
        cachedOrBuild(key: "travertine_diffuse_512") {
            makeWoodTexture(
                size: 512,
                baseR: 0.76, baseG: 0.68, baseB: 0.57,
                darkR: 0.60, darkG: 0.50, darkB: 0.39,
                streakFreq: 26.0,
                seed: 833
            )
        }
    }

    static func concreteWallDiffuse() -> NSImage {
        cachedOrBuild(key: "concrete_diffuse_512") {
            makeMineralTexture(
                size: 512,
                baseR: 0.56, baseG: 0.55, baseB: 0.52,
                variance: 0.05,
                seed: 317
            )
        }
    }

    static func plasterWallDiffuse() -> NSImage {
        cachedOrBuild(key: "plaster_diffuse_512") {
            makeMineralTexture(
                size: 512,
                baseR: 0.85, baseG: 0.81, baseB: 0.75,
                variance: 0.03,
                seed: 101
            )
        }
    }

    static func plasterWallNormal() -> NSImage {
        cachedOrBuild(key: "plaster_normal_512") {
            let size = 512
            return makeParallelPixelImage(width: size, height: size) { x, y in
                let fx = Double(x) / Double(size)
                let fy = Double(y) / Double(size)
                let n1 = sin(fx * 37.0 + cos(fy * 29.0) * 1.4) * 0.5
                let n2 = cos(fy * 43.0 - sin(fx * 31.0) * 1.2) * 0.5
                return (
                    UInt8(clamping: Int(128 + n1 * 10)),
                    UInt8(clamping: Int(128 + n2 * 10)),
                    255,
                    255
                )
            }
        }
    }

    static func brushedMetalNormal() -> NSImage {
        cachedOrBuild(key: "brushed_normal_512") {
            let size = 512
            var rowNoise = [Double](repeating: 0, count: size)
            var rng = SeededRNG(seed: 73)
            for i in 0..<size {
                rowNoise[i] = (Double(rng.nextCGFloat()) - 0.5) * 2.0
            }
            return makeParallelPixelImage(width: size, height: size) { x, y in
                let ny = Int(128 + rowNoise[y] * 18.0)
                let nx = Int(128 + sin(Double(x) * 0.25 + rowNoise[y] * 3.0) * 4.0)
                return (UInt8(clamping: nx), UInt8(clamping: ny), 255, 255)
            }
        }
    }

    static func vinylGrooveNormal() -> NSImage {
        cachedOrBuild(key: "vinyl_normal_1024") {
            let size = 1024
            let half = Double(size) * 0.5
            return makeParallelPixelImage(width: size, height: size) { x, y in
                let dx = (Double(x) + 0.5 - half) / half
                let dy = (Double(y) + 0.5 - half) / half
                let r = sqrt(dx * dx + dy * dy)
                if r < 0.34 || r > 0.995 {
                    return (128, 128, 255, 255)
                }
                let invR = max(r, 0.0001)
                let ux = dx / invR
                let uy = dy / invR
                let trackGap = trackGapMask(radius: r)
                let grooveWave = cos(r * 780.0) * 0.65 + cos(r * 1560.0) * 0.35
                let slope = grooveWave * (0.34 * trackGap)
                let nx = Int(128.0 + ux * slope * 127.0)
                let ny = Int(128.0 - uy * slope * 127.0)
                return (UInt8(clamping: nx), UInt8(clamping: ny), 248, 255)
            }
        }
    }

    static func vinylGrooveRoughness() -> NSImage {
        cachedOrBuild(key: "vinyl_roughness_1024") {
            let size = 1024
            let half = Double(size) * 0.5
            return makeParallelPixelImage(width: size, height: size) { x, y in
                let dx = (Double(x) + 0.5 - half) / half
                let dy = (Double(y) + 0.5 - half) / half
                let r = sqrt(dx * dx + dy * dy)
                if r < 0.34 { return (195, 195, 195, 255) }
                if r > 0.965 { return (32, 32, 32, 255) }
                if r < 0.42 { return (26, 26, 26, 255) }
                let trackGap = trackGapMask(radius: r)
                let micro = 0.5 + 0.5 * sin(r * 780.0)
                let rough = 0.08 + trackGap * (0.09 + micro * 0.08)
                let v = UInt8(clamping: Int(rough * 255.0))
                return (v, v, v, 255)
            }
        }
    }

    // MARK: - Custom Collector Vinyl Pressing Textures

    static func frostedVinylDiffuse() -> NSImage {
        cachedOrBuild(key: "vinyl_frosted_1024") {
            let size = 1024
            let half = Double(size) * 0.5
            return makeParallelPixelImage(width: size, height: size) { x, y in
                let dx = (Double(x) + 0.5 - half) / half
                let dy = (Double(y) + 0.5 - half) / half
                let r = sqrt(dx * dx + dy * dy)
                let ang = atan2(dy, dx)
                let frostWave = 0.5 + 0.5 * cos(r * 520.0)
                let satinSheen = 0.06 * cos(ang * 2.0 - 0.8)
                let band = (r < 0.42 || r > 0.965) ? 0.86 : (0.78 + frostWave * 0.07 + satinSheen)
                let rC = UInt8(clamping: Int(band * 242.0))
                let gC = UInt8(clamping: Int(band * 248.0))
                let bC = UInt8(clamping: Int(band * 254.0))
                return (rC, gC, bC, 212)
            }
        }
    }

    static func goldVinylDiffuse() -> NSImage {
        cachedOrBuild(key: "vinyl_gold_1024") {
            let size = 1024
            let half = Double(size) * 0.5
            return makeParallelPixelImage(width: size, height: size) { x, y in
                let dx = (Double(x) + 0.5 - half) / half
                let dy = (Double(y) + 0.5 - half) / half
                let r = sqrt(dx * dx + dy * dy)
                let ang = atan2(dy, dx)
                let groove = 0.5 + 0.5 * sin(r * 660.0)
                let shimmer = 0.5 + 0.5 * cos(ang * 2.0 - 1.1)
                let l = 0.72 + groove * 0.10 + shimmer * 0.14
                let rC = UInt8(clamping: Int(min(1.0, l * 0.96) * 255.0))
                let gC = UInt8(clamping: Int(min(1.0, l * 0.76) * 255.0))
                let bC = UInt8(clamping: Int(min(1.0, l * 0.28) * 255.0))
                return (rC, gC, bC, 255)
            }
        }
    }

    static func rubyVinylDiffuse() -> NSImage {
        cachedOrBuild(key: "vinyl_ruby_1024") {
            let size = 1024
            let half = Double(size) * 0.5
            return makeParallelPixelImage(width: size, height: size) { x, y in
                let dx = (Double(x) + 0.5 - half) / half
                let dy = (Double(y) + 0.5 - half) / half
                let r = sqrt(dx * dx + dy * dy)
                let ang = atan2(dy, dx)
                let swirl = 0.5 + 0.5 * sin(ang * 2.0 + r * 5.0)
                let groove = 0.5 + 0.5 * cos(r * 700.0)
                let rr = 0.56 + swirl * 0.24 + groove * 0.08
                let gg = 0.04 + swirl * 0.06
                let bb = 0.12 + swirl * 0.09
                return (
                    UInt8(clamping: Int(rr * 255.0)),
                    UInt8(clamping: Int(gg * 255.0)),
                    UInt8(clamping: Int(bb * 255.0)),
                    236
                )
            }
        }
    }

    static func marbleVinylDiffuse() -> NSImage {
        cachedOrBuild(key: "vinyl_marble_1024") {
            let size = 1024
            let half = Double(size) * 0.5
            return makeParallelPixelImage(width: size, height: size) { x, y in
                let dx = (Double(x) + 0.5 - half) / half
                let dy = (Double(y) + 0.5 - half) / half
                let r = sqrt(dx * dx + dy * dy)
                let ang = atan2(dy, dx)
                let warp = sin(ang * 3.0 + r * 8.5 + cos(dx * 6.0 - dy * 5.0) * 1.6)
                let vein = sin(r * 16.0 - ang * 2.0 + warp * 2.1)
                let t = 0.5 + 0.5 * warp
                let isDarkVein = vein > 0.72
                let isGoldFleck = vein < -0.84
                if isGoldFleck {
                    return (222, 186, 98, 255)
                }
                if isDarkVein {
                    return (16, 48, 38, 255)
                }
                let red = 0.06 + t * 0.18
                let green = 0.30 + t * 0.36
                let blue = 0.22 + t * 0.26
                return (
                    UInt8(clamping: Int(red * 255.0)),
                    UInt8(clamping: Int(green * 255.0)),
                    UInt8(clamping: Int(blue * 255.0)),
                    255
                )
            }
        }
    }

    private static func trackGapMask(radius r: Double) -> Double {
        let gaps: [Double] = [0.51, 0.63, 0.76, 0.87]
        var mask = 1.0
        for g in gaps {
            let dist = abs(r - g)
            if dist < 0.012 {
                let t = dist / 0.012
                mask = min(mask, t * t * (3.0 - 2.0 * t))
            }
        }
        return max(0.15, mask)
    }

    static func windowBlindGobo() -> NSImage {
        cachedOrBuild(key: "blind_gobo_512") {
            let size = 512
            return renderBitmap(width: size, height: size) { ctx in
                let s = CGFloat(size)
                ctx.setFillColor(NSColor(calibratedWhite: 0.14, alpha: 1.0).cgColor)
                ctx.fill(CGRect(x: 0, y: 0, width: s, height: s))

                ctx.saveGState()
                ctx.translateBy(x: s * 0.5, y: s * 0.5)
                ctx.rotate(by: -0.54)
                ctx.translateBy(x: -s * 0.75, y: -s * 0.75)

                let slatStep: CGFloat = 53
                let litWidth: CGFloat = 31
                for i in -4..<22 {
                    let y = CGFloat(i) * slatStep
                    let grad = CGGradient(
                        colorsSpace: CGColorSpaceCreateDeviceRGB(),
                        colors: [
                            NSColor(calibratedWhite: 0.14, alpha: 1.0).cgColor,
                            NSColor(calibratedWhite: 1.0, alpha: 1.0).cgColor,
                            NSColor(calibratedWhite: 1.0, alpha: 1.0).cgColor,
                            NSColor(calibratedWhite: 0.14, alpha: 1.0).cgColor
                        ] as CFArray,
                        locations: [0.0, 0.14, 0.86, 1.0]
                    )!
                    ctx.saveGState()
                    ctx.clip(to: CGRect(x: -s, y: y, width: s * 3.0, height: litWidth))
                    ctx.drawLinearGradient(
                        grad,
                        start: CGPoint(x: 0, y: y),
                        end: CGPoint(x: 0, y: y + litWidth),
                        options: []
                    )
                    ctx.restoreGState()
                }
                ctx.restoreGState()

                ctx.saveGState()
                ctx.setFillColor(NSColor(calibratedWhite: 0.10, alpha: 0.65).cgColor)
                let leafCoords: [(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat)] = [
                    (72, 170, 92, 31, -0.45),
                    (97, 240, 108, 38, -0.22),
                    (58, 305, 100, 35, -0.68),
                    (118, 332, 82, 29, -0.10),
                    (42, 215, 80, 28, -0.82)
                ]
                for (cx, cy, rw, rh, ang) in leafCoords {
                    ctx.saveGState()
                    ctx.translateBy(x: cx, y: cy)
                    ctx.rotate(by: ang)
                    ctx.fillEllipse(in: CGRect(x: -rw / 2, y: -rh / 2, width: rw, height: rh))
                    ctx.restoreGState()
                }
                ctx.restoreGState()

                let radGrad = CGGradient(
                    colorsSpace: CGColorSpaceCreateDeviceRGB(),
                    colors: [
                        NSColor(calibratedWhite: 1.0, alpha: 0.0).cgColor,
                        NSColor(calibratedWhite: 0.16, alpha: 0.90).cgColor
                    ] as CFArray,
                    locations: [0.58, 1.0]
                )!
                ctx.drawRadialGradient(
                    radGrad,
                    startCenter: CGPoint(x: s * 0.5, y: s * 0.5), startRadius: s * 0.2,
                    endCenter: CGPoint(x: s * 0.5, y: s * 0.5), endRadius: s * 0.54,
                    options: [.drawsAfterEndLocation]
                )
            }
        }
    }

    static func botanicalCanopyGobo() -> NSImage {
        cachedOrBuild(key: "canopy_gobo_512") {
            let size = 512
            return renderBitmap(width: size, height: size) { ctx in
                let s = CGFloat(size)
                ctx.setFillColor(NSColor(calibratedWhite: 0.95, alpha: 1.0).cgColor)
                ctx.fill(CGRect(x: 0, y: 0, width: s, height: s))

                var rng = SeededRNG(seed: 551)
                ctx.setFillColor(NSColor(calibratedWhite: 0.22, alpha: 0.45).cgColor)
                for _ in 0..<28 {
                    let cx = rng.nextCGFloat() * s
                    let cy = rng.nextCGFloat() * s
                    let rw = 36 + rng.nextCGFloat() * 88
                    let rh = 14 + rng.nextCGFloat() * 28
                    let ang = rng.nextCGFloat() * .pi
                    ctx.saveGState()
                    ctx.translateBy(x: cx, y: cy)
                    ctx.rotate(by: ang)
                    ctx.fillEllipse(in: CGRect(x: -rw / 2, y: -rh / 2, width: rw, height: rh))
                    ctx.restoreGState()
                }
            }
        }
    }

    static func shojiScreenGobo() -> NSImage {
        cachedOrBuild(key: "shoji_gobo_512") {
            let size = 512
            return renderBitmap(width: size, height: size) { ctx in
                let s = CGFloat(size)
                ctx.setFillColor(NSColor(calibratedWhite: 0.88, alpha: 1.0).cgColor)
                ctx.fill(CGRect(x: 0, y: 0, width: s, height: s))

                ctx.setFillColor(NSColor(calibratedWhite: 0.16, alpha: 0.82).cgColor)
                let step: CGFloat = 86
                for i in 0...6 {
                    let p = CGFloat(i) * step
                    ctx.fill(CGRect(x: p - 5, y: 0, width: 10, height: s))
                    ctx.fill(CGRect(x: 0, y: p - 5, width: s, height: 10))
                }
            }
        }
    }

    static func contactShadowTexture() -> NSImage {
        cachedOrBuild(key: "contact_shadow_256") {
            let size = 256
            return renderBitmap(width: size, height: size) { ctx in
                let s = CGFloat(size)
                ctx.clear(CGRect(x: 0, y: 0, width: s, height: s))
                let grad = CGGradient(
                    colorsSpace: CGColorSpaceCreateDeviceRGB(),
                    colors: [
                        NSColor(calibratedWhite: 0.0, alpha: 0.65).cgColor,
                        NSColor(calibratedWhite: 0.0, alpha: 0.38).cgColor,
                        NSColor(calibratedWhite: 0.0, alpha: 0.0).cgColor
                    ] as CFArray,
                    locations: [0.0, 0.56, 1.0]
                )!
                ctx.drawRadialGradient(
                    grad,
                    startCenter: CGPoint(x: s * 0.5, y: s * 0.5), startRadius: s * 0.08,
                    endCenter: CGPoint(x: s * 0.5, y: s * 0.5), endRadius: s * 0.49,
                    options: []
                )
            }
        }
    }

    static func environmentMap(for preset: VinylScenePreset) -> NSImage {
        switch preset {
        case .listeningRoom:
            return cachedOrBuild(key: "env_listening_room") {
                makeEnvironmentMap(
                    top: NSColor(calibratedRed: 0.95, green: 0.89, blue: 0.80, alpha: 1.0),
                    horizon: NSColor(calibratedRed: 0.88, green: 0.77, blue: 0.64, alpha: 1.0),
                    bottom: NSColor(calibratedRed: 0.42, green: 0.27, blue: 0.14, alpha: 1.0),
                    hotspotCenter: CGPoint(x: 0.24, y: 0.36),
                    hotspotColor: NSColor(calibratedRed: 1.0, green: 0.93, blue: 0.80, alpha: 1.0)
                )
            }
        case .afterHours:
            return cachedOrBuild(key: "env_after_hours") {
                makeEnvironmentMap(
                    top: NSColor(calibratedRed: 0.08, green: 0.09, blue: 0.13, alpha: 1.0),
                    horizon: NSColor(calibratedRed: 0.15, green: 0.11, blue: 0.09, alpha: 1.0),
                    bottom: NSColor(calibratedRed: 0.16, green: 0.09, blue: 0.05, alpha: 1.0),
                    hotspotCenter: CGPoint(x: 0.76, y: 0.48),
                    hotspotColor: NSColor(calibratedRed: 1.0, green: 0.62, blue: 0.25, alpha: 1.0)
                )
            }
        case .turntable:
            return cachedOrBuild(key: "env_turntable") {
                makeEnvironmentMap(
                    top: NSColor(calibratedRed: 0.96, green: 0.94, blue: 0.91, alpha: 1.0),
                    horizon: NSColor(calibratedRed: 0.56, green: 0.44, blue: 0.34, alpha: 1.0),
                    bottom: NSColor(calibratedRed: 0.28, green: 0.17, blue: 0.09, alpha: 1.0),
                    hotspotCenter: CGPoint(x: 0.38, y: 0.22),
                    hotspotColor: NSColor(calibratedRed: 1.0, green: 0.96, blue: 0.90, alpha: 1.0)
                )
            }
        case .midnightTokyo:
            return cachedOrBuild(key: "env_midnight_tokyo") {
                makeEnvironmentMap(
                    top: NSColor(calibratedRed: 0.06, green: 0.09, blue: 0.16, alpha: 1.0),
                    horizon: NSColor(calibratedRed: 0.11, green: 0.12, blue: 0.22, alpha: 1.0),
                    bottom: NSColor(calibratedRed: 0.12, green: 0.07, blue: 0.10, alpha: 1.0),
                    hotspotCenter: CGPoint(x: 0.22, y: 0.40),
                    hotspotColor: NSColor(calibratedRed: 0.20, green: 0.88, blue: 0.92, alpha: 1.0)
                )
            }
        case .botanicalLoft:
            return cachedOrBuild(key: "env_botanical_loft") {
                makeEnvironmentMap(
                    top: NSColor(calibratedRed: 0.86, green: 0.92, blue: 0.83, alpha: 1.0),
                    horizon: NSColor(calibratedRed: 0.62, green: 0.72, blue: 0.56, alpha: 1.0),
                    bottom: NSColor(calibratedRed: 0.30, green: 0.24, blue: 0.14, alpha: 1.0),
                    hotspotCenter: CGPoint(x: 0.28, y: 0.30),
                    hotspotColor: NSColor(calibratedRed: 1.0, green: 0.96, blue: 0.84, alpha: 1.0)
                )
            }
        case .brutalistStudio:
            return cachedOrBuild(key: "env_brutalist_studio") {
                makeEnvironmentMap(
                    top: NSColor(calibratedRed: 0.82, green: 0.83, blue: 0.85, alpha: 1.0),
                    horizon: NSColor(calibratedRed: 0.52, green: 0.53, blue: 0.55, alpha: 1.0),
                    bottom: NSColor(calibratedRed: 0.22, green: 0.22, blue: 0.24, alpha: 1.0),
                    hotspotCenter: CGPoint(x: 0.32, y: 0.24),
                    hotspotColor: NSColor(calibratedRed: 0.98, green: 0.98, blue: 1.0, alpha: 1.0)
                )
            }
        case .bauhaus:
            return cachedOrBuild(key: "env_bauhaus") {
                makeEnvironmentMap(
                    top: NSColor(calibratedRed: 0.97, green: 0.96, blue: 0.94, alpha: 1.0),
                    horizon: NSColor(calibratedRed: 0.86, green: 0.85, blue: 0.82, alpha: 1.0),
                    bottom: NSColor(calibratedRed: 0.65, green: 0.62, blue: 0.58, alpha: 1.0),
                    hotspotCenter: CGPoint(x: 0.72, y: 0.28),
                    hotspotColor: NSColor(calibratedRed: 1.0, green: 0.98, blue: 0.92, alpha: 1.0)
                )
            }
        case .kyotoZen:
            return cachedOrBuild(key: "env_kyoto_zen") {
                makeEnvironmentMap(
                    top: NSColor(calibratedRed: 0.52, green: 0.58, blue: 0.54, alpha: 1.0),
                    horizon: NSColor(calibratedRed: 0.74, green: 0.62, blue: 0.44, alpha: 1.0),
                    bottom: NSColor(calibratedRed: 0.16, green: 0.11, blue: 0.08, alpha: 1.0),
                    hotspotCenter: CGPoint(x: 0.80, y: 0.52),
                    hotspotColor: NSColor(calibratedRed: 1.0, green: 0.74, blue: 0.36, alpha: 1.0)
                )
            }
        case .spaceAge:
            return cachedOrBuild(key: "env_space_age") {
                makeEnvironmentMap(
                    top: NSColor(calibratedRed: 0.18, green: 0.14, blue: 0.22, alpha: 1.0),
                    horizon: NSColor(calibratedRed: 0.66, green: 0.44, blue: 0.28, alpha: 1.0),
                    bottom: NSColor(calibratedRed: 0.42, green: 0.34, blue: 0.24, alpha: 1.0),
                    hotspotCenter: CGPoint(x: 0.26, y: 0.34),
                    hotspotColor: NSColor(calibratedRed: 1.0, green: 0.68, blue: 0.32, alpha: 1.0)
                )
            }
        }
    }

    // MARK: - Custom Gallery Wall Artworks (3 Radically Distinct Styles)

    static func bauhausArtImage() -> NSImage {
        cachedOrBuild(key: "art_bauhaus_768") {
            let size = 768
            return renderBitmap(width: size, height: size) { ctx in
                let s = CGFloat(size)
                ctx.setFillColor(NSColor(calibratedRed: 0.96, green: 0.935, blue: 0.885, alpha: 1.0).cgColor)
                ctx.fill(CGRect(x: 0, y: 0, width: s, height: s))

                // Soft grid paper alignment rules
                ctx.setStrokeColor(NSColor(calibratedRed: 0.15, green: 0.14, blue: 0.13, alpha: 0.10).cgColor)
                ctx.setLineWidth(1.5)
                for step in [s * 0.25, s * 0.5, s * 0.75] {
                    ctx.move(to: CGPoint(x: step, y: 44)); ctx.addLine(to: CGPoint(x: step, y: s - 44))
                    ctx.move(to: CGPoint(x: 44, y: step)); ctx.addLine(to: CGPoint(x: s - 44, y: step))
                }
                ctx.strokePath()

                // Cobalt blue quarter-circle lower left arch
                ctx.saveGState()
                ctx.setFillColor(NSColor(calibratedRed: 0.11, green: 0.30, blue: 0.56, alpha: 0.94).cgColor)
                ctx.addArc(center: CGPoint(x: s * 0.12, y: s * 0.12), radius: s * 0.44, startAngle: 0, endAngle: .pi * 0.5, clockwise: false)
                ctx.addLine(to: CGPoint(x: s * 0.12, y: s * 0.12))
                ctx.closePath()
                ctx.fillPath()
                ctx.restoreGState()

                // Ochre mustard geometric rectangle accent right
                ctx.setFillColor(NSColor(calibratedRed: 0.88, green: 0.64, blue: 0.16, alpha: 0.92).cgColor)
                ctx.fill(CGRect(x: s * 0.58, y: s * 0.14, width: s * 0.24, height: s * 0.11))

                // Vermilion orange-red circle sun upper-right
                ctx.setFillColor(NSColor(calibratedRed: 0.85, green: 0.27, blue: 0.17, alpha: 0.95).cgColor)
                ctx.fillEllipse(in: CGRect(x: s * 0.50, y: s * 0.44, width: s * 0.32, height: s * 0.32))

                // Deep pitch charcoal structural triangle & thick line
                ctx.setFillColor(NSColor(calibratedRed: 0.09, green: 0.09, blue: 0.10, alpha: 0.96).cgColor)
                ctx.fill(CGRect(x: s * 0.14, y: s * 0.62, width: s * 0.34, height: 18))
                ctx.fill(CGRect(x: s * 0.46, y: s * 0.12, width: 16, height: s * 0.72))

                ctx.fillEllipse(in: CGRect(x: s * 0.23, y: s * 0.68, width: 84, height: 84))
            }
        }
    }

    static func ukiyoeKyotoImage() -> NSImage {
        cachedOrBuild(key: "art_kyoto_ukiyoe_768") {
            let size = 768
            return renderBitmap(width: size, height: size) { ctx in
                let s = CGFloat(size)
                // Textured mulberry washi sky
                let skyGrad = CGGradient(
                    colorsSpace: CGColorSpaceCreateDeviceRGB(),
                    colors: [
                        NSColor(calibratedRed: 0.93, green: 0.88, blue: 0.77, alpha: 1.0).cgColor,
                        NSColor(calibratedRed: 0.86, green: 0.79, blue: 0.66, alpha: 1.0).cgColor
                    ] as CFArray,
                    locations: [0.0, 1.0]
                )!
                ctx.drawLinearGradient(skyGrad, start: CGPoint(x: 0, y: s), end: CGPoint(x: 0, y: 0), options: [])

                // Subtle vertical washi bamboo grain
                var rng = SeededRNG(seed: 307)
                ctx.setStrokeColor(NSColor(calibratedRed: 0.45, green: 0.36, blue: 0.24, alpha: 0.06).cgColor)
                ctx.setLineWidth(1.0)
                for _ in 0..<280 {
                    let x = rng.nextCGFloat() * s
                    let y = rng.nextCGFloat() * s
                    ctx.move(to: CGPoint(x: x, y: y))
                    ctx.addLine(to: CGPoint(x: x + rng.nextCGFloat() * 32 - 16, y: y + 4))
                }
                ctx.strokePath()

                // Vermilion Japanese sun
                ctx.setFillColor(NSColor(calibratedRed: 0.78, green: 0.22, blue: 0.14, alpha: 0.94).cgColor)
                ctx.fillEllipse(in: CGRect(x: s * 0.56, y: s * 0.52, width: s * 0.24, height: s * 0.24))

                // Far misty indigo mountain ridge
                let farMtn = CGMutablePath()
                farMtn.move(to: CGPoint(x: 0, y: 0))
                farMtn.addLine(to: CGPoint(x: 0, y: s * 0.46))
                farMtn.addLine(to: CGPoint(x: s * 0.28, y: s * 0.66))
                farMtn.addLine(to: CGPoint(x: s * 0.52, y: s * 0.44))
                farMtn.addLine(to: CGPoint(x: s * 0.78, y: s * 0.58))
                farMtn.addLine(to: CGPoint(x: s, y: s * 0.42))
                farMtn.addLine(to: CGPoint(x: s, y: 0))
                farMtn.closeSubpath()
                ctx.addPath(farMtn)
                ctx.setFillColor(NSColor(calibratedRed: 0.24, green: 0.40, blue: 0.54, alpha: 0.88).cgColor)
                ctx.fillPath()

                // Deep Prussian blue foreground mountain
                let nearMtn = CGMutablePath()
                nearMtn.move(to: CGPoint(x: 0, y: 0))
                nearMtn.addLine(to: CGPoint(x: 0, y: s * 0.32))
                nearMtn.addLine(to: CGPoint(x: s * 0.34, y: s * 0.44))
                nearMtn.addLine(to: CGPoint(x: s * 0.66, y: s * 0.30))
                nearMtn.addLine(to: CGPoint(x: s, y: s * 0.38))
                nearMtn.addLine(to: CGPoint(x: s, y: 0))
                nearMtn.closeSubpath()
                ctx.addPath(nearMtn)
                ctx.setFillColor(NSColor(calibratedRed: 0.11, green: 0.21, blue: 0.35, alpha: 0.96).cgColor)
                ctx.fillPath()

                // Layered woodblock wave curves
                for row in 0..<3 {
                    let baseY = s * CGFloat(0.18 - Double(row) * 0.06)
                    let wave = CGMutablePath()
                    wave.move(to: CGPoint(x: 0, y: 0))
                    wave.addLine(to: CGPoint(x: 0, y: baseY))
                    for xStep in stride(from: 0.0, through: 1.0, by: 0.05) {
                        let yOff = sin(xStep * .pi * 5.0 + Double(row) * 1.3) * 18.0
                        wave.addLine(to: CGPoint(x: s * CGFloat(xStep), y: baseY + CGFloat(yOff)))
                    }
                    wave.addLine(to: CGPoint(x: s, y: 0))
                    wave.closeSubpath()
                    ctx.addPath(wave)
                    let col = row == 0
                        ? NSColor(calibratedRed: 0.15, green: 0.31, blue: 0.46, alpha: 0.92)
                        : (row == 1
                            ? NSColor(calibratedRed: 0.88, green: 0.86, blue: 0.82, alpha: 0.88)
                            : NSColor(calibratedRed: 0.08, green: 0.17, blue: 0.29, alpha: 0.98))
                    ctx.setFillColor(col.cgColor)
                    ctx.fillPath()
                }

                // Traditional red Hanko artist seal in bottom right
                ctx.setFillColor(NSColor(calibratedRed: 0.78, green: 0.20, blue: 0.14, alpha: 0.92).cgColor)
                ctx.fill(CGRect(x: s * 0.84, y: s * 0.12, width: 34, height: 34))
                ctx.setStrokeColor(NSColor(calibratedRed: 0.96, green: 0.92, blue: 0.85, alpha: 0.90).cgColor)
                ctx.setLineWidth(2.5)
                ctx.stroke(CGRect(x: s * 0.84 + 5, y: s * 0.12 + 5, width: 24, height: 24))
            }
        }
    }

    static func spaceAgeOrbitalImage() -> NSImage {
        cachedOrBuild(key: "art_space_orbital_768") {
            let size = 768
            return renderBitmap(width: size, height: size) { ctx in
                let s = CGFloat(size)
                let bg = CGGradient(
                    colorsSpace: CGColorSpaceCreateDeviceRGB(),
                    colors: [
                        NSColor(calibratedRed: 0.09, green: 0.07, blue: 0.13, alpha: 1.0).cgColor,
                        NSColor(calibratedRed: 0.16, green: 0.11, blue: 0.18, alpha: 1.0).cgColor
                    ] as CFArray,
                    locations: [0.0, 1.0]
                )!
                ctx.drawLinearGradient(bg, start: CGPoint(x: 0, y: s), end: CGPoint(x: s, y: 0), options: [])

                // Warm amber-tangerine solar eclipse corona glow
                let center = CGPoint(x: s * 0.50, y: s * 0.52)
                let corona = CGGradient(
                    colorsSpace: CGColorSpaceCreateDeviceRGB(),
                    colors: [
                        NSColor(calibratedRed: 0.98, green: 0.52, blue: 0.16, alpha: 0.95).cgColor,
                        NSColor(calibratedRed: 0.90, green: 0.34, blue: 0.14, alpha: 0.40).cgColor,
                        NSColor(calibratedRed: 0.90, green: 0.34, blue: 0.14, alpha: 0.0).cgColor
                    ] as CFArray,
                    locations: [0.46, 0.72, 1.0]
                )!
                ctx.drawRadialGradient(corona, startCenter: center, startRadius: s * 0.08, endCenter: center, endRadius: s * 0.36, options: [])

                // Dark eclipse moon occluding the center
                ctx.setFillColor(NSColor(calibratedRed: 0.08, green: 0.06, blue: 0.12, alpha: 1.0).cgColor)
                ctx.fillEllipse(in: CGRect(x: center.x - s * 0.135, y: center.y - s * 0.135, width: s * 0.27, height: s * 0.27))

                // Orbital golden rings
                ctx.setStrokeColor(NSColor(calibratedRed: 0.96, green: 0.85, blue: 0.62, alpha: 0.56).cgColor)
                ctx.setLineWidth(2.0)
                for mul in [0.44, 0.60, 0.78] as [CGFloat] {
                    ctx.strokeEllipse(in: CGRect(x: center.x - s * mul * 0.5, y: center.y - s * mul * 0.5, width: s * mul, height: s * mul))
                }

                // Small tangerine planet + cream satellite dots
                ctx.setFillColor(NSColor(calibratedRed: 0.95, green: 0.44, blue: 0.18, alpha: 1.0).cgColor)
                ctx.fillEllipse(in: CGRect(x: s * 0.73, y: s * 0.33, width: 38, height: 38))
                ctx.setFillColor(NSColor(calibratedRed: 0.98, green: 0.92, blue: 0.80, alpha: 0.92).cgColor)
                ctx.fillEllipse(in: CGRect(x: s * 0.22, y: s * 0.66, width: 18, height: 18))

                var rng = SeededRNG(seed: 1972)
                ctx.setFillColor(NSColor(calibratedWhite: 0.96, alpha: 0.48).cgColor)
                for _ in 0..<65 {
                    let sx = rng.nextCGFloat() * s
                    let sy = rng.nextCGFloat() * s
                    let sr = 1.5 + rng.nextCGFloat() * 2.5
                    ctx.fillEllipse(in: CGRect(x: sx, y: sy, width: sr, height: sr))
                }
            }
        }
    }

    static func botanicalPrintImage() -> NSImage {
        if let url = ResourceLocator.url(for: "botanical_print.jpg"),
           let loaded = NSImage(contentsOf: url) {
            return loaded
        }
        return cachedOrBuild(key: "botanical_fallback") {
            renderBitmap(width: 512, height: 512) { ctx in
                ctx.setFillColor(NSColor(calibratedRed: 0.95, green: 0.93, blue: 0.88, alpha: 1.0).cgColor)
                ctx.fill(CGRect(x: 0, y: 0, width: 512, height: 512))
                ctx.setFillColor(NSColor(calibratedRed: 0.50, green: 0.58, blue: 0.44, alpha: 0.85).cgColor)
                ctx.fillEllipse(in: CGRect(x: 240, y: 180, width: 170, height: 120))
                ctx.fillEllipse(in: CGRect(x: 210, y: 90, width: 130, height: 95))
            }
        }
    }

    static func demoCoverImage() -> NSImage {
        cachedOrBuild(key: "demo_cover_512") {
            makeAlbumArt(
                topColor: NSColor(calibratedRed: 0.08, green: 0.09, blue: 0.11, alpha: 1.0),
                bottomColor: NSColor(calibratedRed: 0.14, green: 0.11, blue: 0.09, alpha: 1.0),
                accentColor: NSColor(calibratedRed: 0.88, green: 0.52, blue: 0.24, alpha: 1.0),
                title: "MIDNIGHT GROOVE",
                subtitle: "ANALOG SESSIONS • VOL. 1"
            )
        }
    }

    static func idleCoverImage() -> NSImage {
        cachedOrBuild(key: "idle_cover_ivinyl_512") {
            makeAlbumArt(
                topColor: NSColor(calibratedRed: 0.11, green: 0.11, blue: 0.12, alpha: 1.0),
                bottomColor: NSColor(calibratedRed: 0.06, green: 0.06, blue: 0.07, alpha: 1.0),
                accentColor: NSColor(calibratedRed: 0.82, green: 0.75, blue: 0.63, alpha: 1.0),
                title: "iVINYL",
                subtitle: "HI-FI LISTENING ROOM"
            )
        }
    }

    // MARK: - Helpers

    private static func makeAlbumArt(
        topColor: NSColor,
        bottomColor: NSColor,
        accentColor: NSColor,
        title: String,
        subtitle: String
    ) -> NSImage {
        let size = 512
        return renderBitmap(width: size, height: size) { ctx in
            let s = CGFloat(size)
            let grad = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: [topColor.cgColor, bottomColor.cgColor] as CFArray,
                locations: [0.0, 1.0]
            )!
            ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: s), end: CGPoint(x: s, y: 0), options: [])

            ctx.setFillColor(accentColor.withAlphaComponent(0.92).cgColor)
            ctx.fillEllipse(in: CGRect(x: s * 0.22, y: s * 0.26, width: s * 0.56, height: s * 0.56))

            ctx.setFillColor(topColor.cgColor)
            ctx.fillEllipse(in: CGRect(x: s * 0.37, y: s * 0.41, width: s * 0.26, height: s * 0.26))

            ctx.setStrokeColor(NSColor(calibratedWhite: 0.94, alpha: 0.88).cgColor)
            ctx.setLineWidth(1.8)
            ctx.strokeEllipse(in: CGRect(x: s * 0.17, y: s * 0.21, width: s * 0.66, height: s * 0.66))

            NSGraphicsContext.saveGraphicsState()
            let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: false)
            NSGraphicsContext.current = nsCtx

            let titleStyle = NSMutableParagraphStyle()
            titleStyle.alignment = .center
            let titleAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 32, weight: .bold),
                .foregroundColor: NSColor(calibratedWhite: 0.96, alpha: 0.96),
                .kern: 3.0,
                .paragraphStyle: titleStyle
            ]
            let subAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .medium),
                .foregroundColor: NSColor(calibratedWhite: 0.80, alpha: 0.85),
                .kern: 2.2,
                .paragraphStyle: titleStyle
            ]
            NSString(string: title).draw(in: CGRect(x: 30, y: 60, width: s - 60, height: 42), withAttributes: titleAttrs)
            NSString(string: subtitle).draw(in: CGRect(x: 30, y: 38, width: s - 60, height: 20), withAttributes: subAttrs)
            NSGraphicsContext.restoreGraphicsState()
        }
    }

    private static func makeEnvironmentMap(
        top: NSColor,
        horizon: NSColor,
        bottom: NSColor,
        hotspotCenter: CGPoint,
        hotspotColor: NSColor
    ) -> NSImage {
        let w = 512
        let h = 256
        return renderBitmap(width: w, height: h) { ctx in
            let fw = CGFloat(w)
            let fh = CGFloat(h)
            let grad = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: [top.cgColor, horizon.cgColor, bottom.cgColor] as CFArray,
                locations: [0.0, 0.52, 1.0]
            )!
            ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: fh), end: CGPoint(x: 0, y: 0), options: [])

            let center = CGPoint(x: hotspotCenter.x * fw, y: (1.0 - hotspotCenter.y) * fh)
            let radGrad = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: [hotspotColor.cgColor, hotspotColor.withAlphaComponent(0.0).cgColor] as CFArray,
                locations: [0.0, 1.0]
            )!
            ctx.drawRadialGradient(
                radGrad,
                startCenter: center, startRadius: 5,
                endCenter: center, endRadius: fw * 0.34,
                options: []
            )
        }
    }

    private static func makeWoodTexture(
        size: Int,
        baseR: Double, baseG: Double, baseB: Double,
        darkR: Double, darkG: Double, darkB: Double,
        streakFreq: Double,
        seed: UInt64
    ) -> NSImage {
        var rng = SeededRNG(seed: seed)
        var bandValues = [Double](repeating: 0, count: size)
        var running = 0.5
        for y in 0..<size {
            running = running * 0.72 + Double(rng.nextCGFloat()) * 0.28
            let fine = Double(rng.nextCGFloat()) * 0.22
            let slow = 0.5 + 0.5 * sin(Double(y) / Double(size) * 6.28318 * (streakFreq * 0.18))
            bandValues[y] = min(1.0, max(0.0, running * 0.68 + fine * 0.20 + slow * 0.12))
        }
        var colWave = [Double](repeating: 0, count: size)
        for x in 0..<size {
            let u = Double(x) / Double(size)
            colWave[x] = sin(u * 6.28318) * 8.0 + cos(u * 6.28318 * 2.0 + 0.7) * 4.0
        }

        return makeParallelPixelImage(width: size, height: size) { x, y in
            let shift = Int(colWave[x].rounded())
            let sy = ((y + shift) % size + size) % size
            let sy2 = ((y * 2 + shift) % size + size) % size
            let t = bandValues[sy] * 0.75 + bandValues[sy2] * 0.25
            let hash = ((x &* 73856093) ^ (sy &* 19349663)) & 255
            let pore = (hash < 3) ? -0.06 : 0.0
            let r = min(1.0, max(0.0, darkR + (baseR - darkR) * t + pore))
            let g = min(1.0, max(0.0, darkG + (baseG - darkG) * t + pore))
            let b = min(1.0, max(0.0, darkB + (baseB - darkB) * t + pore))
            return (UInt8(r * 255.0), UInt8(g * 255.0), UInt8(b * 255.0), 255)
        }
    }

    private static func makeWoodNormalMap(size: Int, seed: UInt64) -> NSImage {
        var rng = SeededRNG(seed: seed)
        var rowSlope = [Double](repeating: 0, count: size)
        var prev = 0.0
        for y in 0..<size {
            let cur = Double(rng.nextCGFloat()) - 0.5
            rowSlope[y] = (cur - prev) * 0.65
            prev = cur
        }
        return makeParallelPixelImage(width: size, height: size) { _, y in
            let ny = Int(128.0 + rowSlope[y] * 18.0)
            return (128, UInt8(clamping: ny), 255, 255)
        }
    }

    private static func makeMineralTexture(
        size: Int,
        baseR: Double, baseG: Double, baseB: Double,
        variance: Double,
        seed: UInt64
    ) -> NSImage {
        renderBitmap(width: size, height: size) { ctx in
            ctx.setFillColor(NSColor(calibratedRed: baseR, green: baseG, blue: baseB, alpha: 1.0).cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))

            var rng = SeededRNG(seed: seed)
            for _ in 0..<1800 {
                let x = rng.nextCGFloat() * CGFloat(size)
                let y = rng.nextCGFloat() * CGFloat(size)
                let r = 6 + rng.nextCGFloat() * 28
                let delta = (rng.nextCGFloat() - 0.5) * variance
                let c = NSColor(
                    calibratedRed: min(1.0, max(0.0, baseR + delta)),
                    green: min(1.0, max(0.0, baseG + delta * 0.96)),
                    blue: min(1.0, max(0.0, baseB + delta * 0.92)),
                    alpha: 0.16
                )
                ctx.setFillColor(c.cgColor)
                ctx.fillEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
            }
        }
    }

    private static func renderBitmap(width: Int, height: Int, draw: (CGContext) -> Void) -> NSImage {
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: width,
            pixelsHigh: height,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )!
        rep.size = NSSize(width: width, height: height)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let ctx = NSGraphicsContext.current!.cgContext
        draw(ctx)
        NSGraphicsContext.restoreGraphicsState()
        let img = NSImage(size: NSSize(width: width, height: height))
        img.addRepresentation(rep)
        return img
    }

    private static func makeParallelPixelImage(
        width: Int,
        height: Int,
        pixel: (Int, Int) -> (UInt8, UInt8, UInt8, UInt8)
    ) -> NSImage {
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: width,
            pixelsHigh: height,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: width * 4,
            bitsPerPixel: 32
        )!
        guard let ptr = rep.bitmapData else { return NSImage() }
        DispatchQueue.concurrentPerform(iterations: height) { y in
            let rowOffset = y * width * 4
            for x in 0..<width {
                let (r, g, b, a) = pixel(x, y)
                let idx = rowOffset + x * 4
                ptr[idx] = r
                ptr[idx + 1] = g
                ptr[idx + 2] = b
                ptr[idx + 3] = a
            }
        }
        let img = NSImage(size: NSSize(width: width, height: height))
        img.addRepresentation(rep)
        return img
    }

    private struct SeededRNG {
        private var state: UInt64
        init(seed: UInt64) { self.state = seed &* 6364136223846793005 &+ 1 }
        mutating func next() -> UInt64 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return state
        }
        mutating func nextCGFloat() -> CGFloat {
            CGFloat(next() >> 11) / CGFloat(1 << 53)
        }
    }
}
