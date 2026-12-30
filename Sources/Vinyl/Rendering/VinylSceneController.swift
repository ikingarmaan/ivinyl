import AppKit
import Foundation
import os
import SceneKit

struct ViewportMetrics: Equatable {
    var aspectRatio: CGFloat
    var topInsetFraction: CGFloat
    var bottomInsetFraction: CGFloat
    var leftInsetFraction: CGFloat
    var rightInsetFraction: CGFloat

    static let standardMacBook = ViewportMetrics(
        aspectRatio: 1440.0 / 900.0,
        topInsetFraction: 30.0 / 900.0,
        bottomInsetFraction: 92.0 / 900.0,
        leftInsetFraction: 0,
        rightInsetFraction: 0
    )

    static func from(screen: NSScreen?) -> ViewportMetrics {
        guard let screen else { return .standardMacBook }
        let f = screen.frame
        let vf = screen.visibleFrame
        guard f.width > 1, f.height > 1 else { return .standardMacBook }
        return ViewportMetrics(
            aspectRatio: f.width / f.height,
            topInsetFraction: max(0, min(0.25, (f.maxY - vf.maxY) / f.height)),
            bottomInsetFraction: max(0, min(0.30, (vf.minY - f.minY) / f.height)),
            leftInsetFraction: max(0, min(0.25, (vf.minX - f.minX) / f.width)),
            rightInsetFraction: max(0, min(0.25, (f.maxX - vf.maxX) / f.width))
        )
    }
}

final class VinylSceneController: NSObject, SCNSceneRendererDelegate, @unchecked Sendable {
    let scene = SCNScene()

    private let cameraRig = SCNNode()
    private let cameraNode = SCNNode()

    private let deskNode = SCNNode()
    private let backWallNode = SCNNode()
    private let wallFrameGroup = SCNNode()
    private let frameMatNode = SCNNode()
    private let framePrintNode = SCNNode()
    private let prevLyricNode = SCNNode()
    private let activeLyricNode = SCNNode()
    private let nextLyricNode = SCNNode()
    private var frameBarMaterial = SCNMaterial()
    private var frameMatMaterial = SCNMaterial()
    private var framePrintMaterial = SCNMaterial()
    private var prevLyricMaterial = SCNMaterial()
    private var activeLyricMaterial = SCNMaterial()
    private var nextLyricMaterial = SCNMaterial()
    private let shadowCatcherNode = SCNNode()
    private let contactShadowGroup = SCNNode()

    // Scenery-specific props
    private let tableLampGroup = SCNNode()
    private let lampShadeNode = SCNNode()
    private let lampBulbLightNode = SCNNode()

    private let tokyoDecorGroup = SCNNode()
    private let tokyoNeonLightLeftNode = SCNNode()
    private let tokyoNeonLightRightNode = SCNNode()

    private let botanicalPlantGroup = SCNNode()

    // 3 New Scenery & Hardware Designs (Bauhaus, Kyoto Zen, Space Age)
    private let bauhausDecorGroup = SCNNode()
    private let bauhausDeckAccents = SCNNode()
    private let kyotoDecorGroup = SCNNode()
    private let kyotoDeckAccents = SCNNode()
    private let kyotoLanternLightNode = SCNNode()
    private let spaceAgeDecorGroup = SCNNode()
    private let spaceAgeDeckGroup = SCNNode()
    private let spaceAgeLampLightNode = SCNNode()

    // Hero turntable & sleeve
    private let albumStandGroup = SCNNode()
    private let woodenStandNode = SCNNode()
    private let albumJacketNode = SCNNode()
    private let albumPosterOverlayNode = SCNNode()
    private var albumFrontMaterial = SCNMaterial()
    private var posterOverlayMaterial = SCNMaterial()
    private var posterOverlayCache: [String: CGImage] = [:]
    private var currentPosterHover: TurntableHitKind? = nil

    enum TurntableHitKind: Equatable {
        case tonearm
        case vinylDisc
        case powerButton
        case posterPrevious
        case posterPlayPause
        case posterNext

        var isPosterControl: Bool {
            switch self {
            case .posterPrevious, .posterPlayPause, .posterNext: return true
            default: return false
            }
        }
    }

    private let turntableGroup = SCNNode()
    private let plinthNode = SCNNode()
    private let plaqueNode = SCNNode()
    private let deckNode = SCNNode()
    private let powerButtonNode = SCNNode()
    private let platterSpinNode = SCNNode()
    private let vinylDiscNode = SCNNode()
    private var vinylTopMaterial = SCNMaterial()
    private var vinylEdgeMaterial = SCNMaterial()
    private var slipMatMaterial = SCNMaterial()
    private var centerLabelMaterial = SCNMaterial()
    private let statusLEDMaterial = SCNMaterial()
    private let tonearmPivotNode = SCNNode()
    private let tonearmLiftNode = SCNNode()
    private let elbowNode = SCNNode()
    private let headshellTipNode = SCNNode()
    private var cartridgeMaterial = SCNMaterial()

    // Reusable surface materials swapped dynamically per scenery
    private var deskMaterial = SCNMaterial()
    private var wallMaterial = SCNMaterial()
    private var plinthMaterial = SCNMaterial()
    private var standMaterial = SCNMaterial()
    private var deckMaterial = SCNMaterial()

    // Lights
    private let sunSpotLightNode = SCNNode()
    private let keyFillLightNode = SCNNode()
    private let ambientLightNode = SCNNode()
    private let warmBounceLightNode = SCNNode()

    // Runtime state
    private var currentPreset: VinylScenePreset = .listeningRoom
    private var currentDiscStyle: VinylDiscStyle = .matchScene
    private var currentFraming: FramingMode = .mid
    private var currentTransparent: Bool = false
    private var currentMetrics: ViewportMetrics = .standardMacBook
    private var currentArtworkKey: String = ""
    private var currentCoverTexture: Any = ProceduralArtwork.idleCoverImage()

    private struct LyricsRenderState {
        var payload: LyricsPayload? = nil
        var enabled: Bool = true
        var style: LyricDisplayStyle = .editorial
        var attribution: String = ""
        var lastRenderedTrackKey: String = ""
        var lastRenderedIndex: Int? = Int.min
        var lastRenderedWordIndex: Int? = Int.min
        var pendingRenderedIndex: Int? = Int.min
        var pendingRenderedWordIndex: Int? = Int.min
        var lastRenderedPreset: VinylScenePreset = .listeningRoom
        var lastRenderedStyle: LyricDisplayStyle = .editorial
        var lastRenderedAttribution: String = ""
    }
    private let lyricsLock = OSAllocatedUnfairLock(initialState: LyricsRenderState())
    private var lyricImageCache: [String: CGImage] = [:]

    private struct PlaybackPhysicsState {
        var hasTrack: Bool = false
        var isPlaying: Bool = false
        var duration: Double = 0.0
        var elapsed: Double = 0.0
        var rate: Double = 0.0
        var timestamp: TimeInterval = 0.0
        var syncOffset: Double = 0.0
        var animating: Bool = false
        var isDraggingArm: Bool = false
        var dragArmYaw: Double = 0.0
        var dragArmLift: Double = 0.12
        var hoverArm: Bool = false
        var hoverDisk: Bool = false
    }

    private var dragPointerYawOffset: Double = 0.0

    private let physicsLock = OSAllocatedUnfairLock(initialState: PlaybackPhysicsState())
    private var currentRPMVelocity: Double = 0.0
    private var platterAngle: Double = 0.0
    private var currentArmYaw: Double = 0.0
    private var currentArmLift: Double = 0.105
    private var lastFrameTime: TimeInterval = 0

    // 33 1/3 RPM = -3.4906585 rad/s
    private let targetSpinVelocity: Double = -((33.3333 / 60.0) * 2.0 * Double.pi)

    override init() {
        super.init()
        buildScene()
        applyConfiguration(
            preset: .listeningRoom,
            framing: .mid,
            transparent: false,
            metrics: .standardMacBook,
            animated: false
        )
    }

    // MARK: - Scene Construction

    private func buildScene() {
        scene.background.contents = NSColor.clear
        scene.lightingEnvironment.contents = ProceduralArtwork.environmentMap(for: .listeningRoom)
        scene.lightingEnvironment.intensity = 0.68

        setupCamera()
        setupLights()
        setupRoomAndDesk()
        setupFramedBotanicalArt()
        setupTableLamp()
        setupMidnightTokyoDecor()
        setupBotanicalLoftPlant()
        setupBauhausDecor()
        setupKyotoDecor()
        setupSpaceAgeDecor()
        setupAlbumStand()
        setupTurntable()
    }

    private func setupCamera() {
        let cam = SCNCamera()
        cam.fieldOfView = 34
        cam.projectionDirection = .vertical
        cam.zNear = 0.2
        cam.zFar = 120
        cam.wantsHDR = false
        cameraNode.camera = cam

        cameraRig.addChildNode(cameraNode)
        scene.rootNode.addChildNode(cameraRig)
    }

    private func setupLights() {
        // 1. Key / Sunlight spotlight (forward shadow mode = fast & crisp without deferred pass)
        let sun = SCNLight()
        sun.type = .spot
        sun.color = NSColor(calibratedRed: 1.0, green: 0.90, blue: 0.76, alpha: 1.0)
        sun.intensity = 960
        sun.spotInnerAngle = 46
        sun.spotOuterAngle = 88
        sun.zNear = 2.0
        sun.zFar = 45.0
        sun.castsShadow = true
        sun.shadowMode = .forward
        sun.shadowMapSize = CGSize(width: 1024, height: 1024)
        sun.shadowSampleCount = 4
        sun.shadowRadius = 3.5
        sun.shadowBias = 0.012
        sun.shadowColor = NSColor(calibratedRed: 0.05, green: 0.03, blue: 0.02, alpha: 0.70)
        sun.gobo?.contents = ProceduralArtwork.windowBlindGobo()
        sun.gobo?.intensity = 0.92
        sunSpotLightNode.light = sun
        sunSpotLightNode.position = SCNVector3(-11.5, 8.2, 8.5)
        sunSpotLightNode.look(at: SCNVector3(0.0, 2.0, -2.5))
        scene.rootNode.addChildNode(sunSpotLightNode)

        // 2. Soft skylight fill
        let fill = SCNLight()
        fill.type = .directional
        fill.color = NSColor(calibratedRed: 0.95, green: 0.94, blue: 0.92, alpha: 1.0)
        fill.intensity = 175
        fill.castsShadow = false
        keyFillLightNode.light = fill
        keyFillLightNode.position = SCNVector3(6.0, 9.0, 10.0)
        keyFillLightNode.look(at: SCNVector3(0, 0.5, 0))
        scene.rootNode.addChildNode(keyFillLightNode)

        // 3. Soft warm desk bounce light
        let bounce = SCNLight()
        bounce.type = .omni
        bounce.color = NSColor(calibratedRed: 0.96, green: 0.68, blue: 0.38, alpha: 1.0)
        bounce.intensity = 90
        bounce.attenuationStartDistance = 2.0
        bounce.attenuationEndDistance = 14.0
        warmBounceLightNode.light = bounce
        warmBounceLightNode.position = SCNVector3(0.0, 1.8, 3.6)
        scene.rootNode.addChildNode(warmBounceLightNode)

        // 4. Ambient fill
        let amb = SCNLight()
        amb.type = .ambient
        amb.color = NSColor(calibratedRed: 0.92, green: 0.88, blue: 0.82, alpha: 1.0)
        amb.intensity = 110
        ambientLightNode.light = amb
        scene.rootNode.addChildNode(ambientLightNode)
    }

    private func setupRoomAndDesk() {
        let deskGeo = SCNBox(width: 44, height: 0.6, length: 18, chamferRadius: 0.04)
        deskMaterial = SCNMaterial()
        deskMaterial.lightingModel = .physicallyBased
        deskMaterial.diffuse.contents = ProceduralArtwork.oakWoodDiffuse()
        deskMaterial.diffuse.contentsTransform = SCNMatrix4MakeScale(3.6, 1.8, 1.0)
        deskMaterial.diffuse.wrapS = .repeat
        deskMaterial.diffuse.wrapT = .repeat
        deskMaterial.normal.contents = ProceduralArtwork.oakWoodNormal()
        deskMaterial.normal.contentsTransform = SCNMatrix4MakeScale(3.6, 1.8, 1.0)
        deskMaterial.normal.wrapS = .repeat
        deskMaterial.normal.wrapT = .repeat
        deskMaterial.normal.intensity = 0.22
        deskMaterial.roughness.contents = NSNumber(value: 0.48)
        deskMaterial.metalness.contents = NSNumber(value: 0.02)
        deskGeo.materials = [deskMaterial]

        deskNode.geometry = deskGeo
        deskNode.position = SCNVector3(0, -0.30, 1.2)
        scene.rootNode.addChildNode(deskNode)

        let wallGeo = SCNPlane(width: 48, height: 26)
        wallMaterial = SCNMaterial()
        wallMaterial.lightingModel = .physicallyBased
        wallMaterial.diffuse.contents = ProceduralArtwork.plasterWallDiffuse()
        wallMaterial.diffuse.contentsTransform = SCNMatrix4MakeScale(4.5, 2.8, 1.0)
        wallMaterial.diffuse.wrapS = .repeat
        wallMaterial.diffuse.wrapT = .repeat
        wallMaterial.normal.contents = ProceduralArtwork.plasterWallNormal()
        wallMaterial.normal.contentsTransform = SCNMatrix4MakeScale(4.5, 2.8, 1.0)
        wallMaterial.normal.wrapS = .repeat
        wallMaterial.normal.wrapT = .repeat
        wallMaterial.normal.intensity = 0.20
        wallMaterial.roughness.contents = NSNumber(value: 0.88)
        wallMaterial.metalness.contents = NSNumber(value: 0.0)
        wallGeo.materials = [wallMaterial]

        backWallNode.geometry = wallGeo
        backWallNode.position = SCNVector3(0, 6.8, -3.5)
        scene.rootNode.addChildNode(backWallNode)

        // Transparent mode shadow catcher + soft contact AO shadows
        let catcherGeo = SCNPlane(width: 42, height: 22)
        let catcherMat = SCNMaterial()
        catcherMat.lightingModel = .shadowOnly
        catcherMat.diffuse.contents = NSColor.black
        catcherGeo.materials = [catcherMat]
        shadowCatcherNode.geometry = catcherGeo
        shadowCatcherNode.eulerAngles = SCNVector3(-Double.pi / 2.0, 0, 0)
        shadowCatcherNode.position = SCNVector3(0, 0.002, 0.6)
        shadowCatcherNode.isHidden = true
        scene.rootNode.addChildNode(shadowCatcherNode)

        let contactTex = ProceduralArtwork.contactShadowTexture()
        let aoMat = SCNMaterial()
        aoMat.lightingModel = .constant
        aoMat.diffuse.contents = NSColor.black
        aoMat.transparent.contents = contactTex
        aoMat.transparencyMode = .aOne
        aoMat.readsFromDepthBuffer = true
        aoMat.writesToDepthBuffer = false

        let standAO = SCNPlane(width: 4.1, height: 1.85)
        standAO.materials = [aoMat]
        let standAONode = SCNNode(geometry: standAO)
        standAONode.name = "standAO"
        standAONode.eulerAngles = SCNVector3(-Double.pi / 2.0, 0.14, 0)
        standAONode.position = SCNVector3(-2.35, 0.008, 0.30)
        contactShadowGroup.addChildNode(standAONode)

        let deckAO = SCNPlane(width: 5.7, height: 4.8)
        deckAO.materials = [aoMat]
        let deckAONode = SCNNode(geometry: deckAO)
        deckAONode.name = "deckAO"
        deckAONode.eulerAngles = SCNVector3(-Double.pi / 2.0, -0.05, 0)
        deckAONode.position = SCNVector3(1.55, 0.008, 0.34)
        contactShadowGroup.addChildNode(deckAONode)

        contactShadowGroup.isHidden = true
        scene.rootNode.addChildNode(contactShadowGroup)
    }

    private func setupFramedBotanicalArt() {
        wallFrameGroup.position = SCNVector3(1.10, 3.16, -3.40)

        let outerW: CGFloat = 3.45
        let outerH: CGFloat = 3.25
        let frameThick: CGFloat = 0.12
        frameBarMaterial = SCNMaterial()
        frameBarMaterial.lightingModel = .physicallyBased
        frameBarMaterial.diffuse.contents = ProceduralArtwork.walnutPlinthDiffuse()
        frameBarMaterial.roughness.contents = NSNumber(value: 0.45)

        let bars: [(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat)] = [
            (outerW, frameThick, 0, outerH / 2 - frameThick / 2, 0),
            (outerW, frameThick, 0, -outerH / 2 + frameThick / 2, 0),
            (frameThick, outerH - frameThick * 2, -outerW / 2 + frameThick / 2, 0, 0),
            (frameThick, outerH - frameThick * 2, outerW / 2 - frameThick / 2, 0, 0)
        ]
        for (bw, bh, bx, by, bz) in bars {
            let geo = SCNBox(width: bw, height: bh, length: 0.15, chamferRadius: 0.015)
            geo.materials = [frameBarMaterial]
            let node = SCNNode(geometry: geo)
            node.position = SCNVector3(bx, by, bz)
            wallFrameGroup.addChildNode(node)
        }

        let matGeo = SCNBox(width: outerW - frameThick * 1.9, height: outerH - frameThick * 1.9, length: 0.03, chamferRadius: 0)
        frameMatMaterial = SCNMaterial()
        frameMatMaterial.lightingModel = .physicallyBased
        frameMatMaterial.diffuse.contents = NSColor(calibratedRed: 0.94, green: 0.92, blue: 0.88, alpha: 1.0)
        frameMatMaterial.roughness.contents = NSNumber(value: 0.85)
        matGeo.materials = [frameMatMaterial]
        frameMatNode.geometry = matGeo
        frameMatNode.position = SCNVector3(0, 0, -0.04)
        wallFrameGroup.addChildNode(frameMatNode)

        let printGeo = SCNPlane(width: 2.50, height: 2.30)
        framePrintMaterial = SCNMaterial()
        framePrintMaterial.lightingModel = .physicallyBased
        framePrintMaterial.diffuse.contents = ProceduralArtwork.botanicalPrintImage()
        framePrintMaterial.roughness.contents = NSNumber(value: 0.78)
        printGeo.materials = [framePrintMaterial]
        framePrintNode.geometry = printGeo
        framePrintNode.position = SCNVector3(0, 0, -0.022)
        wallFrameGroup.addChildNode(framePrintNode)

        // 3 stacked animated lyric planes inside the frame opening
        let planeW: CGFloat = 2.36
        let planeH: CGFloat = 0.70

        func configureLyricNode(_ node: SCNNode, mat: inout SCNMaterial, y: CGFloat, z: CGFloat) {
            mat = SCNMaterial()
            mat.lightingModel = .constant
            mat.diffuse.contents = NSColor.clear
            mat.writesToDepthBuffer = false
            mat.readsFromDepthBuffer = true
            let geo = SCNPlane(width: planeW, height: planeH)
            geo.materials = [mat]
            node.geometry = geo
            node.castsShadow = false
            node.position = SCNVector3(0, y, z)
            node.opacity = 0.0
            wallFrameGroup.addChildNode(node)
        }

        configureLyricNode(prevLyricNode, mat: &prevLyricMaterial, y: 0.64, z: -0.010)
        configureLyricNode(activeLyricNode, mat: &activeLyricMaterial, y: 0.0, z: -0.008)
        configureLyricNode(nextLyricNode, mat: &nextLyricMaterial, y: -0.64, z: -0.010)

        scene.rootNode.addChildNode(wallFrameGroup)
    }

    private func setupTableLamp() {
        // Positioned cleanly behind/right of turntable, strictly inside safe margin
        tableLampGroup.position = SCNVector3(3.42, 0.0, -1.60)

        let brassMat = SCNMaterial()
        brassMat.lightingModel = .physicallyBased
        brassMat.diffuse.contents = NSColor(calibratedRed: 0.18, green: 0.14, blue: 0.10, alpha: 1.0)
        brassMat.metalness.contents = NSNumber(value: 0.85)
        brassMat.roughness.contents = NSNumber(value: 0.32)

        let baseGeo = SCNCylinder(radius: 0.34, height: 0.10)
        baseGeo.radialSegmentCount = 36
        baseGeo.materials = [brassMat]
        let baseNode = SCNNode(geometry: baseGeo)
        baseNode.position = SCNVector3(0, 0.05, 0)
        tableLampGroup.addChildNode(baseNode)

        let stemGeo = SCNCylinder(radius: 0.085, height: 0.65)
        stemGeo.radialSegmentCount = 24
        stemGeo.materials = [brassMat]
        let stemNode = SCNNode(geometry: stemGeo)
        stemNode.position = SCNVector3(0, 0.39, 0)
        tableLampGroup.addChildNode(stemNode)

        let shadeGeo = SCNSphere(radius: 0.48)
        shadeGeo.segmentCount = 36
        let shadeMat = SCNMaterial()
        shadeMat.lightingModel = .physicallyBased
        shadeMat.diffuse.contents = NSColor(calibratedRed: 1.0, green: 0.70, blue: 0.32, alpha: 1.0)
        shadeMat.emission.contents = NSColor(calibratedRed: 1.0, green: 0.54, blue: 0.16, alpha: 1.0)
        shadeMat.emission.intensity = 1.2
        shadeMat.roughness.contents = NSNumber(value: 0.42)
        shadeGeo.materials = [shadeMat]
        lampShadeNode.geometry = shadeGeo
        lampShadeNode.scale = SCNVector3(1.0, 0.64, 1.0)
        lampShadeNode.position = SCNVector3(0, 0.80, 0)
        tableLampGroup.addChildNode(lampShadeNode)

        let lampLight = SCNLight()
        lampLight.type = .omni
        lampLight.color = NSColor(calibratedRed: 1.0, green: 0.48, blue: 0.15, alpha: 1.0)
        lampLight.intensity = 165
        lampLight.attenuationStartDistance = 0.25
        lampLight.attenuationEndDistance = 7.0
        lampLight.attenuationFalloffExponent = 2.0
        lampLight.castsShadow = false
        lampBulbLightNode.light = lampLight
        lampBulbLightNode.position = SCNVector3(0, 0.70, 0.20)
        tableLampGroup.addChildNode(lampBulbLightNode)

        tableLampGroup.isHidden = true
        scene.rootNode.addChildNode(tableLampGroup)
    }

    private func setupMidnightTokyoDecor() {
        // Acoustic wooden wall slats + subtle cyan/magenta Tokyo jazz-bar neon lights
        let slatMat = SCNMaterial()
        slatMat.lightingModel = .physicallyBased
        slatMat.diffuse.contents = ProceduralArtwork.walnutPlinthDiffuse()
        slatMat.roughness.contents = NSNumber(value: 0.62)

        let slatGeo = SCNBox(width: 0.16, height: 11.0, length: 0.12, chamferRadius: 0.015)
        slatGeo.materials = [slatMat]
        for i in -18...18 {
            let slat = SCNNode(geometry: slatGeo)
            slat.position = SCNVector3(CGFloat(i) * 0.36, 4.8, -3.40)
            tokyoDecorGroup.addChildNode(slat)
        }

        // Sleek vertical cyan neon tube bar on left wall
        let cyanTubeGeo = SCNCylinder(radius: 0.038, height: 3.8)
        let cyanMat = SCNMaterial()
        cyanMat.lightingModel = .constant
        cyanMat.diffuse.contents = NSColor(calibratedRed: 0.35, green: 0.96, blue: 1.0, alpha: 1.0)
        cyanTubeGeo.materials = [cyanMat]
        let cyanTube = SCNNode(geometry: cyanTubeGeo)
        cyanTube.position = SCNVector3(-3.35, 2.70, -3.22)
        tokyoDecorGroup.addChildNode(cyanTube)

        // Sleek vertical magenta neon tube bar on right wall flanking the frame
        let magTubeGeo = SCNCylinder(radius: 0.034, height: 3.8)
        let magMat = SCNMaterial()
        magMat.lightingModel = .constant
        magMat.diffuse.contents = NSColor(calibratedRed: 1.0, green: 0.34, blue: 0.58, alpha: 1.0)
        magTubeGeo.materials = [magMat]
        let magTube = SCNNode(geometry: magTubeGeo)
        magTube.position = SCNVector3(3.45, 2.70, -3.22)
        tokyoDecorGroup.addChildNode(magTube)

        let cyanLight = SCNLight()
        cyanLight.type = .omni
        cyanLight.color = NSColor(calibratedRed: 0.15, green: 0.85, blue: 0.98, alpha: 1.0)
        cyanLight.intensity = 210
        cyanLight.attenuationStartDistance = 0.5
        cyanLight.attenuationEndDistance = 9.5
        tokyoNeonLightLeftNode.light = cyanLight
        tokyoNeonLightLeftNode.position = SCNVector3(-3.2, 2.8, -2.0)
        tokyoDecorGroup.addChildNode(tokyoNeonLightLeftNode)

        let magLight = SCNLight()
        magLight.type = .omni
        magLight.color = NSColor(calibratedRed: 1.0, green: 0.28, blue: 0.55, alpha: 1.0)
        magLight.intensity = 175
        magLight.attenuationStartDistance = 0.5
        magLight.attenuationEndDistance = 9.0
        tokyoNeonLightRightNode.light = magLight
        tokyoNeonLightRightNode.position = SCNVector3(2.8, 3.3, -1.6)
        tokyoDecorGroup.addChildNode(tokyoNeonLightRightNode)

        tokyoDecorGroup.isHidden = true
        scene.rootNode.addChildNode(tokyoDecorGroup)
    }

    private func setupBotanicalLoftPlant() {
        // Sculpted terracotta ceramic planter + layered tropical botanical leaves
        botanicalPlantGroup.position = SCNVector3(3.38, 0.0, -1.75)

        let terraMat = SCNMaterial()
        terraMat.lightingModel = .physicallyBased
        terraMat.diffuse.contents = NSColor(calibratedRed: 0.68, green: 0.34, blue: 0.22, alpha: 1.0)
        terraMat.roughness.contents = NSNumber(value: 0.72)

        let potBody = SCNCone(topRadius: 0.44, bottomRadius: 0.30, height: 0.68)
        potBody.radialSegmentCount = 32
        potBody.materials = [terraMat]
        let potNode = SCNNode(geometry: potBody)
        potNode.position = SCNVector3(0, 0.34, 0)
        botanicalPlantGroup.addChildNode(potNode)

        let potRim = SCNTorus(ringRadius: 0.43, pipeRadius: 0.045)
        potRim.ringSegmentCount = 32
        potRim.materials = [terraMat]
        let rimNode = SCNNode(geometry: potRim)
        rimNode.position = SCNVector3(0, 0.67, 0)
        botanicalPlantGroup.addChildNode(rimNode)

        let soilGeo = SCNCylinder(radius: 0.40, height: 0.04)
        let soilMat = SCNMaterial()
        soilMat.lightingModel = .physicallyBased
        soilMat.diffuse.contents = NSColor(calibratedRed: 0.14, green: 0.10, blue: 0.07, alpha: 1.0)
        soilMat.roughness.contents = NSNumber(value: 0.95)
        soilGeo.materials = [soilMat]
        let soilNode = SCNNode(geometry: soilGeo)
        soilNode.position = SCNVector3(0, 0.62, 0)
        botanicalPlantGroup.addChildNode(soilNode)

        let leafColors: [NSColor] = [
            NSColor(calibratedRed: 0.18, green: 0.38, blue: 0.20, alpha: 1.0),
            NSColor(calibratedRed: 0.24, green: 0.46, blue: 0.24, alpha: 1.0),
            NSColor(calibratedRed: 0.14, green: 0.32, blue: 0.17, alpha: 1.0)
        ]

        let leafConfigs: [(Double, Double, Double, Double)] = [
            // (yaw, pitch, stemHeight, leafScale)
            (0.2, 0.55, 0.85, 1.0),
            (1.3, 0.62, 1.05, 1.15),
            (2.4, 0.48, 0.78, 0.95),
            (3.6, 0.68, 1.18, 1.2),
            (4.7, 0.52, 0.90, 1.0),
            (5.5, 0.42, 0.70, 0.85),
            (0.8, 0.30, 1.25, 1.1)
        ]
        for (idx, (yaw, pitch, stemH, sc)) in leafConfigs.enumerated() {
            let branch = SCNNode()
            branch.position = SCNVector3(0, 0.62, 0)
            branch.eulerAngles = SCNVector3(pitch, yaw, 0)

            let stemMat = SCNMaterial()
            stemMat.lightingModel = .physicallyBased
            stemMat.diffuse.contents = leafColors[idx % leafColors.count]
            stemMat.roughness.contents = NSNumber(value: 0.45)

            let stemGeo = SCNCylinder(radius: 0.018, height: stemH)
            stemGeo.materials = [stemMat]
            let stemNode = SCNNode(geometry: stemGeo)
            stemNode.position = SCNVector3(0, stemH / 2.0, 0)
            branch.addChildNode(stemNode)

            let leafGeo = SCNSphere(radius: 0.22 * sc)
            leafGeo.segmentCount = 20
            leafGeo.materials = [stemMat]
            let leafNode = SCNNode(geometry: leafGeo)
            leafNode.scale = SCNVector3(0.85, 0.06, 1.45)
            leafNode.position = SCNVector3(0, stemH, 0.16 * sc)
            leafNode.eulerAngles = SCNVector3(0.35, 0, 0)
            branch.addChildNode(leafNode)

            botanicalPlantGroup.addChildNode(branch)
        }

        botanicalPlantGroup.isHidden = true
        scene.rootNode.addChildNode(botanicalPlantGroup)
    }

    private func setupBauhausDecor() {
        // Gallery brushed chrome & frosted glass sculptural lamp
        bauhausDecorGroup.position = SCNVector3(3.48, 0.0, -1.55)

        let chromeMat = SCNMaterial()
        chromeMat.lightingModel = .physicallyBased
        chromeMat.diffuse.contents = NSColor(calibratedWhite: 0.90, alpha: 1.0)
        chromeMat.metalness.contents = NSNumber(value: 0.96)
        chromeMat.roughness.contents = NSNumber(value: 0.10)

        let base = SCNCylinder(radius: 0.34, height: 0.08)
        base.radialSegmentCount = 36
        base.materials = [chromeMat]
        let baseN = SCNNode(geometry: base)
        baseN.position = SCNVector3(0, 0.04, 0)
        bauhausDecorGroup.addChildNode(baseN)

        let stem = SCNCylinder(radius: 0.042, height: 0.85)
        stem.materials = [chromeMat]
        let stemN = SCNNode(geometry: stem)
        stemN.position = SCNVector3(0, 0.45, 0)
        bauhausDecorGroup.addChildNode(stemN)

        let globeMat = SCNMaterial()
        globeMat.lightingModel = .physicallyBased
        globeMat.diffuse.contents = NSColor(calibratedRed: 0.97, green: 0.95, blue: 0.90, alpha: 1.0)
        globeMat.emission.contents = NSColor(calibratedRed: 1.0, green: 0.96, blue: 0.86, alpha: 1.0)
        globeMat.emission.intensity = 0.55
        globeMat.roughness.contents = NSNumber(value: 0.42)
        let globe = SCNSphere(radius: 0.32)
        globe.segmentCount = 32
        globe.materials = [globeMat]
        let globeN = SCNNode(geometry: globe)
        globeN.position = SCNVector3(0, 0.96, 0)
        bauhausDecorGroup.addChildNode(globeN)

        // Subtle Cobalt gallery accent totem near left wall
        let cobaltMat = SCNMaterial()
        cobaltMat.lightingModel = .physicallyBased
        cobaltMat.diffuse.contents = NSColor(calibratedRed: 0.11, green: 0.30, blue: 0.56, alpha: 1.0)
        cobaltMat.roughness.contents = NSNumber(value: 0.28)
        let cube = SCNBox(width: 0.28, height: 0.28, length: 0.28, chamferRadius: 0.02)
        cube.materials = [cobaltMat]
        let cubeN = SCNNode(geometry: cube)
        cubeN.position = SCNVector3(-7.75, 0.14, 0.95)
        cubeN.eulerAngles = SCNVector3(0, 0.42, 0)
        bauhausDecorGroup.addChildNode(cubeN)

        bauhausDecorGroup.isHidden = true
        scene.rootNode.addChildNode(bauhausDecorGroup)
    }

    private func setupKyotoDecor() {
        // Right side: Traditional Akari Washi Paper Rice-Paper Lantern
        let lanternGroup = SCNNode()
        lanternGroup.position = SCNVector3(3.46, 0.0, -1.52)

        let woodMat = SCNMaterial()
        woodMat.lightingModel = .physicallyBased
        woodMat.diffuse.contents = NSColor(calibratedRed: 0.18, green: 0.12, blue: 0.08, alpha: 1.0)
        woodMat.roughness.contents = NSNumber(value: 0.55)

        let lanternLegs = [(-0.22, -0.22), (0.22, -0.22), (-0.22, 0.22), (0.22, 0.22)]
        let legGeo = SCNCylinder(radius: 0.018, height: 0.32)
        legGeo.materials = [woodMat]
        for (lx, lz) in lanternLegs {
            let l = SCNNode(geometry: legGeo)
            l.position = SCNVector3(lx, 0.16, lz)
            lanternGroup.addChildNode(l)
        }

        let washiMat = SCNMaterial()
        washiMat.lightingModel = .physicallyBased
        washiMat.diffuse.contents = NSColor(calibratedRed: 0.98, green: 0.92, blue: 0.78, alpha: 1.0)
        washiMat.emission.contents = NSColor(calibratedRed: 1.0, green: 0.72, blue: 0.34, alpha: 1.0)
        washiMat.emission.intensity = 0.85
        washiMat.roughness.contents = NSNumber(value: 0.90)

        let shade = SCNCylinder(radius: 0.29, height: 0.82)
        shade.radialSegmentCount = 28
        shade.materials = [washiMat]
        let shadeN = SCNNode(geometry: shade)
        shadeN.position = SCNVector3(0, 0.64, 0)
        lanternGroup.addChildNode(shadeN)

        let ribMat = SCNMaterial()
        ribMat.diffuse.contents = NSColor(calibratedRed: 0.32, green: 0.24, blue: 0.16, alpha: 1.0)
        let ribGeo = SCNTorus(ringRadius: 0.295, pipeRadius: 0.008)
        ribGeo.materials = [ribMat]
        for ry in [0.34, 0.52, 0.70, 0.88] as [CGFloat] {
            let rNode = SCNNode(geometry: ribGeo)
            rNode.position = SCNVector3(0, ry, 0)
            lanternGroup.addChildNode(rNode)
        }

        let lanternLight = SCNLight()
        lanternLight.type = .omni
        lanternLight.color = NSColor(calibratedRed: 1.0, green: 0.66, blue: 0.28, alpha: 1.0)
        lanternLight.intensity = 140
        lanternLight.attenuationStartDistance = 0.3
        lanternLight.attenuationEndDistance = 8.0
        lanternLight.castsShadow = false
        kyotoLanternLightNode.light = lanternLight
        kyotoLanternLightNode.position = SCNVector3(0, 0.64, 0.22)
        lanternGroup.addChildNode(kyotoLanternLightNode)
        kyotoDecorGroup.addChildNode(lanternGroup)

        // Left accent: Ceramic Matcha Tea Cup on Hinoki coaster
        let cupGroup = SCNNode()
        cupGroup.position = SCNVector3(-4.22, 0.0, 0.54)
        let coasterMat = SCNMaterial()
        coasterMat.lightingModel = .physicallyBased
        coasterMat.diffuse.contents = ProceduralArtwork.hinokiWoodDiffuse()
        coasterMat.roughness.contents = NSNumber(value: 0.5)
        let coaster = SCNBox(width: 0.42, height: 0.03, length: 0.42, chamferRadius: 0.01)
        coaster.materials = [coasterMat]
        let coasterN = SCNNode(geometry: coaster)
        coasterN.position = SCNVector3(0, 0.015, 0)
        cupGroup.addChildNode(coasterN)

        let ceramicMat = SCNMaterial()
        ceramicMat.lightingModel = .physicallyBased
        ceramicMat.diffuse.contents = NSColor(calibratedRed: 0.14, green: 0.15, blue: 0.14, alpha: 1.0)
        ceramicMat.roughness.contents = NSNumber(value: 0.62)
        let cup = SCNCylinder(radius: 0.13, height: 0.22)
        cup.radialSegmentCount = 24
        cup.materials = [ceramicMat]
        let cupN = SCNNode(geometry: cup)
        cupN.position = SCNVector3(0, 0.13, 0)
        cupGroup.addChildNode(cupN)

        let teaMat = SCNMaterial()
        teaMat.diffuse.contents = NSColor(calibratedRed: 0.28, green: 0.48, blue: 0.22, alpha: 1.0)
        let tea = SCNCylinder(radius: 0.115, height: 0.01)
        tea.materials = [teaMat]
        let teaN = SCNNode(geometry: tea)
        teaN.position = SCNVector3(0, 0.236, 0)
        cupGroup.addChildNode(teaN)

        kyotoDecorGroup.addChildNode(cupGroup)
        kyotoDecorGroup.isHidden = true
        scene.rootNode.addChildNode(kyotoDecorGroup)
    }

    private func setupSpaceAgeDecor() {
        // Right side: 1970s Panthella Chrome & Tangerine Mushroom Dome Lamp
        let lampGroup = SCNNode()
        lampGroup.position = SCNVector3(3.45, 0.0, -1.52)

        let chromeMat = SCNMaterial()
        chromeMat.lightingModel = .physicallyBased
        chromeMat.diffuse.contents = NSColor(calibratedWhite: 0.92, alpha: 1.0)
        chromeMat.metalness.contents = NSNumber(value: 0.95)
        chromeMat.roughness.contents = NSNumber(value: 0.08)

        let trumpet = SCNCone(topRadius: 0.06, bottomRadius: 0.28, height: 0.56)
        trumpet.radialSegmentCount = 32
        trumpet.materials = [chromeMat]
        let trumpetN = SCNNode(geometry: trumpet)
        trumpetN.position = SCNVector3(0, 0.28, 0)
        lampGroup.addChildNode(trumpetN)

        let domeMat = SCNMaterial()
        domeMat.lightingModel = .physicallyBased
        domeMat.diffuse.contents = NSColor(calibratedRed: 0.94, green: 0.36, blue: 0.14, alpha: 1.0)
        domeMat.emission.contents = NSColor(calibratedRed: 0.98, green: 0.48, blue: 0.18, alpha: 1.0)
        domeMat.emission.intensity = 0.65
        domeMat.roughness.contents = NSNumber(value: 0.18)
        domeMat.clearCoat.contents = NSNumber(value: 0.85)

        let dome = SCNSphere(radius: 0.44)
        dome.segmentCount = 36
        dome.materials = [domeMat]
        let domeN = SCNNode(geometry: dome)
        domeN.scale = SCNVector3(1.0, 0.58, 1.0)
        domeN.position = SCNVector3(0, 0.62, 0)
        lampGroup.addChildNode(domeN)

        let spaceLight = SCNLight()
        spaceLight.type = .omni
        spaceLight.color = NSColor(calibratedRed: 1.0, green: 0.55, blue: 0.22, alpha: 1.0)
        spaceLight.intensity = 155
        spaceLight.attenuationStartDistance = 0.3
        spaceLight.attenuationEndDistance = 8.0
        spaceLight.castsShadow = false
        spaceAgeLampLightNode.light = spaceLight
        spaceAgeLampLightNode.position = SCNVector3(0, 0.54, 0.20)
        lampGroup.addChildNode(spaceAgeLampLightNode)
        spaceAgeDecorGroup.addChildNode(lampGroup)

        // Retro walnut wall arch ribs behind the frame
        let ribMat = SCNMaterial()
        ribMat.lightingModel = .physicallyBased
        ribMat.diffuse.contents = ProceduralArtwork.walnutPlinthDiffuse()
        ribMat.roughness.contents = NSNumber(value: 0.48)
        let ribGeo = SCNBox(width: 0.18, height: 10.5, length: 0.10, chamferRadius: 0.02)
        ribGeo.materials = [ribMat]
        for i in -16...16 {
            let rib = SCNNode(geometry: ribGeo)
            rib.position = SCNVector3(CGFloat(i) * 0.44, 4.6, -3.44)
            spaceAgeDecorGroup.addChildNode(rib)
        }

        spaceAgeDecorGroup.isHidden = true
        scene.rootNode.addChildNode(spaceAgeDecorGroup)
    }

    private func setupAlbumStand() {
        albumStandGroup.position = SCNVector3(-2.35, 0.0, 0.28)
        albumStandGroup.eulerAngles = SCNVector3(0, 0.14, 0)

        standMaterial = SCNMaterial()
        standMaterial.lightingModel = .physicallyBased
        standMaterial.diffuse.contents = ProceduralArtwork.walnutPlinthDiffuse()
        standMaterial.normal.contents = ProceduralArtwork.oakWoodNormal()
        standMaterial.normal.intensity = 0.20
        standMaterial.roughness.contents = NSNumber(value: 0.44)

        let standBase = SCNBox(width: 3.06, height: 0.22, length: 0.72, chamferRadius: 0.03)
        standBase.materials = [standMaterial]
        let standBaseNode = SCNNode(geometry: standBase)
        standBaseNode.position = SCNVector3(0, 0.11, 0)
        woodenStandNode.addChildNode(standBaseNode)

        let frontRail = SCNBox(width: 3.06, height: 0.10, length: 0.14, chamferRadius: 0.02)
        frontRail.materials = [standMaterial]
        let frontRailNode = SCNNode(geometry: frontRail)
        frontRailNode.position = SCNVector3(0, 0.23, 0.22)
        woodenStandNode.addChildNode(frontRailNode)

        let backRail = SCNBox(width: 3.06, height: 0.14, length: 0.16, chamferRadius: 0.02)
        backRail.materials = [standMaterial]
        let backRailNode = SCNNode(geometry: backRail)
        backRailNode.position = SCNVector3(0, 0.24, -0.14)
        woodenStandNode.addChildNode(backRailNode)

        albumStandGroup.addChildNode(woodenStandNode)

        let jacketGeo = SCNBox(width: 2.96, height: 2.96, length: 0.055, chamferRadius: 0.01)

        albumFrontMaterial = SCNMaterial()
        albumFrontMaterial.lightingModel = .physicallyBased
        albumFrontMaterial.diffuse.contents = ProceduralArtwork.idleCoverImage()
        albumFrontMaterial.diffuse.mipFilter = .linear
        albumFrontMaterial.diffuse.minificationFilter = .linear
        albumFrontMaterial.diffuse.magnificationFilter = .linear
        albumFrontMaterial.diffuse.maxAnisotropy = 16
        albumFrontMaterial.diffuse.wrapS = .clamp
        albumFrontMaterial.diffuse.wrapT = .clamp
        albumFrontMaterial.roughness.contents = NSNumber(value: 0.72)
        albumFrontMaterial.metalness.contents = NSNumber(value: 0.0)

        let cardboardEdgeMat = SCNMaterial()
        cardboardEdgeMat.lightingModel = .physicallyBased
        cardboardEdgeMat.diffuse.contents = NSColor(calibratedRed: 0.85, green: 0.82, blue: 0.76, alpha: 1.0)
        cardboardEdgeMat.roughness.contents = NSNumber(value: 0.78)

        let backMat = SCNMaterial()
        backMat.lightingModel = .physicallyBased
        backMat.diffuse.contents = NSColor(calibratedRed: 0.14, green: 0.13, blue: 0.12, alpha: 1.0)
        backMat.roughness.contents = NSNumber(value: 0.65)

        jacketGeo.materials = [
            albumFrontMaterial,
            cardboardEdgeMat,
            backMat,
            cardboardEdgeMat,
            cardboardEdgeMat,
            cardboardEdgeMat
        ]

        albumJacketNode.name = "album_poster"
        albumJacketNode.geometry = jacketGeo
        albumJacketNode.position = SCNVector3(0, 1.62, 0.02)
        albumJacketNode.eulerAngles = SCNVector3(-0.14, 0, 0)

        let overlayGeo = SCNPlane(width: 2.96, height: 2.96)
        overlayGeo.cornerRadius = 0.01
        posterOverlayMaterial = SCNMaterial()
        posterOverlayMaterial.lightingModel = .constant
        posterOverlayMaterial.diffuse.contents = NSColor.clear
        posterOverlayMaterial.blendMode = .alpha
        posterOverlayMaterial.writesToDepthBuffer = false
        posterOverlayMaterial.readsFromDepthBuffer = true
        overlayGeo.materials = [posterOverlayMaterial]

        albumPosterOverlayNode.name = "album_poster_overlay"
        albumPosterOverlayNode.geometry = overlayGeo
        albumPosterOverlayNode.position = SCNVector3(0, 0, 0.029)
        albumPosterOverlayNode.renderingOrder = 10
        albumPosterOverlayNode.opacity = 0.0
        albumJacketNode.addChildNode(albumPosterOverlayNode)

        albumStandGroup.addChildNode(albumJacketNode)

        scene.rootNode.addChildNode(albumStandGroup)
    }

    private func setupTurntable() {
        turntableGroup.position = SCNVector3(1.55, 0.0, 0.34)
        turntableGroup.eulerAngles = SCNVector3(0, -0.05, 0)

        let plinthW: CGFloat = 4.30
        let plinthD: CGFloat = 3.50
        let plinthH: CGFloat = 0.54
        let plinthY: CGFloat = 0.10 + plinthH / 2.0

        let footMat = SCNMaterial()
        footMat.lightingModel = .physicallyBased
        footMat.diffuse.contents = NSColor(calibratedRed: 0.16, green: 0.15, blue: 0.15, alpha: 1.0)
        footMat.metalness.contents = NSNumber(value: 0.55)
        footMat.roughness.contents = NSNumber(value: 0.40)

        let footGeo = SCNCylinder(radius: 0.22, height: 0.12)
        footGeo.radialSegmentCount = 24
        footGeo.materials = [footMat]
        let footOffsets: [(CGFloat, CGFloat)] = [
            (-plinthW / 2 + 0.38, -plinthD / 2 + 0.36),
            ( plinthW / 2 - 0.38, -plinthD / 2 + 0.36),
            (-plinthW / 2 + 0.38,  plinthD / 2 - 0.36),
            ( plinthW / 2 - 0.38,  plinthD / 2 - 0.36)
        ]
        for (fx, fz) in footOffsets {
            let footNode = SCNNode(geometry: footGeo)
            footNode.position = SCNVector3(fx, 0.06, fz)
            turntableGroup.addChildNode(footNode)
        }

        let plinthGeo = SCNBox(width: plinthW, height: plinthH, length: plinthD, chamferRadius: 0.045)
        plinthMaterial = SCNMaterial()
        plinthMaterial.lightingModel = .physicallyBased
        plinthMaterial.diffuse.contents = ProceduralArtwork.walnutPlinthDiffuse()
        plinthMaterial.normal.contents = ProceduralArtwork.oakWoodNormal()
        plinthMaterial.normal.intensity = 0.22
        plinthMaterial.roughness.contents = NSNumber(value: 0.42)
        plinthMaterial.metalness.contents = NSNumber(value: 0.02)
        plinthGeo.materials = [plinthMaterial]

        plinthNode.geometry = plinthGeo
        plinthNode.position = SCNVector3(0, plinthY, 0)
        turntableGroup.addChildNode(plinthNode)

        let plaqueGeo = SCNBox(width: 0.66, height: 0.10, length: 0.02, chamferRadius: 0.004)
        let brushedMat = SCNMaterial()
        brushedMat.lightingModel = .physicallyBased
        brushedMat.diffuse.contents = NSColor(calibratedRed: 0.78, green: 0.76, blue: 0.72, alpha: 1.0)
        brushedMat.normal.contents = ProceduralArtwork.brushedMetalNormal()
        brushedMat.normal.intensity = 0.16
        brushedMat.metalness.contents = NSNumber(value: 0.88)
        brushedMat.roughness.contents = NSNumber(value: 0.26)
        plaqueGeo.materials = [brushedMat]
        plaqueNode.geometry = plaqueGeo
        plaqueNode.position = SCNVector3(-plinthW / 2 + 0.68, plinthY - 0.02, plinthD / 2 + 0.005)
        turntableGroup.addChildNode(plaqueNode)

        let topY = 0.10 + plinthH

        // Bauhaus Deck Accents: exposed belt-drive chrome pulley + cobalt toggle + vermilion pitch cap
        let cobaltAccent = SCNMaterial()
        cobaltAccent.lightingModel = .physicallyBased
        cobaltAccent.diffuse.contents = NSColor(calibratedRed: 0.11, green: 0.30, blue: 0.56, alpha: 1.0)
        cobaltAccent.roughness.contents = NSNumber(value: 0.25)
        let redAccent = SCNMaterial()
        redAccent.lightingModel = .physicallyBased
        redAccent.diffuse.contents = NSColor(calibratedRed: 0.85, green: 0.27, blue: 0.17, alpha: 1.0)
        redAccent.roughness.contents = NSNumber(value: 0.26)
        let pulleyMat = SCNMaterial()
        pulleyMat.lightingModel = .physicallyBased
        pulleyMat.diffuse.contents = NSColor(calibratedWhite: 0.90, alpha: 1.0)
        pulleyMat.metalness.contents = NSNumber(value: 0.96)
        pulleyMat.roughness.contents = NSNumber(value: 0.10)

        let motorPod = SCNCylinder(radius: 0.22, height: 0.14)
        motorPod.materials = [pulleyMat]
        let motorPodN = SCNNode(geometry: motorPod)
        motorPodN.position = SCNVector3(-1.76, topY + 0.08, -1.24)
        bauhausDeckAccents.addChildNode(motorPodN)

        let motorCap = SCNCylinder(radius: 0.10, height: 0.06)
        motorCap.materials = [cobaltAccent]
        let motorCapN = SCNNode(geometry: motorCap)
        motorCapN.position = SCNVector3(-1.76, topY + 0.18, -1.24)
        bauhausDeckAccents.addChildNode(motorCapN)

        let dialCap = SCNCylinder(radius: 0.165, height: 0.03)
        dialCap.materials = [redAccent]
        let dialCapN = SCNNode(geometry: dialCap)
        dialCapN.position = SCNVector3(1.50, topY + 0.155, 1.12)
        bauhausDeckAccents.addChildNode(dialCapN)

        bauhausDeckAccents.isHidden = true
        turntableGroup.addChildNode(bauhausDeckAccents)

        // Kyoto Deck Accents: brushed warm brass circular platter apron + brass strip trim
        let brassTrimMat = SCNMaterial()
        brassTrimMat.lightingModel = .physicallyBased
        brassTrimMat.diffuse.contents = NSColor(calibratedRed: 0.80, green: 0.64, blue: 0.34, alpha: 1.0)
        brassTrimMat.metalness.contents = NSNumber(value: 0.88)
        brassTrimMat.roughness.contents = NSNumber(value: 0.24)
        let platterCollar = SCNTorus(ringRadius: 1.54, pipeRadius: 0.025)
        platterCollar.ringSegmentCount = 64
        platterCollar.materials = [brassTrimMat]
        let collarN = SCNNode(geometry: platterCollar)
        collarN.position = SCNVector3(-0.34, topY + 0.045, 0.02)
        kyotoDeckAccents.addChildNode(collarN)

        let frontStrip = SCNBox(width: plinthW - 0.10, height: 0.035, length: 0.03, chamferRadius: 0.006)
        frontStrip.materials = [brassTrimMat]
        let frontStripN = SCNNode(geometry: frontStrip)
        frontStripN.position = SCNVector3(0, topY - 0.02, plinthD / 2 + 0.004)
        kyotoDeckAccents.addChildNode(frontStripN)

        kyotoDeckAccents.isHidden = true
        turntableGroup.addChildNode(kyotoDeckAccents)

        // Space Age Deck Group: rounded pill-shaped 1970s Signal-Tangerine & Cream Pod Chassis
        let pillOuterPath = NSBezierPath(
            roundedRect: NSRect(x: -(plinthW + 0.14) / 2, y: -(plinthD + 0.14) / 2, width: plinthW + 0.14, height: plinthD + 0.14),
            xRadius: 1.10,
            yRadius: 1.10
        )
        let pillShape = SCNShape(path: pillOuterPath, extrusionDepth: plinthH)
        pillShape.chamferRadius = 0.08
        let tangerineMat = SCNMaterial()
        tangerineMat.lightingModel = .physicallyBased
        tangerineMat.diffuse.contents = NSColor(calibratedRed: 0.91, green: 0.36, blue: 0.15, alpha: 1.0)
        tangerineMat.roughness.contents = NSNumber(value: 0.16)
        tangerineMat.clearCoat.contents = NSNumber(value: 0.92)
        tangerineMat.clearCoatRoughness.contents = NSNumber(value: 0.08)
        pillShape.materials = [tangerineMat]
        let pillPodN = SCNNode(geometry: pillShape)
        pillPodN.eulerAngles = SCNVector3(-Double.pi / 2.0, 0, 0)
        pillPodN.position = SCNVector3(0, plinthY, 0)
        spaceAgeDeckGroup.addChildNode(pillPodN)

        let pillInnerPath = NSBezierPath(
            roundedRect: NSRect(x: -(plinthW - 0.36) / 2, y: -(plinthD - 0.36) / 2, width: plinthW - 0.36, height: plinthD - 0.36),
            xRadius: 0.88,
            yRadius: 0.88
        )
        let innerShape = SCNShape(path: pillInnerPath, extrusionDepth: 0.06)
        innerShape.chamferRadius = 0.02
        let ivoryPodMat = SCNMaterial()
        ivoryPodMat.lightingModel = .physicallyBased
        ivoryPodMat.diffuse.contents = NSColor(calibratedRed: 0.96, green: 0.94, blue: 0.89, alpha: 1.0)
        ivoryPodMat.roughness.contents = NSNumber(value: 0.24)
        innerShape.materials = [ivoryPodMat]
        let innerDeckN = SCNNode(geometry: innerShape)
        innerDeckN.eulerAngles = SCNVector3(-Double.pi / 2.0, 0, 0)
        innerDeckN.position = SCNVector3(0, topY + 0.015, 0)
        spaceAgeDeckGroup.addChildNode(innerDeckN)

        spaceAgeDeckGroup.isHidden = true
        turntableGroup.addChildNode(spaceAgeDeckGroup)
        let deckGeo = SCNBox(width: plinthW - 0.28, height: 0.05, length: plinthD - 0.28, chamferRadius: 0.02)
        deckMaterial = SCNMaterial()
        deckMaterial.lightingModel = .physicallyBased
        deckMaterial.diffuse.contents = NSColor(calibratedRed: 0.92, green: 0.89, blue: 0.84, alpha: 1.0)
        deckMaterial.roughness.contents = NSNumber(value: 0.36)
        deckMaterial.metalness.contents = NSNumber(value: 0.04)
        deckGeo.materials = [deckMaterial]
        deckNode.geometry = deckGeo
        deckNode.position = SCNVector3(0, topY + 0.015, 0)
        turntableGroup.addChildNode(deckNode)

        let knobGeo = SCNCylinder(radius: 0.16, height: 0.12)
        knobGeo.radialSegmentCount = 32
        knobGeo.materials = [brushedMat]
        let knobNode = SCNNode(geometry: knobGeo)
        knobNode.position = SCNVector3(1.50, topY + 0.09, 1.12)
        turntableGroup.addChildNode(knobNode)

        let btnGeo = SCNCylinder(radius: 0.085, height: 0.055)
        btnGeo.radialSegmentCount = 24
        btnGeo.materials = [brushedMat]
        powerButtonNode.name = "turntable_power"
        powerButtonNode.geometry = btnGeo
        powerButtonNode.position = SCNVector3(-1.54, topY + 0.05, 1.14)
        turntableGroup.addChildNode(powerButtonNode)

        let ledGeo = SCNCylinder(radius: 0.028, height: 0.02)
        ledGeo.radialSegmentCount = 16
        statusLEDMaterial.lightingModel = .physicallyBased
        statusLEDMaterial.diffuse.contents = NSColor(calibratedRed: 0.35, green: 0.22, blue: 0.12, alpha: 1.0)
        statusLEDMaterial.emission.contents = NSColor(calibratedRed: 1.0, green: 0.62, blue: 0.22, alpha: 1.0)
        statusLEDMaterial.emission.intensity = 0.0
        ledGeo.materials = [statusLEDMaterial]
        let ledNode = SCNNode(geometry: ledGeo)
        ledNode.position = SCNVector3(-1.34, topY + 0.045, 1.14)
        turntableGroup.addChildNode(ledNode)

        platterSpinNode.position = SCNVector3(-0.34, topY + 0.04, 0.02)
        turntableGroup.addChildNode(platterSpinNode)

        let platterGeo = SCNCylinder(radius: 1.50, height: 0.14)
        platterGeo.radialSegmentCount = 96
        let platterMetal = SCNMaterial()
        platterMetal.lightingModel = .physicallyBased
        platterMetal.diffuse.contents = NSColor(calibratedRed: 0.80, green: 0.79, blue: 0.77, alpha: 1.0)
        platterMetal.normal.contents = ProceduralArtwork.brushedMetalNormal()
        platterMetal.normal.intensity = 0.14
        platterMetal.metalness.contents = NSNumber(value: 0.90)
        platterMetal.roughness.contents = NSNumber(value: 0.24)
        platterGeo.materials = [platterMetal]
        let platterNode = SCNNode(geometry: platterGeo)
        platterNode.position = SCNVector3(0, 0.07, 0)
        platterSpinNode.addChildNode(platterNode)

        let matGeo = SCNCylinder(radius: 1.44, height: 0.025)
        matGeo.radialSegmentCount = 72
        slipMatMaterial.lightingModel = .physicallyBased
        slipMatMaterial.diffuse.contents = NSColor(calibratedRed: 0.09, green: 0.09, blue: 0.10, alpha: 1.0)
        slipMatMaterial.roughness.contents = NSNumber(value: 0.92)
        matGeo.materials = [slipMatMaterial]
        let slipMatNode = SCNNode(geometry: matGeo)
        slipMatNode.position = SCNVector3(0, 0.152, 0)
        platterSpinNode.addChildNode(slipMatNode)

        let vinylGeo = SCNCylinder(radius: 1.465, height: 0.032)
        vinylGeo.radialSegmentCount = 108

        vinylTopMaterial.lightingModel = .physicallyBased
        vinylTopMaterial.diffuse.contents = NSColor(calibratedRed: 0.018, green: 0.018, blue: 0.021, alpha: 1.0)
        vinylTopMaterial.diffuse.mipFilter = .linear
        vinylTopMaterial.diffuse.minificationFilter = .linear
        vinylTopMaterial.diffuse.magnificationFilter = .linear
        vinylTopMaterial.diffuse.maxAnisotropy = 16
        vinylTopMaterial.normal.contents = ProceduralArtwork.vinylGrooveNormal()
        vinylTopMaterial.normal.intensity = 0.68
        vinylTopMaterial.roughness.contents = ProceduralArtwork.vinylGrooveRoughness()
        vinylTopMaterial.metalness.contents = NSNumber(value: 0.22)
        vinylTopMaterial.clearCoat.contents = NSNumber(value: 0.55)
        vinylTopMaterial.clearCoatRoughness.contents = NSNumber(value: 0.14)
        vinylTopMaterial.shaderModifiers = [
            .surface: """
            #pragma body
            float2 uv = _surface.roughnessTexcoord - float2(0.5);
            float r = length(uv) * 2.0;
            if (r > 0.34 && r < 0.985) {
                float angle = atan2(uv.y, uv.x);
                float bowtie = pow(abs(cos(angle - 0.58)), 6.0);
                float secondary = pow(abs(cos(angle + 0.95)), 8.0) * 0.40;
                float sheen = clamp(bowtie + secondary, 0.0, 1.0);
                _surface.roughness = clamp(_surface.roughness - sheen * 0.09, 0.035, 0.42);
                _surface.emission = float4(float3(0.065, 0.062, 0.058) * sheen, 1.0);
            }
            """
        ]

        vinylEdgeMaterial.lightingModel = .physicallyBased
        vinylEdgeMaterial.diffuse.contents = NSColor(calibratedRed: 0.025, green: 0.025, blue: 0.028, alpha: 1.0)
        vinylEdgeMaterial.roughness.contents = NSNumber(value: 0.18)
        vinylEdgeMaterial.metalness.contents = NSNumber(value: 0.15)
        vinylGeo.materials = [vinylEdgeMaterial, vinylTopMaterial, vinylEdgeMaterial]

        vinylDiscNode.name = "vinyl_disc"
        vinylDiscNode.geometry = vinylGeo
        vinylDiscNode.position = SCNVector3(0, 0.181, 0)
        vinylDiscNode.eulerAngles = SCNVector3(0, -Double.pi / 2.0, 0)
        platterSpinNode.addChildNode(vinylDiscNode)

        let rimGeo = SCNTorus(ringRadius: 1.458, pipeRadius: 0.015)
        rimGeo.ringSegmentCount = 96
        rimGeo.pipeSegmentCount = 12
        rimGeo.materials = [vinylEdgeMaterial]
        let rimNode = SCNNode(geometry: rimGeo)
        rimNode.position = SCNVector3(0, 0.194, 0)
        platterSpinNode.addChildNode(rimNode)

        let labelGeo = SCNCylinder(radius: 0.49, height: 0.004)
        labelGeo.radialSegmentCount = 64
        centerLabelMaterial = SCNMaterial()
        centerLabelMaterial.lightingModel = .physicallyBased
        centerLabelMaterial.diffuse.contents = ProceduralArtwork.idleCoverImage()
        centerLabelMaterial.diffuse.mipFilter = .linear
        centerLabelMaterial.diffuse.minificationFilter = .linear
        centerLabelMaterial.diffuse.magnificationFilter = .linear
        centerLabelMaterial.diffuse.maxAnisotropy = 16
        centerLabelMaterial.diffuse.wrapS = .clamp
        centerLabelMaterial.diffuse.wrapT = .clamp
        centerLabelMaterial.diffuse.contentsTransform = SCNMatrix4Translate(SCNMatrix4MakeScale(1, -1, 1), 0, 1, 0)
        centerLabelMaterial.roughness.contents = NSNumber(value: 0.68)
        centerLabelMaterial.metalness.contents = NSNumber(value: 0.0)
        labelGeo.materials = [vinylEdgeMaterial, centerLabelMaterial, vinylEdgeMaterial]
        let labelNode = SCNNode(geometry: labelGeo)
        labelNode.name = "vinyl_disc"
        labelNode.position = SCNVector3(0, 0.198, 0)
        labelNode.eulerAngles = SCNVector3(0, -Double.pi / 2.0, 0)
        platterSpinNode.addChildNode(labelNode)

        let spindleGeo = SCNCylinder(radius: 0.036, height: 0.14)
        spindleGeo.radialSegmentCount = 18
        let chromeMat = SCNMaterial()
        chromeMat.lightingModel = .physicallyBased
        chromeMat.diffuse.contents = NSColor(calibratedWhite: 0.90, alpha: 1.0)
        chromeMat.metalness.contents = NSNumber(value: 0.96)
        chromeMat.roughness.contents = NSNumber(value: 0.12)
        spindleGeo.materials = [chromeMat]
        let spindleNode = SCNNode(geometry: spindleGeo)
        spindleNode.position = SCNVector3(0, 0.24, 0)
        platterSpinNode.addChildNode(spindleNode)

        let spindleCap = SCNSphere(radius: 0.036)
        spindleCap.materials = [chromeMat]
        let spindleCapNode = SCNNode(geometry: spindleCap)
        spindleCapNode.position = SCNVector3(0, 0.31, 0)
        platterSpinNode.addChildNode(spindleCapNode)

        // Tonearm assembly
        let darkAnodized = SCNMaterial()
        darkAnodized.lightingModel = .physicallyBased
        darkAnodized.diffuse.contents = NSColor(calibratedRed: 0.14, green: 0.14, blue: 0.15, alpha: 1.0)
        darkAnodized.metalness.contents = NSNumber(value: 0.78)
        darkAnodized.roughness.contents = NSNumber(value: 0.28)

        let gimbalCenter = SCNVector3(1.44, topY + 0.04, -1.00)

        let gimbalBase = SCNCylinder(radius: 0.33, height: 0.08)
        gimbalBase.radialSegmentCount = 32
        gimbalBase.materials = [darkAnodized]
        let gimbalBaseNode = SCNNode(geometry: gimbalBase)
        gimbalBaseNode.position = SCNVector3(gimbalCenter.x, gimbalCenter.y + 0.04, gimbalCenter.z)
        turntableGroup.addChildNode(gimbalBaseNode)

        let gimbalTurret = SCNCylinder(radius: 0.175, height: 0.22)
        gimbalTurret.radialSegmentCount = 24
        gimbalTurret.materials = [brushedMat]
        let gimbalTurretNode = SCNNode(geometry: gimbalTurret)
        gimbalTurretNode.position = SCNVector3(gimbalCenter.x, gimbalCenter.y + 0.16, gimbalCenter.z)
        turntableGroup.addChildNode(gimbalTurretNode)

        let restPost = SCNCylinder(radius: 0.045, height: 0.24)
        restPost.materials = [darkAnodized]
        let restPostNode = SCNNode(geometry: restPost)
        restPostNode.position = SCNVector3(1.44, topY + 0.16, -0.25)
        turntableGroup.addChildNode(restPostNode)

        let restCradle = SCNBox(width: 0.14, height: 0.04, length: 0.09, chamferRadius: 0.01)
        restCradle.materials = [darkAnodized]
        let restCradleNode = SCNNode(geometry: restCradle)
        restCradleNode.position = SCNVector3(1.44, topY + 0.27, -0.25)
        turntableGroup.addChildNode(restCradleNode)

        tonearmPivotNode.name = "tonearm"
        tonearmPivotNode.position = SCNVector3(gimbalCenter.x, gimbalCenter.y + 0.26, gimbalCenter.z)
        turntableGroup.addChildNode(tonearmPivotNode)
        tonearmLiftNode.name = "tonearm"
        tonearmPivotNode.addChildNode(tonearmLiftNode)

        let cwGeo = SCNCylinder(radius: 0.145, height: 0.26)
        cwGeo.radialSegmentCount = 24
        cwGeo.materials = [chromeMat]
        let cwNode = SCNNode(geometry: cwGeo)
        cwNode.name = "tonearm"
        cwNode.eulerAngles = SCNVector3(Double.pi / 2.0, 0, 0)
        cwNode.position = SCNVector3(0, 0.02, -0.34)
        tonearmLiftNode.addChildNode(cwNode)

        let yokeGeo = SCNBox(width: 0.22, height: 0.18, length: 0.22, chamferRadius: 0.03)
        yokeGeo.materials = [darkAnodized]
        let yokeNode = SCNNode(geometry: yokeGeo)
        yokeNode.name = "tonearm"
        yokeNode.position = SCNVector3(0, 0.02, 0)
        tonearmLiftNode.addChildNode(yokeNode)

        let armRodBack = SCNCylinder(radius: 0.032, height: 1.80)
        armRodBack.radialSegmentCount = 16
        armRodBack.materials = [chromeMat]
        let armRodBackNode = SCNNode(geometry: armRodBack)
        armRodBackNode.name = "tonearm"
        armRodBackNode.eulerAngles = SCNVector3(Double.pi / 2.0, 0, 0)
        armRodBackNode.position = SCNVector3(0, 0.02, 0.56)
        tonearmLiftNode.addChildNode(armRodBackNode)

        let elbowSphere = SCNSphere(radius: 0.034)
        elbowSphere.materials = [chromeMat]
        elbowNode.name = "tonearm"
        elbowNode.geometry = elbowSphere
        elbowNode.position = SCNVector3(0, 0.02, 1.46)
        tonearmLiftNode.addChildNode(elbowNode)

        let frontLen: CGFloat = hypot(0.20, 0.36)
        let frontYaw: CGFloat = -atan2(0.20, 0.36)
        let armRodFront = SCNCylinder(radius: 0.029, height: frontLen)
        armRodFront.radialSegmentCount = 16
        armRodFront.materials = [chromeMat]
        let armRodFrontNode = SCNNode(geometry: armRodFront)
        armRodFrontNode.name = "tonearm"
        armRodFrontNode.eulerAngles = SCNVector3(Double.pi / 2.0, frontYaw, 0)
        armRodFrontNode.position = SCNVector3(-0.10, 0.016, 1.64)
        tonearmLiftNode.addChildNode(armRodFrontNode)

        let headshellGroup = SCNNode()
        headshellGroup.name = "tonearm"
        headshellGroup.position = SCNVector3(-0.20, 0.012, 1.82)
        headshellGroup.eulerAngles = SCNVector3(0, frontYaw, 0)

        let headshellGeo = SCNBox(width: 0.145, height: 0.044, length: 0.28, chamferRadius: 0.012)
        headshellGeo.materials = [darkAnodized]
        let headshellNode = SCNNode(geometry: headshellGeo)
        headshellNode.name = "tonearm"
        headshellNode.position = SCNVector3(0, 0, 0.08)
        headshellGroup.addChildNode(headshellNode)

        let cartGeo = SCNBox(width: 0.115, height: 0.095, length: 0.18, chamferRadius: 0.015)
        cartridgeMaterial.lightingModel = .physicallyBased
        cartridgeMaterial.diffuse.contents = NSColor(calibratedRed: 0.88, green: 0.34, blue: 0.10, alpha: 1.0)
        cartridgeMaterial.emission.contents = NSColor(calibratedRed: 1.0, green: 0.42, blue: 0.14, alpha: 1.0)
        cartridgeMaterial.emission.intensity = 0.0
        cartridgeMaterial.roughness.contents = NSNumber(value: 0.32)
        cartridgeMaterial.metalness.contents = NSNumber(value: 0.15)
        cartGeo.materials = [cartridgeMaterial]
        let cartNode = SCNNode(geometry: cartGeo)
        cartNode.name = "tonearm"
        cartNode.position = SCNVector3(0, -0.055, 0.09)
        headshellGroup.addChildNode(cartNode)

        let stylusGeo = SCNCylinder(radius: 0.008, height: 0.055)
        stylusGeo.materials = [chromeMat]
        let stylusNode = SCNNode(geometry: stylusGeo)
        stylusNode.name = "tonearm"
        stylusNode.eulerAngles = SCNVector3(-0.45, 0, 0)
        stylusNode.position = SCNVector3(0, -0.105, 0.15)
        headshellGroup.addChildNode(stylusNode)

        headshellTipNode.name = "tonearm"
        headshellTipNode.position = SCNVector3(0, -0.115, 0.16)
        headshellGroup.addChildNode(headshellTipNode)

        tonearmLiftNode.addChildNode(headshellGroup)
        scene.rootNode.addChildNode(turntableGroup)
    }

    // MARK: - Scenery & Screen-Safe Camera Configuration

    func applyConfiguration(
        preset: VinylScenePreset,
        framing: FramingMode,
        transparent: Bool,
        metrics: ViewportMetrics? = nil,
        animated: Bool
    ) {
        currentPreset = preset
        currentFraming = framing
        currentTransparent = transparent
        if let metrics {
            currentMetrics = metrics
        }

        let applyChanges = {
            self.scene.lightingEnvironment.contents = ProceduralArtwork.environmentMap(for: preset)

            let showRoomWall = !transparent && (preset != .turntable)
            let showDesk = !transparent
            let showWallFrame = showRoomWall
            let showAfterHoursLamp = !transparent && (preset == .afterHours)
            let showTokyoDecor = showRoomWall && (preset == .midnightTokyo)
            let showBotanicalPlant = showRoomWall && (preset == .botanicalLoft)
            let showBauhausDecor = showRoomWall && (preset == .bauhaus)
            let showKyotoDecor = showRoomWall && (preset == .kyotoZen)
            let showSpaceAgeDecor = showRoomWall && (preset == .spaceAge)

            self.backWallNode.isHidden = !showRoomWall
            self.wallFrameGroup.isHidden = !showWallFrame
            self.deskNode.isHidden = !showDesk
            self.shadowCatcherNode.isHidden = !transparent
            self.contactShadowGroup.isHidden = !transparent
            self.tableLampGroup.isHidden = !showAfterHoursLamp
            self.tokyoDecorGroup.isHidden = !showTokyoDecor
            self.botanicalPlantGroup.isHidden = !showBotanicalPlant
            self.bauhausDecorGroup.isHidden = !showBauhausDecor
            self.kyotoDecorGroup.isHidden = !showKyotoDecor
            self.spaceAgeDecorGroup.isHidden = !showSpaceAgeDecor

            // Swap physical deck hardware silhouettes per design preset
            let isSpaceAge = (preset == .spaceAge)
            self.plinthNode.isHidden = isSpaceAge
            self.plaqueNode.isHidden = isSpaceAge
            self.deckNode.isHidden = isSpaceAge
            self.bauhausDeckAccents.isHidden = (preset != .bauhaus)
            self.kyotoDeckAccents.isHidden = (preset != .kyotoZen)
            self.spaceAgeDeckGroup.isHidden = !isSpaceAge

            // Frame placement, wall print art & surface resets before preset customization
            self.wallFrameGroup.position = SCNVector3(
                1.10,
                3.16,
                (preset == .midnightTokyo || preset == .spaceAge) ? -3.25 : -3.40
            )
            self.frameBarMaterial.diffuse.contents = nil
            self.frameBarMaterial.diffuse.contents = ProceduralArtwork.walnutPlinthDiffuse()
            self.frameBarMaterial.metalness.contents = NSNumber(value: 0.02)
            self.frameMatMaterial.diffuse.contents = NSColor(calibratedRed: 0.94, green: 0.92, blue: 0.88, alpha: 1.0)
            self.frameMatMaterial.roughness.contents = NSNumber(value: 0.85)
            self.frameMatMaterial.emission.intensity = 0.0
            self.framePrintMaterial.diffuse.contents = nil
            self.framePrintMaterial.diffuse.contents = ProceduralArtwork.botanicalPrintImage()
            self.framePrintMaterial.multiply.contents = NSColor.white
            self.framePrintMaterial.emission.intensity = 0.0

            // Reset shared surfaces to classic wood/plaster defaults before scene customization
            self.deskMaterial.diffuse.contents = nil
            self.deskMaterial.diffuse.contents = ProceduralArtwork.oakWoodDiffuse()
            self.deskMaterial.multiply.contents = NSColor.white
            self.wallMaterial.diffuse.contents = nil
            self.wallMaterial.diffuse.contents = ProceduralArtwork.plasterWallDiffuse()
            self.wallMaterial.multiply.contents = NSColor.white
            self.plinthMaterial.diffuse.contents = nil
            self.plinthMaterial.diffuse.contents = ProceduralArtwork.walnutPlinthDiffuse()
            self.plinthMaterial.metalness.contents = NSNumber(value: 0.02)
            self.plinthMaterial.roughness.contents = NSNumber(value: 0.42)
            self.standMaterial.diffuse.contents = nil
            self.standMaterial.diffuse.contents = ProceduralArtwork.walnutPlinthDiffuse()
            self.standMaterial.metalness.contents = NSNumber(value: 0.02)
            self.deckMaterial.diffuse.contents = NSColor(calibratedRed: 0.92, green: 0.89, blue: 0.84, alpha: 1.0)

            // Default upright sleeve + turntable arrangement
            let isOverhead = (preset == .turntable)
            self.woodenStandNode.isHidden = isOverhead

            if isOverhead {
                self.albumStandGroup.position = SCNVector3(-2.28, 0.03, 0.12)
                self.albumStandGroup.eulerAngles = SCNVector3(0, -0.05, 0)
                self.albumJacketNode.position = SCNVector3(0, 0, 0)
                self.albumJacketNode.eulerAngles = SCNVector3(-Double.pi / 2.0, 0, 0)
                self.turntableGroup.position = SCNVector3(1.58, 0.0, 0.08)
                self.turntableGroup.eulerAngles = SCNVector3(0, 0.0, 0)
            } else {
                self.albumStandGroup.position = SCNVector3(-2.35, 0.0, 0.28)
                self.albumStandGroup.eulerAngles = SCNVector3(0, 0.14, 0)
                self.albumJacketNode.position = SCNVector3(0, 1.62, 0.02)
                self.albumJacketNode.eulerAngles = SCNVector3(-0.14, 0, 0)
                self.turntableGroup.position = SCNVector3(1.55, 0.0, 0.34)
                self.turntableGroup.eulerAngles = SCNVector3(0, -0.05, 0)
            }

            if let standAO = self.contactShadowGroup.childNode(withName: "standAO", recursively: false),
               let deckAO = self.contactShadowGroup.childNode(withName: "deckAO", recursively: false) {
                if isOverhead {
                    standAO.position = SCNVector3(-2.28, 0.004, 0.12)
                    standAO.scale = SCNVector3(0.95, 2.55, 1.0)
                    standAO.eulerAngles = SCNVector3(-Double.pi / 2.0, -0.05, 0)
                    deckAO.position = SCNVector3(1.58, 0.004, 0.08)
                    deckAO.eulerAngles = SCNVector3(-Double.pi / 2.0, 0, 0)
                } else {
                    standAO.position = SCNVector3(-2.35, 0.008, 0.30)
                    standAO.scale = SCNVector3(1.0, 1.0, 1.0)
                    standAO.eulerAngles = SCNVector3(-Double.pi / 2.0, 0.14, 0)
                    deckAO.position = SCNVector3(1.55, 0.008, 0.34)
                    deckAO.eulerAngles = SCNVector3(-Double.pi / 2.0, -0.05, 0)
                }
            }

            switch preset {
            case .listeningRoom:
                self.scene.lightingEnvironment.intensity = 0.68
                self.sunSpotLightNode.light?.color = NSColor(calibratedRed: 1.0, green: 0.90, blue: 0.76, alpha: 1.0)
                self.sunSpotLightNode.light?.intensity = transparent ? 880 : 980
                self.sunSpotLightNode.light?.gobo?.contents = ProceduralArtwork.windowBlindGobo()
                self.sunSpotLightNode.light?.gobo?.intensity = transparent ? 0.0 : 0.92
                self.keyFillLightNode.light?.color = NSColor(calibratedRed: 0.95, green: 0.94, blue: 0.92, alpha: 1.0)
                self.keyFillLightNode.light?.intensity = 175
                self.ambientLightNode.light?.intensity = 110
                self.warmBounceLightNode.light?.intensity = 90
                self.lampBulbLightNode.light?.intensity = 0

            case .afterHours:
                self.wallMaterial.multiply.contents = NSColor(calibratedRed: 0.42, green: 0.40, blue: 0.44, alpha: 1.0)
                // Gentle warm paper lift so framed art & lyrics read clearly across the whole mat in dim light
                self.frameMatMaterial.emission.contents = NSColor(calibratedRed: 0.95, green: 0.72, blue: 0.42, alpha: 1.0)
                self.frameMatMaterial.emission.intensity = 0.14
                self.framePrintMaterial.emission.contents = NSColor(calibratedRed: 0.95, green: 0.72, blue: 0.42, alpha: 1.0)
                self.framePrintMaterial.emission.intensity = 0.12
                self.scene.lightingEnvironment.intensity = 0.18
                self.sunSpotLightNode.light?.color = NSColor(calibratedRed: 0.30, green: 0.38, blue: 0.60, alpha: 1.0)
                self.sunSpotLightNode.light?.intensity = transparent ? 460 : 32
                self.sunSpotLightNode.light?.gobo?.contents = ProceduralArtwork.windowBlindGobo()
                self.sunSpotLightNode.light?.gobo?.intensity = transparent ? 0.0 : 0.20
                self.keyFillLightNode.light?.color = NSColor(calibratedRed: 0.50, green: 0.55, blue: 0.75, alpha: 1.0)
                self.keyFillLightNode.light?.intensity = transparent ? 160 : 24
                self.ambientLightNode.light?.intensity = transparent ? 95 : 18
                self.warmBounceLightNode.light?.intensity = 22
                self.lampBulbLightNode.light?.intensity = 165

            case .turntable:
                self.scene.lightingEnvironment.intensity = 0.72
                self.sunSpotLightNode.light?.color = NSColor(calibratedRed: 1.0, green: 0.94, blue: 0.86, alpha: 1.0)
                self.sunSpotLightNode.light?.intensity = 740
                self.sunSpotLightNode.light?.gobo?.intensity = 0.0
                self.keyFillLightNode.light?.color = NSColor(calibratedRed: 0.96, green: 0.95, blue: 0.94, alpha: 1.0)
                self.keyFillLightNode.light?.intensity = 220
                self.ambientLightNode.light?.intensity = 115
                self.warmBounceLightNode.light?.intensity = 15
                self.lampBulbLightNode.light?.intensity = 0

            case .midnightTokyo:
                self.frameBarMaterial.diffuse.contents = NSColor(calibratedRed: 0.12, green: 0.13, blue: 0.16, alpha: 1.0)
                self.frameBarMaterial.metalness.contents = NSNumber(value: 0.72)
                self.frameMatMaterial.diffuse.contents = NSColor(calibratedRed: 0.06, green: 0.08, blue: 0.13, alpha: 1.0)
                self.frameMatMaterial.roughness.contents = NSNumber(value: 0.92)
                self.framePrintMaterial.multiply.contents = NSColor(calibratedRed: 0.16, green: 0.20, blue: 0.30, alpha: 1.0)
                self.wallMaterial.multiply.contents = NSColor(calibratedRed: 0.11, green: 0.13, blue: 0.20, alpha: 1.0)
                self.deskMaterial.diffuse.contents = ProceduralArtwork.walnutPlinthDiffuse()
                self.deskMaterial.multiply.contents = NSColor(calibratedRed: 0.55, green: 0.52, blue: 0.62, alpha: 1.0)
                self.deckMaterial.diffuse.contents = NSColor(calibratedRed: 0.16, green: 0.17, blue: 0.20, alpha: 1.0)
                self.scene.lightingEnvironment.intensity = 0.34
                self.sunSpotLightNode.light?.color = NSColor(calibratedRed: 0.58, green: 0.82, blue: 1.0, alpha: 1.0)
                self.sunSpotLightNode.light?.intensity = transparent ? 540 : 280
                self.sunSpotLightNode.light?.gobo?.contents = ProceduralArtwork.windowBlindGobo()
                self.sunSpotLightNode.light?.gobo?.intensity = transparent ? 0.0 : 0.70
                self.keyFillLightNode.light?.color = NSColor(calibratedRed: 0.75, green: 0.60, blue: 0.92, alpha: 1.0)
                self.keyFillLightNode.light?.intensity = transparent ? 160 : 55
                self.ambientLightNode.light?.intensity = transparent ? 90 : 26
                self.warmBounceLightNode.light?.intensity = 35
                self.lampBulbLightNode.light?.intensity = 0

            case .botanicalLoft:
                self.wallMaterial.multiply.contents = NSColor(calibratedRed: 0.44, green: 0.54, blue: 0.41, alpha: 1.0)
                self.deskMaterial.diffuse.contents = ProceduralArtwork.walnutPlinthDiffuse()
                self.scene.lightingEnvironment.intensity = 0.72
                self.sunSpotLightNode.light?.color = NSColor(calibratedRed: 1.0, green: 0.95, blue: 0.82, alpha: 1.0)
                self.sunSpotLightNode.light?.intensity = transparent ? 820 : 880
                self.sunSpotLightNode.light?.gobo?.contents = ProceduralArtwork.botanicalCanopyGobo()
                self.sunSpotLightNode.light?.gobo?.intensity = transparent ? 0.0 : 0.72
                self.keyFillLightNode.light?.color = NSColor(calibratedRed: 0.90, green: 0.96, blue: 0.88, alpha: 1.0)
                self.keyFillLightNode.light?.intensity = 210
                self.ambientLightNode.light?.intensity = 120
                self.warmBounceLightNode.light?.intensity = 55
                self.lampBulbLightNode.light?.intensity = 0

            case .brutalistStudio:
                self.frameBarMaterial.diffuse.contents = NSColor(calibratedRed: 0.18, green: 0.19, blue: 0.21, alpha: 1.0)
                self.frameBarMaterial.metalness.contents = NSNumber(value: 0.75)
                self.frameMatMaterial.diffuse.contents = NSColor(calibratedRed: 0.90, green: 0.91, blue: 0.92, alpha: 1.0)
                self.wallMaterial.diffuse.contents = ProceduralArtwork.concreteWallDiffuse()
                self.wallMaterial.multiply.contents = NSColor(calibratedRed: 0.82, green: 0.83, blue: 0.85, alpha: 1.0)
                self.deskMaterial.diffuse.contents = ProceduralArtwork.darkSlateDiffuse()
                self.plinthMaterial.diffuse.contents = NSColor(calibratedRed: 0.24, green: 0.25, blue: 0.27, alpha: 1.0)
                self.plinthMaterial.metalness.contents = NSNumber(value: 0.78)
                self.plinthMaterial.roughness.contents = NSNumber(value: 0.28)
                self.standMaterial.diffuse.contents = NSColor(calibratedRed: 0.22, green: 0.22, blue: 0.24, alpha: 1.0)
                self.standMaterial.metalness.contents = NSNumber(value: 0.75)
                self.deckMaterial.diffuse.contents = NSColor(calibratedRed: 0.86, green: 0.87, blue: 0.89, alpha: 1.0)
                self.scene.lightingEnvironment.intensity = 0.75
                self.sunSpotLightNode.light?.color = NSColor(calibratedRed: 0.98, green: 0.98, blue: 1.0, alpha: 1.0)
                self.sunSpotLightNode.light?.intensity = 820
                self.sunSpotLightNode.light?.gobo?.intensity = 0.0
                self.keyFillLightNode.light?.color = NSColor(calibratedRed: 0.92, green: 0.94, blue: 0.98, alpha: 1.0)
                self.keyFillLightNode.light?.intensity = 190
                self.ambientLightNode.light?.intensity = 105
                self.warmBounceLightNode.light?.intensity = 20
                self.lampBulbLightNode.light?.intensity = 0

            case .bauhaus:
                // Swiss Modernist Gallery + Dieter Rams Matte Ivory Belt-Drive Turntable + Geometric Lithograph
                self.frameBarMaterial.diffuse.contents = NSColor(calibratedRed: 0.12, green: 0.12, blue: 0.14, alpha: 1.0)
                self.frameBarMaterial.metalness.contents = NSNumber(value: 0.80)
                self.frameMatMaterial.diffuse.contents = NSColor(calibratedRed: 0.94, green: 0.92, blue: 0.88, alpha: 1.0)
                self.framePrintMaterial.diffuse.contents = ProceduralArtwork.bauhausArtImage()
                self.wallMaterial.diffuse.contents = ProceduralArtwork.plasterWallDiffuse()
                self.wallMaterial.multiply.contents = NSColor(calibratedRed: 0.84, green: 0.83, blue: 0.80, alpha: 1.0)
                self.deskMaterial.diffuse.contents = ProceduralArtwork.terrazzoDeskDiffuse()
                self.deskMaterial.multiply.contents = NSColor(calibratedRed: 0.88, green: 0.87, blue: 0.84, alpha: 1.0)
                self.plinthMaterial.diffuse.contents = NSColor(calibratedRed: 0.89, green: 0.87, blue: 0.84, alpha: 1.0)
                self.plinthMaterial.metalness.contents = NSNumber(value: 0.06)
                self.plinthMaterial.roughness.contents = NSNumber(value: 0.28)
                self.standMaterial.diffuse.contents = NSColor(calibratedRed: 0.84, green: 0.83, blue: 0.80, alpha: 1.0)
                self.standMaterial.metalness.contents = NSNumber(value: 0.25)
                self.deckMaterial.diffuse.contents = NSColor(calibratedRed: 0.92, green: 0.90, blue: 0.87, alpha: 1.0)
                self.scene.lightingEnvironment.intensity = 0.56
                self.sunSpotLightNode.light?.color = NSColor(calibratedRed: 1.0, green: 0.96, blue: 0.90, alpha: 1.0)
                self.sunSpotLightNode.light?.intensity = 520
                self.sunSpotLightNode.light?.gobo?.intensity = 0.0
                self.keyFillLightNode.light?.color = NSColor(calibratedRed: 0.92, green: 0.95, blue: 1.0, alpha: 1.0)
                self.keyFillLightNode.light?.intensity = 130
                self.ambientLightNode.light?.intensity = 68
                self.warmBounceLightNode.light?.intensity = 22
                self.lampBulbLightNode.light?.intensity = 0

            case .kyotoZen:
                // Hinoki Cedar Tea Listening Room + Shoji Screen Light + Japanese Ukiyo-e Woodblock Print
                self.frameBarMaterial.diffuse.contents = ProceduralArtwork.charredCedarDiffuse()
                self.frameMatMaterial.diffuse.contents = NSColor(calibratedRed: 0.94, green: 0.89, blue: 0.78, alpha: 1.0)
                self.framePrintMaterial.diffuse.contents = ProceduralArtwork.ukiyoeKyotoImage()
                self.wallMaterial.diffuse.contents = ProceduralArtwork.plasterWallDiffuse()
                self.wallMaterial.multiply.contents = NSColor(calibratedRed: 0.72, green: 0.68, blue: 0.60, alpha: 1.0)
                self.deskMaterial.diffuse.contents = ProceduralArtwork.charredCedarDiffuse()
                self.plinthMaterial.diffuse.contents = ProceduralArtwork.hinokiWoodDiffuse()
                self.plinthMaterial.metalness.contents = NSNumber(value: 0.04)
                self.plinthMaterial.roughness.contents = NSNumber(value: 0.44)
                self.standMaterial.diffuse.contents = ProceduralArtwork.hinokiWoodDiffuse()
                self.deckMaterial.diffuse.contents = NSColor(calibratedRed: 0.16, green: 0.14, blue: 0.12, alpha: 1.0)
                self.scene.lightingEnvironment.intensity = 0.42
                self.sunSpotLightNode.light?.color = NSColor(calibratedRed: 1.0, green: 0.86, blue: 0.66, alpha: 1.0)
                self.sunSpotLightNode.light?.intensity = transparent ? 760 : 620
                self.sunSpotLightNode.light?.gobo?.contents = ProceduralArtwork.shojiScreenGobo()
                self.sunSpotLightNode.light?.gobo?.intensity = transparent ? 0.0 : 0.86
                self.keyFillLightNode.light?.color = NSColor(calibratedRed: 0.84, green: 0.88, blue: 0.90, alpha: 1.0)
                self.keyFillLightNode.light?.intensity = transparent ? 175 : 105
                self.ambientLightNode.light?.intensity = transparent ? 105 : 58
                self.warmBounceLightNode.light?.intensity = 82
                self.lampBulbLightNode.light?.intensity = 0

            case .spaceAge:
                // 1970s Curved Glossy Tangerine Pod Console + Chrome Space Lamp + Solar Eclipse Poster
                self.frameBarMaterial.diffuse.contents = NSColor(calibratedRed: 0.82, green: 0.83, blue: 0.85, alpha: 1.0)
                self.frameBarMaterial.metalness.contents = NSNumber(value: 0.92)
                self.frameMatMaterial.diffuse.contents = NSColor(calibratedRed: 0.13, green: 0.10, blue: 0.18, alpha: 1.0)
                self.frameMatMaterial.roughness.contents = NSNumber(value: 0.88)
                self.framePrintMaterial.diffuse.contents = ProceduralArtwork.spaceAgeOrbitalImage()
                self.framePrintMaterial.multiply.contents = NSColor(calibratedRed: 0.85, green: 0.82, blue: 0.88, alpha: 1.0)
                self.wallMaterial.diffuse.contents = ProceduralArtwork.concreteWallDiffuse()
                self.wallMaterial.multiply.contents = NSColor(calibratedRed: 0.34, green: 0.28, blue: 0.32, alpha: 1.0)
                self.deskMaterial.diffuse.contents = ProceduralArtwork.travertineDeskDiffuse()
                self.standMaterial.diffuse.contents = NSColor(calibratedRed: 0.95, green: 0.93, blue: 0.88, alpha: 1.0)
                self.standMaterial.metalness.contents = NSNumber(value: 0.18)
                self.scene.lightingEnvironment.intensity = 0.54
                self.sunSpotLightNode.light?.color = NSColor(calibratedRed: 1.0, green: 0.84, blue: 0.64, alpha: 1.0)
                self.sunSpotLightNode.light?.intensity = transparent ? 820 : 660
                self.sunSpotLightNode.light?.gobo?.intensity = 0.0
                self.keyFillLightNode.light?.color = NSColor(calibratedRed: 0.86, green: 0.80, blue: 0.96, alpha: 1.0)
                self.keyFillLightNode.light?.intensity = transparent ? 175 : 115
                self.ambientLightNode.light?.intensity = transparent ? 105 : 64
                self.warmBounceLightNode.light?.intensity = 95
                self.lampBulbLightNode.light?.intensity = 0
            }

            self.applyVinylDiscAppearance()
            self.applyScreenSafeCamera(preset: preset, framing: framing, metrics: self.currentMetrics)
        }

        if animated {
            SCNTransaction.begin()
            SCNTransaction.animationDuration = 0.65
            SCNTransaction.animationTimingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            applyChanges()
            SCNTransaction.commit()
        } else {
            SCNTransaction.begin()
            SCNTransaction.disableActions = true
            applyChanges()
            SCNTransaction.commit()
        }

        // Refresh framed lyrics colors when scene changes
        let curLyrics = lyricsLock.withLock { state -> (LyricsPayload?, Bool) in
            state.lastRenderedIndex = Int.min
            return (state.payload, state.enabled)
        }
        lyricImageCache.removeAll()
        refreshFrameLyricsIfNeeded(atElapsed: currentElapsedSnapshot(), payload: curLyrics.0, enabled: curLyrics.1, animated: false)
    }

    private func applyScreenSafeCamera(
        preset: VinylScenePreset,
        framing: FramingMode,
        metrics: ViewportMetrics
    ) {
        let aspect = max(0.75, metrics.aspectRatio)
        let usableW = max(0.55, 1.0 - metrics.leftInsetFraction - metrics.rightInsetFraction)
        let usableH = max(0.55, 1.0 - metrics.topInsetFraction - metrics.bottomInsetFraction)

        // Compute normalized center offsets to keep hero strictly inside visibleFrame (away from Dock & Menu Bar)
        let shiftXFrac = (metrics.leftInsetFraction - metrics.rightInsetFraction) * 0.5
        let shiftYFrac = (metrics.bottomInsetFraction - metrics.topInsetFraction) * 0.5

        let fovDeg: CGFloat = 33.0
        let tanHalfV = tan((fovDeg * .pi / 180.0) * 0.5)

        if preset == .turntable {
            // Overhead hero spans X in [-3.80 .. +3.73] (center -0.03, halfW ~ 3.85)
            let heroCenterX: CGFloat = -0.03
            let heroCenterZ: CGFloat = 0.08
            let heroHalfW: CGFloat = 3.92
            let heroHalfH: CGFloat = 1.90

            let fillFrac: CGFloat
            switch framing {
            case .wide: fillFrac = 0.64
            case .mid: fillFrac = 0.74
            case .close: fillFrac = 0.82
            }

            let distForW = heroHalfW / (fillFrac * usableW * aspect * tanHalfV)
            let distForH = heroHalfH / (fillFrac * usableH * tanHalfV)
            let dist = max(distForW, distForH)

            let halfVisH = dist * tanHalfV
            let halfVisW = halfVisH * aspect
            let targetX = heroCenterX - shiftXFrac * 2.0 * halfVisW
            let targetZ = heroCenterZ + shiftYFrac * 1.15 * halfVisH

            cameraNode.camera?.fieldOfView = fovDeg
            cameraNode.position = SCNVector3(targetX, dist * 0.96, targetZ + dist * 0.24)
            cameraNode.look(at: SCNVector3(targetX, 0.20, targetZ))
        } else {
            // Room hero: include full wall photo frame (top ~5.0) down to turntable & stand (bottom 0.0)
            let hasBackdropProps = !currentTransparent
            let heroCenterX: CGFloat = -0.05
            let heroCenterY: CGFloat = hasBackdropProps ? 2.15 : 1.48
            let heroHalfW: CGFloat = 4.05
            let heroHalfH: CGFloat = hasBackdropProps ? 2.48 : 1.85

            let fillFrac: CGFloat
            switch framing {
            case .wide: fillFrac = 0.66
            case .mid: fillFrac = 0.77
            case .close: fillFrac = 0.85
            }

            let distForW = heroHalfW / (fillFrac * usableW * aspect * tanHalfV)
            let distForH = heroHalfH / (fillFrac * usableH * tanHalfV)
            let dist = max(distForW, distForH)

            let halfVisH = dist * tanHalfV
            let halfVisW = halfVisH * aspect

            // Keep hero centered vertically inside visibleFrame (clear of both top Menu Bar and bottom Dock)
            let targetX = heroCenterX - shiftXFrac * 2.0 * halfVisW
            let targetY = heroCenterY - shiftYFrac * 1.65 * halfVisH

            cameraNode.camera?.fieldOfView = fovDeg
            cameraNode.position = SCNVector3(targetX, targetY + dist * 0.14, 0.30 + dist)
            cameraNode.look(at: SCNVector3(targetX, targetY, -0.05))
        }
    }

    func updateTrack(_ track: NowPlayingTrack) {
        let playing = track.isPlaying
        physicsLock.withLock { state in
            state.hasTrack = track.hasTrack
            state.isPlaying = playing
            state.duration = track.duration
            state.elapsed = track.elapsed
            state.rate = track.rate
            state.timestamp = track.timestamp
            if playing {
                state.animating = true
            }
        }

        let nextKey = track.hasTrack ? "\(track.artworkKey)|\(track.title)" : "__idle__"
        if nextKey != currentArtworkKey {
            currentArtworkKey = nextKey
            let cover = track.artwork ?? ProceduralArtwork.idleCoverImage()
            let cgCover = cover.cgImage(forProposedRect: nil, context: nil, hints: nil)
            let textureValue: Any = cgCover ?? cover
            currentCoverTexture = textureValue
            SCNTransaction.begin()
            SCNTransaction.disableActions = true
            albumFrontMaterial.diffuse.contents = textureValue
            centerLabelMaterial.diffuse.contents = textureValue
            if currentDiscStyle.resolved(for: currentPreset) == .pictureDisc {
                applyVinylDiscAppearance()
            }
            SCNTransaction.commit()
        }

        SCNTransaction.begin()
        SCNTransaction.animationDuration = 0.35
        statusLEDMaterial.emission.intensity = playing ? 2.2 : 0.15
        SCNTransaction.commit()

        if let hovered = currentPosterHover, hovered.isPosterControl {
            posterOverlayMaterial.diffuse.contents = posterOverlayImage(for: hovered, isPlaying: playing)
        }

        let attrText = track.hasTrack
            ? (track.artist.isEmpty ? track.title : "\(track.title) • \(track.artist)")
            : ""
        let curLyrics = lyricsLock.withLock { state -> (LyricsPayload?, Bool) in
            state.attribution = attrText
            return (state.payload, state.enabled)
        }
        refreshFrameLyricsIfNeeded(
            atElapsed: currentLyricElapsedSnapshot(),
            payload: curLyrics.0,
            enabled: curLyrics.1,
            animated: true
        )
    }

    func updateLyrics(
        _ payload: LyricsPayload?,
        enabled: Bool,
        style: LyricDisplayStyle = .editorial,
        syncOffset: Double = 0.0,
        attribution: String? = nil
    ) {
        physicsLock.withLock { state in
            state.syncOffset = syncOffset
        }
        let shouldRedraw = lyricsLock.withLock { state -> Bool in
            let nextAttr = attribution ?? state.attribution
            let changed = (state.payload != payload)
                || (state.enabled != enabled)
                || (state.style != style)
                || (style == .card && nextAttr != state.attribution)
            state.payload = payload
            state.enabled = enabled
            state.style = style
            if let attribution {
                state.attribution = attribution
            }
            if state.payload?.trackKey != state.lastRenderedTrackKey {
                state.lastRenderedTrackKey = state.payload?.trackKey ?? ""
                state.lastRenderedIndex = Int.min
                state.lastRenderedWordIndex = Int.min
                state.pendingRenderedIndex = Int.min
                state.pendingRenderedWordIndex = Int.min
            }
            return changed
        }
        if shouldRedraw {
            lyricImageCache.removeAll()
        }
        refreshFrameLyricsIfNeeded(
            atElapsed: currentLyricElapsedSnapshot(),
            payload: payload,
            enabled: enabled,
            animated: shouldRedraw
        )
    }

    private func currentElapsedSnapshot() -> Double {
        let snapshot = physicsLock.withLock { $0 }
        let curElapsed: Double
        if snapshot.isPlaying && snapshot.timestamp > 0 {
            let effRate = snapshot.rate > 0.01 ? snapshot.rate : 1.0
            curElapsed = snapshot.elapsed + max(0, Date().timeIntervalSince1970 - snapshot.timestamp) * effRate
        } else {
            curElapsed = snapshot.elapsed
        }
        if snapshot.duration > 0.5 {
            return min(snapshot.duration, max(0, curElapsed))
        }
        return max(0, curElapsed)
    }

    private func currentLyricElapsedSnapshot() -> Double {
        let offset = physicsLock.withLock { $0.syncOffset }
        return max(0, currentElapsedSnapshot() + offset)
    }

    func applyVinylDiscStyle(_ style: VinylDiscStyle, animated: Bool = true) {
        currentDiscStyle = style
        if animated {
            SCNTransaction.begin()
            SCNTransaction.animationDuration = 0.28
            applyVinylDiscAppearance()
            SCNTransaction.commit()
        } else {
            SCNTransaction.begin()
            SCNTransaction.disableActions = true
            applyVinylDiscAppearance()
            SCNTransaction.commit()
        }
    }

    private func applyVinylDiscAppearance() {
        let resolved = currentDiscStyle.resolved(for: currentPreset)
        switch resolved {
        case .classicBlack, .matchScene:
            vinylTopMaterial.diffuse.contents = NSColor(calibratedRed: 0.018, green: 0.018, blue: 0.021, alpha: 1.0)
            vinylTopMaterial.diffuse.contentsTransform = SCNMatrix4Identity
            vinylTopMaterial.transparency = 1.0
            vinylTopMaterial.metalness.contents = NSNumber(value: 0.22)
            vinylTopMaterial.clearCoat.contents = NSNumber(value: 0.55)
            vinylEdgeMaterial.diffuse.contents = NSColor(calibratedRed: 0.025, green: 0.025, blue: 0.028, alpha: 1.0)
            slipMatMaterial.diffuse.contents = NSColor(calibratedRed: 0.09, green: 0.09, blue: 0.10, alpha: 1.0)

        case .pictureDisc:
            vinylTopMaterial.diffuse.contents = currentCoverTexture
            vinylTopMaterial.diffuse.contentsTransform = SCNMatrix4Translate(SCNMatrix4MakeScale(1, -1, 1), 0, 1, 0)
            vinylTopMaterial.transparency = 1.0
            vinylTopMaterial.metalness.contents = NSNumber(value: 0.12)
            vinylTopMaterial.clearCoat.contents = NSNumber(value: 0.72)
            vinylEdgeMaterial.diffuse.contents = NSColor(calibratedWhite: 0.88, alpha: 0.88)
            slipMatMaterial.diffuse.contents = NSColor(calibratedRed: 0.09, green: 0.09, blue: 0.10, alpha: 1.0)

        case .frostedClear:
            vinylTopMaterial.diffuse.contents = ProceduralArtwork.frostedVinylDiffuse()
            vinylTopMaterial.diffuse.contentsTransform = SCNMatrix4Identity
            vinylTopMaterial.transparency = 0.72
            vinylTopMaterial.metalness.contents = NSNumber(value: 0.16)
            vinylTopMaterial.clearCoat.contents = NSNumber(value: 0.88)
            vinylEdgeMaterial.diffuse.contents = NSColor(calibratedRed: 0.76, green: 0.82, blue: 0.88, alpha: 0.88)
            slipMatMaterial.diffuse.contents = NSColor(calibratedRed: 0.28, green: 0.30, blue: 0.35, alpha: 1.0)

        case .goldPressing:
            vinylTopMaterial.diffuse.contents = ProceduralArtwork.goldVinylDiffuse()
            vinylTopMaterial.diffuse.contentsTransform = SCNMatrix4Identity
            vinylTopMaterial.transparency = 1.0
            vinylTopMaterial.metalness.contents = NSNumber(value: 0.86)
            vinylTopMaterial.clearCoat.contents = NSNumber(value: 0.70)
            vinylEdgeMaterial.diffuse.contents = NSColor(calibratedRed: 0.82, green: 0.62, blue: 0.22, alpha: 1.0)
            slipMatMaterial.diffuse.contents = NSColor(calibratedRed: 0.10, green: 0.09, blue: 0.08, alpha: 1.0)

        case .rubyGlass:
            vinylTopMaterial.diffuse.contents = ProceduralArtwork.rubyVinylDiffuse()
            vinylTopMaterial.diffuse.contentsTransform = SCNMatrix4Identity
            vinylTopMaterial.transparency = 0.88
            vinylTopMaterial.metalness.contents = NSNumber(value: 0.18)
            vinylTopMaterial.clearCoat.contents = NSNumber(value: 0.84)
            vinylEdgeMaterial.diffuse.contents = NSColor(calibratedRed: 0.82, green: 0.12, blue: 0.24, alpha: 0.90)
            slipMatMaterial.diffuse.contents = NSColor(calibratedRed: 0.14, green: 0.14, blue: 0.16, alpha: 1.0)

        case .emeraldMarble:
            vinylTopMaterial.diffuse.contents = ProceduralArtwork.marbleVinylDiffuse()
            vinylTopMaterial.diffuse.contentsTransform = SCNMatrix4Identity
            vinylTopMaterial.transparency = 1.0
            vinylTopMaterial.metalness.contents = NSNumber(value: 0.20)
            vinylTopMaterial.clearCoat.contents = NSNumber(value: 0.76)
            vinylEdgeMaterial.diffuse.contents = NSColor(calibratedRed: 0.10, green: 0.36, blue: 0.26, alpha: 1.0)
            slipMatMaterial.diffuse.contents = NSColor(calibratedRed: 0.11, green: 0.12, blue: 0.11, alpha: 1.0)
        }
    }

    private func frameInkPalette(for preset: VinylScenePreset) -> (active: NSColor, context: NSColor, glow: NSColor?, printOpacity: CGFloat) {
        switch preset {
        case .midnightTokyo:
            return (
                active: NSColor(calibratedRed: 0.92, green: 0.99, blue: 1.0, alpha: 1.0),
                context: NSColor(calibratedRed: 0.72, green: 0.86, blue: 0.98, alpha: 0.78),
                glow: NSColor(calibratedRed: 0.20, green: 0.88, blue: 1.0, alpha: 0.60),
                printOpacity: 0.08
            )
        case .spaceAge:
            return (
                active: NSColor(calibratedRed: 0.99, green: 0.93, blue: 0.80, alpha: 1.0),
                context: NSColor(calibratedRed: 0.96, green: 0.72, blue: 0.46, alpha: 0.80),
                glow: NSColor(calibratedRed: 0.98, green: 0.52, blue: 0.18, alpha: 0.55),
                printOpacity: 0.16
            )
        case .afterHours:
            return (
                active: NSColor(calibratedRed: 0.12, green: 0.07, blue: 0.03, alpha: 0.98),
                context: NSColor(calibratedRed: 0.24, green: 0.14, blue: 0.07, alpha: 0.78),
                glow: nil,
                printOpacity: 0.20
            )
        case .brutalistStudio, .bauhaus:
            return (
                active: NSColor(calibratedRed: 0.09, green: 0.10, blue: 0.12, alpha: 0.98),
                context: NSColor(calibratedRed: 0.24, green: 0.26, blue: 0.30, alpha: 0.76),
                glow: nil,
                printOpacity: 0.18
            )
        case .listeningRoom, .botanicalLoft, .kyotoZen, .turntable:
            return (
                active: NSColor(calibratedRed: 0.12, green: 0.09, blue: 0.06, alpha: 0.98),
                context: NSColor(calibratedRed: 0.28, green: 0.22, blue: 0.16, alpha: 0.76),
                glow: nil,
                printOpacity: 0.22
            )
        }
    }

    private func cachedLineImage(
        line: LyricLine,
        isActive: Bool,
        activeWordIndex: Int?,
        preset: VinylScenePreset,
        style: LyricDisplayStyle,
        attribution: String
    ) -> CGImage? {
        let wordKey = isActive ? (activeWordIndex ?? -2) : -99
        let attrKey = (style == .card && isActive) ? attribution : ""
        let key = "\(line.id)|\(isActive ? 1 : 0)|\(wordKey)|\(preset.rawValue)|\(style.rawValue)|\(attrKey)"
        if let hit = lyricImageCache[key] {
            return hit
        }
        let palette = frameInkPalette(for: preset)
        let imgHeight = (style == .card && isActive) ? 378 : 250
        let img = LyricFrameRenderer.renderLineImage(
            text: line.text,
            isActive: isActive,
            isRTL: line.isRTL,
            words: isActive ? line.words : [],
            activeWordIndex: activeWordIndex,
            inkColor: isActive ? palette.active : palette.context,
            glowColor: isActive ? palette.glow : nil,
            style: style,
            subtitle: (style == .card && isActive) ? attribution : nil,
            pixelWidth: 840,
            pixelHeight: imgHeight
        )
        if let img {
            if lyricImageCache.count > 160 {
                lyricImageCache.removeAll()
            }
            lyricImageCache[key] = img
        }
        return img
    }

    private func refreshFrameLyricsIfNeeded(
        atElapsed elapsed: Double,
        payload: LyricsPayload?,
        enabled: Bool,
        animated: Bool
    ) {
        let useWallFrame = !currentTransparent && (currentPreset != .turntable)
        let showLyricsInFrame = useWallFrame && enabled && payload != nil && !(payload?.isInstrumental ?? false) && !(payload?.lines.isEmpty ?? true)

        let activeIdx: Int? = showLyricsInFrame ? payload?.activeIndex(at: elapsed) : nil
        let activeWordIdx: Int? = {
            guard showLyricsInFrame, let payload, let idx = activeIdx, idx >= 0, idx < payload.lines.count else { return nil }
            return payload.lines[idx].activeWordIndex(at: elapsed)
        }()

        let (lineChanged, wordChanged, prevRendered, activeStyle, attribution) = lyricsLock.withLock { state -> (Bool, Bool, Int?, LyricDisplayStyle, String) in
            state.pendingRenderedIndex = Int.min
            state.pendingRenderedWordIndex = Int.min
            if !showLyricsInFrame {
                let wasShown = (state.lastRenderedIndex != nil) || (state.lastRenderedPreset != currentPreset) || (state.lastRenderedStyle != state.style)
                state.lastRenderedIndex = nil
                state.lastRenderedWordIndex = nil
                state.lastRenderedPreset = currentPreset
                state.lastRenderedStyle = state.style
                state.lastRenderedAttribution = state.attribution
                return (wasShown, false, nil, state.style, state.attribution)
            }
            let lc = (state.lastRenderedIndex != activeIdx)
                || (state.lastRenderedPreset != currentPreset)
                || (state.lastRenderedStyle != state.style)
                || (state.style == .card && state.lastRenderedAttribution != state.attribution)
            let wc = lc || (state.lastRenderedWordIndex != activeWordIdx)
            if !lc && !wc {
                return (false, false, state.lastRenderedIndex, state.style, state.attribution)
            }
            let prev = state.lastRenderedIndex
            state.lastRenderedIndex = activeIdx
            state.lastRenderedWordIndex = activeWordIdx
            state.lastRenderedPreset = currentPreset
            state.lastRenderedStyle = state.style
            state.lastRenderedAttribution = state.attribution
            return (lc, wc, prev, state.style, state.attribution)
        }

        guard lineChanged || wordChanged || !animated else { return }

        if let plane = activeLyricNode.geometry as? SCNPlane {
            let targetH: CGFloat = (activeStyle == .card) ? 1.06 : 0.70
            if abs(plane.height - targetH) > 0.01 {
                plane.height = targetH
            }
        }

        let palette = frameInkPalette(for: currentPreset)
        if !showLyricsInFrame || payload == nil {
            let restorePrintOpacity: CGFloat = (currentPreset == .midnightTokyo) ? 0.14 : 1.0
            let clearAction = {
                self.prevLyricNode.opacity = 0.0
                self.activeLyricNode.opacity = 0.0
                self.nextLyricNode.opacity = 0.0
                self.framePrintNode.opacity = restorePrintOpacity
            }
            if animated {
                SCNTransaction.begin()
                SCNTransaction.animationDuration = 0.35
                clearAction()
                SCNTransaction.commit()
            } else {
                SCNTransaction.begin()
                SCNTransaction.disableActions = true
                clearAction()
                SCNTransaction.commit()
            }
            return
        }

        guard let payload else { return }
        let lines = payload.lines
        let curLine: LyricLine? = activeIdx.map { lines[$0] }
        let curImg = curLine.flatMap {
            cachedLineImage(
                line: $0,
                isActive: true,
                activeWordIndex: activeWordIdx,
                preset: currentPreset,
                style: activeStyle,
                attribution: attribution
            )
        }

        // Fast path: advancing word-by-word within the same line updates ONLY active word highlighting in place
        if !lineChanged && wordChanged && animated {
            SCNTransaction.begin()
            SCNTransaction.disableActions = true
            activeLyricMaterial.diffuse.contents = curImg ?? NSColor.clear
            SCNTransaction.commit()
            return
        }

        let showContext = activeStyle.showsContextLines
        let prevLine: LyricLine? = showContext ? activeIdx.flatMap { $0 > 0 ? lines[$0 - 1] : nil } : nil
        let nextLine: LyricLine? = showContext ? {
            if let idx = activeIdx {
                return (idx + 1 < lines.count) ? lines[idx + 1] : nil
            }
            return lines.first
        }() : nil

        let prevImg = prevLine.flatMap {
            cachedLineImage(
                line: $0,
                isActive: false,
                activeWordIndex: nil,
                preset: currentPreset,
                style: activeStyle,
                attribution: attribution
            )
        }
        let nextImg = nextLine.flatMap {
            cachedLineImage(
                line: $0,
                isActive: false,
                activeWordIndex: nil,
                preset: currentPreset,
                style: activeStyle,
                attribution: attribution
            )
        }

        prevLyricNode.removeAllActions()
        activeLyricNode.removeAllActions()
        nextLyricNode.removeAllActions()

        SCNTransaction.begin()
        SCNTransaction.disableActions = true
        framePrintNode.opacity = palette.printOpacity
        prevLyricMaterial.diffuse.contents = prevImg ?? NSColor.clear
        activeLyricMaterial.diffuse.contents = curImg ?? NSColor.clear
        nextLyricMaterial.diffuse.contents = nextImg ?? NSColor.clear

        let isSeekJump: Bool = {
            guard let cur = activeIdx, let prev = prevRendered, prev != Int.min else { return false }
            return abs(cur - prev) > 1
        }()
        let gapToNext: Double = {
            guard let cur = activeIdx, cur + 1 < lines.count else { return 3.0 }
            return max(0.2, lines[cur + 1].time - lines[cur].time)
        }()
        let fastMode = isSeekJump || gapToNext < 1.15

        if animated {
            if isSeekJump {
                prevLyricNode.position = SCNVector3(0, 0.64, -0.010)
                prevLyricNode.scale = SCNVector3(0.84, 0.84, 1.0)
                prevLyricNode.opacity = 0.0

                activeLyricNode.position = SCNVector3(0, -0.08, -0.008)
                activeLyricNode.scale = SCNVector3(0.96, 0.96, 1.0)
                activeLyricNode.opacity = (curImg != nil) ? 0.25 : 0.0

                nextLyricNode.position = SCNVector3(0, -0.64, -0.010)
                nextLyricNode.scale = SCNVector3(0.84, 0.84, 1.0)
                nextLyricNode.opacity = 0.0
            } else {
                prevLyricNode.position = SCNVector3(0, fastMode ? 0.12 : 0.16, -0.010)
                prevLyricNode.scale = SCNVector3(0.95, 0.95, 1.0)
                prevLyricNode.opacity = (prevImg != nil) ? 0.78 : 0.0

                activeLyricNode.position = SCNVector3(0, fastMode ? -0.10 : -0.14, -0.008)
                activeLyricNode.scale = SCNVector3(0.94, 0.94, 1.0)
                activeLyricNode.opacity = (curImg != nil) ? 0.78 : 0.0

                nextLyricNode.position = SCNVector3(0, -0.76, -0.010)
                nextLyricNode.scale = SCNVector3(0.82, 0.82, 1.0)
                nextLyricNode.opacity = 0.0
            }
        } else {
            prevLyricNode.position = SCNVector3(0, 0.64, -0.010)
            prevLyricNode.scale = SCNVector3(0.84, 0.84, 1.0)
            prevLyricNode.opacity = (prevImg != nil) ? 0.72 : 0.0

            activeLyricNode.position = SCNVector3(0, 0.0, -0.008)
            activeLyricNode.scale = SCNVector3(1.0, 1.0, 1.0)
            activeLyricNode.opacity = (curImg != nil) ? 1.0 : 0.0

            nextLyricNode.position = SCNVector3(0, -0.64, -0.010)
            nextLyricNode.scale = SCNVector3(0.84, 0.84, 1.0)
            nextLyricNode.opacity = (nextImg != nil) ? 0.76 : 0.0
        }
        SCNTransaction.commit()

        if animated {
            let dur = isSeekJump ? 0.12 : (fastMode ? 0.15 : 0.20)
            let prevMove = SCNAction.move(to: SCNVector3(0, 0.64, -0.010), duration: dur)
            prevMove.timingMode = .easeOut
            let prevScale = SCNAction.scale(to: 0.84, duration: dur)
            prevScale.timingMode = .easeOut
            let prevFade = SCNAction.fadeOpacity(to: (prevImg != nil) ? 0.72 : 0.0, duration: dur)
            prevFade.timingMode = .easeOut
            prevLyricNode.runAction(.group([prevMove, prevScale, prevFade]))

            let curMove = SCNAction.move(to: SCNVector3(0, 0.0, -0.008), duration: dur)
            curMove.timingMode = .easeOut
            let curScale = SCNAction.scale(to: 1.0, duration: dur)
            curScale.timingMode = .easeOut
            let curFade = SCNAction.fadeOpacity(to: (curImg != nil) ? 1.0 : 0.0, duration: dur)
            curFade.timingMode = .easeOut
            activeLyricNode.runAction(.group([curMove, curScale, curFade]))

            let nextMove = SCNAction.move(to: SCNVector3(0, -0.64, -0.010), duration: dur)
            nextMove.timingMode = .easeOut
            let nextScale = SCNAction.scale(to: 0.84, duration: dur)
            nextScale.timingMode = .easeOut
            let nextFade = SCNAction.fadeOpacity(to: (nextImg != nil) ? 0.76 : 0.0, duration: dur)
            nextFade.timingMode = .easeOut
            nextLyricNode.runAction(.group([nextMove, nextScale, nextFade]))
        }
    }

    // MARK: - Frame Render Loop

    func renderer(_ renderer: any SCNSceneRenderer, updateAtTime time: TimeInterval) {
        let snapshot = physicsLock.withLock { $0 }
        let playing = snapshot.isPlaying

        let dt: Double
        if lastFrameTime == 0 {
            dt = 1.0 / 30.0
        } else {
            let rawDelta = time - lastFrameTime
            if rawDelta < 0.002 {
                return
            }
            dt = min(0.1, rawDelta)
        }
        lastFrameTime = time

        // Compute real-time progress without needing any background Combine timer
        let curElapsed: Double
        if snapshot.duration > 0.5 {
            let nowEpoch = Date().timeIntervalSince1970
            let rawElapsed: Double
            if playing && snapshot.timestamp > 0 {
                let effRate = snapshot.rate > 0.01 ? snapshot.rate : 1.0
                rawElapsed = snapshot.elapsed + max(0, nowEpoch - snapshot.timestamp) * effRate
            } else {
                rawElapsed = snapshot.elapsed
            }
            curElapsed = min(snapshot.duration, max(0, rawElapsed))
        } else {
            curElapsed = max(0, snapshot.elapsed)
        }
        let progress = snapshot.duration > 0.5 ? min(1.0, max(0.0, curElapsed / snapshot.duration)) : 0.0

        // Check if active line OR word-by-word highlight transitioned; dispatch at most once per change
        if snapshot.hasTrack {
            let lyricElapsed = max(0, curElapsed + snapshot.syncOffset)
            let lyricCue = lyricsLock.withLock { state -> Bool in
                guard state.enabled, let p = state.payload, !p.isInstrumental, !p.lines.isEmpty else {
                    return false
                }
                let nextIdx = p.activeIndex(at: lyricElapsed)
                let nextWordIdx: Int? = nextIdx.flatMap { idx in
                    guard idx >= 0, idx < p.lines.count else { return nil }
                    return p.lines[idx].activeWordIndex(at: lyricElapsed)
                }
                let changedRendered = (nextIdx != state.lastRenderedIndex) || (nextWordIdx != state.lastRenderedWordIndex)
                let matchesPending = (nextIdx == state.pendingRenderedIndex) && (nextWordIdx == state.pendingRenderedWordIndex)
                if changedRendered && !matchesPending {
                    state.pendingRenderedIndex = nextIdx
                    state.pendingRenderedWordIndex = nextWordIdx
                    return true
                }
                return false
            }
            if lyricCue {
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    let latestElapsed = self.currentLyricElapsedSnapshot()
                    let curLyrics = self.lyricsLock.withLock { ($0.payload, $0.enabled) }
                    self.refreshFrameLyricsIfNeeded(
                        atElapsed: latestElapsed,
                        payload: curLyrics.0,
                        enabled: curLyrics.1,
                        animated: true
                    )
                }
            }
        }

        if playing {
            currentRPMVelocity += (targetSpinVelocity - currentRPMVelocity) * min(1.0, dt * 3.8)
        } else {
            currentRPMVelocity += (0.0 - currentRPMVelocity) * min(1.0, dt * 12.0)
            if abs(currentRPMVelocity) < 0.12 {
                currentRPMVelocity = 0.0
            }
        }
        if abs(currentRPMVelocity) > 0.0005 {
            platterAngle += currentRPMVelocity * dt
            platterSpinNode.eulerAngles.y = CGFloat(platterAngle)
        }

        let isDragging = snapshot.isDraggingArm
        let desiredYaw: Double
        let desiredLift: Double

        if isDragging {
            desiredYaw = snapshot.dragArmYaw
            desiredLift = snapshot.dragArmLift
            currentArmYaw += (desiredYaw - currentArmYaw) * min(1.0, dt * 20.0)
            currentArmLift += (desiredLift - currentArmLift) * min(1.0, dt * 16.0)
        } else if playing {
            desiredYaw = -0.345 - progress * 0.265
            desiredLift = -0.028
            currentArmYaw += (desiredYaw - currentArmYaw) * min(1.0, dt * 4.5)
            let dropThreshold = abs(desiredYaw - currentArmYaw) < 0.09
            let targetL = dropThreshold ? desiredLift : 0.095
            currentArmLift += (targetL - currentArmLift) * min(1.0, dt * 5.8)
        } else {
            desiredYaw = 0.0
            desiredLift = snapshot.hoverArm ? 0.132 : 0.105
            currentArmLift += (desiredLift - currentArmLift) * min(1.0, dt * 9.0)
            if currentArmLift > 0.045 {
                currentArmYaw += (desiredYaw - currentArmYaw) * min(1.0, dt * 6.5)
            }
        }

        tonearmPivotNode.eulerAngles.y = CGFloat(currentArmYaw)
        tonearmLiftNode.eulerAngles.x = CGFloat(currentArmLift)

        let settledVel = abs(currentRPMVelocity) < 0.002
        let settledArm = !isDragging && abs(currentArmLift - desiredLift) < 0.004 && abs(currentArmYaw - desiredYaw) < 0.005
        let stillMoving = isDragging || playing || !(settledVel && settledArm)
        physicsLock.withLock { state in
            state.animating = stillMoving
        }
    }

    // MARK: - Interactive 3D Tonearm, Turntable & Music Poster Hit-Testing / Drag

    func projectedInteractiveZones(in scnView: SCNView) -> [CGRect] {
        var zones: [CGRect] = []
        let ttCorners = [
            SCNVector3(-2.15, 0.20, -1.75),
            SCNVector3( 2.15, 0.20, -1.75),
            SCNVector3(-2.15, 0.20,  1.75),
            SCNVector3( 2.15, 0.20,  1.75),
            SCNVector3(-1.85, 1.15, -1.55),
            SCNVector3( 2.15, 1.15,  1.65)
        ]
        if let r = projectedBoundingRect(localCorners: ttCorners, relativeTo: turntableGroup, in: scnView, outset: 28) {
            zones.append(r)
        }
        let posterCorners = [
            SCNVector3(-1.50, -1.50, -0.04),
            SCNVector3( 1.50, -1.50, -0.04),
            SCNVector3(-1.50,  1.50,  0.04),
            SCNVector3( 1.50,  1.50,  0.04)
        ]
        if let pr = projectedBoundingRect(localCorners: posterCorners, relativeTo: albumJacketNode, in: scnView, outset: 12) {
            zones.append(pr)
        }
        return zones
    }

    private func projectedBoundingRect(
        localCorners: [SCNVector3],
        relativeTo node: SCNNode,
        in scnView: SCNView,
        outset: CGFloat
    ) -> CGRect? {
        var minX = CGFloat.greatestFiniteMagnitude
        var minY = CGFloat.greatestFiniteMagnitude
        var maxX = -CGFloat.greatestFiniteMagnitude
        var maxY = -CGFloat.greatestFiniteMagnitude
        for lc in localCorners {
            let wp = node.convertPosition(lc, to: nil)
            let p = scnView.projectPoint(wp)
            minX = min(minX, CGFloat(p.x))
            minY = min(minY, CGFloat(p.y))
            maxX = max(maxX, CGFloat(p.x))
            maxY = max(maxY, CGFloat(p.y))
        }
        guard maxX > minX, maxY > minY else { return nil }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY).insetBy(dx: -outset, dy: -outset)
    }

    private func distanceToSegment(_ p: CGPoint, a: CGPoint, b: CGPoint) -> CGFloat {
        let dx = b.x - a.x
        let dy = b.y - a.y
        let lenSq = dx * dx + dy * dy
        if lenSq <= 0.001 { return hypot(p.x - a.x, p.y - a.y) }
        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / lenSq))
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }

    func hitKind(atViewPoint pt: CGPoint, in scnView: SCNView) -> TurntableHitKind? {
        // Generous 2D projected capsule around the 3D tonearm + headshell so grabbing it is effortless
        let wPivot = tonearmPivotNode.convertPosition(SCNVector3(0, 0.02, -0.25), to: nil)
        let wElbow = elbowNode.convertPosition(SCNVector3Zero, to: nil)
        let wTip = headshellTipNode.convertPosition(SCNVector3Zero, to: nil)

        let pPivot = scnView.projectPoint(wPivot)
        let pElbow = scnView.projectPoint(wElbow)
        let pTip = scnView.projectPoint(wTip)

        let d1 = distanceToSegment(pt, a: CGPoint(x: pPivot.x, y: pPivot.y), b: CGPoint(x: pElbow.x, y: pElbow.y))
        let d2 = distanceToSegment(pt, a: CGPoint(x: pElbow.x, y: pElbow.y), b: CGPoint(x: pTip.x, y: pTip.y))
        if min(d1, d2) <= 28.0 {
            return .tonearm
        }

        let hits = scnView.hitTest(pt, options: [SCNHitTestOption.searchMode: SCNHitTestSearchMode.all.rawValue])
        for h in hits {
            var cur: SCNNode? = h.node
            while let n = cur {
                if n.name == "tonearm" { return .tonearm }
                if n.name == "turntable_power" { return .powerButton }
                if n.name == "vinyl_disc" { return .vinylDisc }
                if n.name == "album_poster" || n.name == "album_poster_overlay" {
                    let localPt = albumJacketNode.convertPosition(h.worldCoordinates, from: nil)
                    if abs(localPt.y) <= 1.52 {
                        if localPt.x < -0.46 {
                            return .posterPrevious
                        } else if localPt.x > 0.46 {
                            return .posterNext
                        } else {
                            return .posterPlayPause
                        }
                    }
                }
                cur = n.parent
            }
        }
        return nil
    }

    func setTurntableHover(_ kind: TurntableHitKind?, animated: Bool = true) {
        let armHovered = (kind == .tonearm)
        let diskHovered = (kind == .vinylDisc || kind == .powerButton)
        let posterHover: TurntableHitKind? = (kind?.isPosterControl == true) ? kind : nil
        let isPlaying = physicsLock.withLock { $0.isPlaying }

        let armOrDiskChanged = physicsLock.withLock { state -> Bool in
            let diff = (state.hoverArm != armHovered) || (state.hoverDisk != diskHovered)
            state.hoverArm = armHovered
            state.hoverDisk = diskHovered
            if diff { state.animating = true }
            return diff
        }
        if armOrDiskChanged {
            SCNTransaction.begin()
            if animated {
                SCNTransaction.animationDuration = 0.16
            } else {
                SCNTransaction.disableActions = true
            }
            cartridgeMaterial.emission.intensity = armHovered ? 0.55 : (physicsLock.withLock { $0.isDraggingArm } ? 0.75 : 0.0)
            SCNTransaction.commit()
        }

        if posterHover != currentPosterHover {
            currentPosterHover = posterHover
            if let posterHover {
                posterOverlayMaterial.diffuse.contents = posterOverlayImage(for: posterHover, isPlaying: isPlaying)
                SCNTransaction.begin()
                if animated {
                    SCNTransaction.animationDuration = 0.16
                } else {
                    SCNTransaction.disableActions = true
                }
                albumPosterOverlayNode.opacity = 1.0
                SCNTransaction.commit()
            } else {
                SCNTransaction.begin()
                if animated {
                    SCNTransaction.animationDuration = 0.18
                } else {
                    SCNTransaction.disableActions = true
                }
                albumPosterOverlayNode.opacity = 0.0
                SCNTransaction.commit()
            }
        }
    }

    private func posterOverlayImage(for hoverKind: TurntableHitKind, isPlaying: Bool) -> CGImage {
        let zoneTag: String = {
            switch hoverKind {
            case .posterPrevious: return "prev"
            case .posterNext: return "next"
            default: return "playpause"
            }
        }()
        let cacheKey = "\(zoneTag)|\(isPlaying ? 1 : 0)"
        if let cached = posterOverlayCache[cacheKey] {
            return cached
        }

        let side = 512
        guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: side,
                  height: side,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: cs,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            return NSImage(size: NSSize(width: 4, height: 4)).cgImage(forProposedRect: nil, context: nil, hints: nil)!
        }

        let fSide = CGFloat(side)
        ctx.clear(CGRect(x: 0, y: 0, width: fSide, height: fSide))

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        defer { NSGraphicsContext.restoreGraphicsState() }

        let warmGold = NSColor(calibratedRed: 0.95, green: 0.86, blue: 0.68, alpha: 1.0)

        // Centered floating frosted control pill embedded inside the music poster
        let pillRect = NSRect(x: 68, y: 212, width: 376, height: 88)
        let pillPath = NSBezierPath(roundedRect: pillRect, xRadius: 44, yRadius: 44)
        NSColor(calibratedWhite: 0.06, alpha: 0.80).setFill()
        pillPath.fill()
        NSColor.white.withAlphaComponent(0.24).setStroke()
        pillPath.lineWidth = 1.6
        pillPath.stroke()

        let items: [(cx: CGFloat, radius: CGFloat, symbol: String, size: CGFloat, isHovered: Bool)] = [
            (132, 29, "backward.fill", 22, hoverKind == .posterPrevious),
            (256, 34, isPlaying ? "pause.fill" : "play.fill", 26, hoverKind == .posterPlayPause),
            (380, 29, "forward.fill", 22, hoverKind == .posterNext)
        ]

        for item in items {
            let btnRect = NSRect(
                x: item.cx - item.radius,
                y: 256.0 - item.radius,
                width: item.radius * 2.0,
                height: item.radius * 2.0
            )
            let circle = NSBezierPath(ovalIn: btnRect)
            if item.isHovered {
                warmGold.withAlphaComponent(0.95).setFill()
                circle.fill()
            } else {
                NSColor.white.withAlphaComponent(item.cx == 256 ? 0.14 : 0.07).setFill()
                circle.fill()
            }

            if let sym = NSImage(systemSymbolName: item.symbol, accessibilityDescription: nil) {
                let cfg = NSImage.SymbolConfiguration(pointSize: item.size, weight: .semibold)
                    .applying(.init(paletteColors: [item.isHovered ? NSColor(calibratedWhite: 0.09, alpha: 1.0) : NSColor.white.withAlphaComponent(0.92)]))
                let configured = sym.withSymbolConfiguration(cfg) ?? sym
                let sSize = configured.size
                let xOffset: CGFloat = (item.symbol == "play.fill") ? 2.0 : 0.0
                let drawRect = NSRect(
                    x: item.cx - sSize.width * 0.5 + xOffset,
                    y: 256.0 - sSize.height * 0.5,
                    width: sSize.width,
                    height: sSize.height
                )
                configured.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1.0)
            }
        }

        // Subtle action caption below the pill for the hovered zone
        let labelText: String = {
            switch hoverKind {
            case .posterPrevious: return "PREVIOUS"
            case .posterNext: return "NEXT SONG"
            default: return isPlaying ? "PAUSE" : "PLAY"
            }
        }()
        let captionBadgeRect = NSRect(x: 190, y: 170, width: 132, height: 28)
        let badgePath = NSBezierPath(roundedRect: captionBadgeRect, xRadius: 14, yRadius: 14)
        NSColor(calibratedWhite: 0.06, alpha: 0.76).setFill()
        badgePath.fill()
        NSColor.white.withAlphaComponent(0.18).setStroke()
        badgePath.lineWidth = 1.0
        badgePath.stroke()

        let pStyle = NSMutableParagraphStyle()
        pStyle.alignment = .center
        (labelText as NSString).draw(
            in: NSRect(x: 190, y: 174.5, width: 132, height: 20),
            withAttributes: [
                .font: NSFont.systemFont(ofSize: 12.5, weight: .semibold),
                .foregroundColor: warmGold,
                .paragraphStyle: pStyle,
                .kern: 1.1
            ]
        )

        if let cg = ctx.makeImage() {
            posterOverlayCache[cacheKey] = cg
            return cg
        }
        return NSImage(size: NSSize(width: 4, height: 4)).cgImage(forProposedRect: nil, context: nil, hints: nil)!
    }

    private func pointerYaw(atViewPoint pt: CGPoint, in scnView: SCNView) -> Double? {
        let near = scnView.unprojectPoint(SCNVector3(pt.x, pt.y, 0))
        let far = scnView.unprojectPoint(SCNVector3(pt.x, pt.y, 1))
        let dy = Double(far.y - near.y)
        guard abs(dy) > 0.0001 else { return nil }
        let armPlaneWorldY = Double(turntableGroup.convertPosition(SCNVector3(0, 0.90, 0), to: nil).y)
        let t = (armPlaneWorldY - Double(near.y)) / dy
        guard t > 0 else { return nil }
        let worldPt = SCNVector3(
            Double(near.x) + Double(far.x - near.x) * t,
            armPlaneWorldY,
            Double(near.z) + Double(far.z - near.z) * t
        )
        let localDeck = turntableGroup.convertPosition(worldPt, from: nil)
        let gimbal = tonearmPivotNode.position
        let dx = Double(localDeck.x - gimbal.x)
        let dz = Double(localDeck.z - gimbal.z)
        guard hypot(dx, dz) > 0.15 else { return nil }
        let angle = atan2(dx, dz)
        // At yaw = 0, headshell tip lies at rest angle atan2(-0.20, 1.98) ~= -0.1007 rad
        return angle - (-0.1007)
    }

    func isStylusOverDisk(yaw: Double) -> Bool {
        let x0 = -0.20
        let z0 = 1.98
        let c = cos(yaw)
        let s = sin(yaw)
        let deckX = x0 * c + z0 * s + 1.44
        let deckZ = -x0 * s + z0 * c - 1.00
        let distToPlatterCenter = hypot(deckX - (-0.34), deckZ - 0.02)
        return yaw <= -0.18 && distToPlatterCenter <= 1.49
    }

    func beginTonearmDrag(atViewPoint pt: CGPoint, in scnView: SCNView) {
        let raw = pointerYaw(atViewPoint: pt, in: scnView) ?? currentArmYaw
        dragPointerYawOffset = raw - currentArmYaw
        let clampedStart = max(-0.64, min(0.18, currentArmYaw))
        physicsLock.withLock { state in
            state.isDraggingArm = true
            state.dragArmYaw = clampedStart
            state.dragArmLift = 0.125
            state.animating = true
        }
        SCNTransaction.begin()
        SCNTransaction.animationDuration = 0.12
        cartridgeMaterial.emission.intensity = 0.78
        SCNTransaction.commit()
    }

    func updateTonearmDrag(atViewPoint pt: CGPoint, in scnView: SCNView) -> (isOverDisk: Bool, yaw: Double) {
        let raw = pointerYaw(atViewPoint: pt, in: scnView) ?? (currentArmYaw + dragPointerYawOffset)
        var targetYaw = raw - dragPointerYawOffset
        // Normalize wrap-around safely across pi boundary
        while targetYaw > .pi { targetYaw -= 2.0 * .pi }
        while targetYaw < -.pi { targetYaw += 2.0 * .pi }
        let clamped = max(-0.64, min(0.18, targetYaw))
        let overDisk = isStylusOverDisk(yaw: clamped)

        physicsLock.withLock { state in
            state.isDraggingArm = true
            state.dragArmYaw = clamped
            state.dragArmLift = overDisk ? 0.085 : 0.128
            state.animating = true
        }
        return (overDisk, clamped)
    }

    func endTonearmDrag(commitPlay: Bool) {
        physicsLock.withLock { state in
            state.isDraggingArm = false
            state.hoverArm = false
            state.hoverDisk = false
            state.isPlaying = commitPlay
            state.animating = true
        }
        SCNTransaction.begin()
        SCNTransaction.animationDuration = 0.25
        cartridgeMaterial.emission.intensity = 0.0
        statusLEDMaterial.emission.intensity = commitPlay ? 2.2 : 0.15
        SCNTransaction.commit()
    }

    var isPhysicallyAnimating: Bool {
        physicsLock.withLock { $0.animating || $0.isPlaying }
    }

    // MARK: - Thumbnail & Audit Snapshot Generators

    static func loadOrRenderSceneThumbnails(sampleArtwork: NSImage?) -> [VinylScenePreset: NSImage] {
        var results: [VinylScenePreset: NSImage] = [:]
        var missing: [VinylScenePreset] = []
        for preset in VinylScenePreset.allCases {
            if let cached = ProceduralArtwork.loadCachedThumbnail(for: preset) {
                results[preset] = cached
            } else {
                missing.append(preset)
            }
        }
        guard !missing.isEmpty else { return results }

        let controller = VinylSceneController()
        let cover = sampleArtwork ?? ProceduralArtwork.demoCoverImage()
        controller.currentCoverTexture = cover
        controller.albumFrontMaterial.diffuse.contents = cover
        controller.centerLabelMaterial.diffuse.contents = cover
        controller.tonearmPivotNode.eulerAngles.y = -0.44
        controller.tonearmLiftNode.eulerAngles.x = -0.028
        controller.statusLEDMaterial.emission.intensity = 2.0

        let renderer = SCNRenderer(device: nil, options: nil)
        renderer.scene = controller.scene
        let renderSize = CGSize(width: 280, height: 175)

        for preset in missing {
            controller.applyConfiguration(
                preset: preset,
                framing: .mid,
                transparent: false,
                metrics: .standardMacBook,
                animated: false
            )
            renderer.pointOfView = controller.cameraNode
            let img = renderer.snapshot(atTime: 0, with: renderSize, antialiasingMode: .multisampling2X)
            results[preset] = img
            ProceduralArtwork.saveCachedThumbnail(img, for: preset)
        }
        return results
    }

    static func renderAuditSnapshots(to directoryURL: URL) {
        let controller = VinylSceneController()
        let cover = ProceduralArtwork.demoCoverImage()
        controller.currentCoverTexture = cover
        controller.albumFrontMaterial.diffuse.contents = cover
        controller.centerLabelMaterial.diffuse.contents = cover
        controller.tonearmPivotNode.eulerAngles.y = -0.42
        controller.tonearmLiftNode.eulerAngles.x = -0.028
        controller.statusLEDMaterial.emission.intensity = 2.2

        let renderer = SCNRenderer(device: nil, options: nil)
        renderer.scene = controller.scene
        let size = CGSize(width: 1440, height: 900)

        let cases: [(String, VinylScenePreset, FramingMode, Bool)] = [
            ("listening_room.png", .listeningRoom, .mid, false),
            ("after_hours.png", .afterHours, .mid, false),
            ("turntable.png", .turntable, .mid, false),
            ("midnight_tokyo.png", .midnightTokyo, .mid, false),
            ("botanical_loft.png", .botanicalLoft, .mid, false),
            ("brutalist_studio.png", .brutalistStudio, .mid, false),
            ("bauhaus.png", .bauhaus, .mid, false),
            ("kyoto_zen.png", .kyotoZen, .mid, false),
            ("space_age.png", .spaceAge, .mid, false),
            ("transparent.png", .listeningRoom, .mid, true)
        ]

        controller.updateTrack(NowPlayingTrack(
            title: "Midnight Groove",
            artist: "iVinyl Studio",
            album: "Analog Sessions",
            duration: 248,
            elapsed: 6.0,
            rate: 1.0,
            timestamp: Date().timeIntervalSince1970,
            isPlaying: true,
            bundleId: "",
            appName: "",
            pid: 0,
            artwork: cover,
            artworkKey: "audit",
            isDemo: true
        ))
        controller.updateLyrics(LyricsPayload.demoLyrics, enabled: true)

        try? FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        for (name, preset, framing, transparent) in cases {
            controller.applyConfiguration(
                preset: preset,
                framing: framing,
                transparent: transparent,
                metrics: .standardMacBook,
                animated: false
            )
            controller.refreshFrameLyricsIfNeeded(atElapsed: 6.2, payload: LyricsPayload.demoLyrics, enabled: true, animated: false)
            renderer.pointOfView = controller.cameraNode
            let img = renderer.snapshot(atTime: 0, with: size, antialiasingMode: .multisampling4X)
            if let tiff = img.tiffRepresentation,
               let rep = NSBitmapImageRep(data: tiff),
               let png = rep.representation(using: .png, properties: [:]) {
                try? png.write(to: directoryURL.appendingPathComponent(name))
            }
        }

        // Also verify Instagram-inspired Story Card & Typewriter formats cleanly in --render-audit
        controller.applyConfiguration(preset: .listeningRoom, framing: .mid, transparent: false, metrics: .standardMacBook, animated: false)
        controller.updateLyrics(LyricsPayload.demoLyrics, enabled: true, style: .card, syncOffset: 0.0, attribution: "Midnight Groove • Vinyl Studio Session")
        controller.refreshFrameLyricsIfNeeded(atElapsed: 6.2, payload: LyricsPayload.demoLyrics, enabled: true, animated: false)
        renderer.pointOfView = controller.cameraNode
        let cardImg = renderer.snapshot(atTime: 0, with: size, antialiasingMode: .multisampling4X)
        if let tiff = cardImg.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: directoryURL.appendingPathComponent("style_card_frame.png"))
        }

        controller.updateLyrics(LyricsPayload.demoLyrics, enabled: true, style: .editorial, syncOffset: 0.0, attribution: "Midnight Groove • Vinyl Studio Session")

        // Render overhead Picture Disc pressing audit snapshot
        controller.applyVinylDiscStyle(.pictureDisc, animated: false)
        controller.applyConfiguration(preset: .turntable, framing: .mid, transparent: false, metrics: .standardMacBook, animated: false)
        renderer.pointOfView = controller.cameraNode
        let picImg = renderer.snapshot(atTime: 0, with: size, antialiasingMode: .multisampling4X)
        if let tiff = picImg.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: directoryURL.appendingPathComponent("vinyl_picture_disc.png"))
        }
        controller.applyVinylDiscStyle(.matchScene, animated: false)

        // Verify Urdu RTL word-by-word rendering on wall frame + 16:9 widescreen poster aspect framing
        controller.applyVinylDiscStyle(.matchScene, animated: false)

        // Render hovered music poster controls preview cleanly over Listening Room
        controller.applyConfiguration(preset: .listeningRoom, framing: .mid, transparent: false, metrics: .standardMacBook, animated: false)
        controller.updateLyrics(LyricsPayload.demoLyrics, enabled: true, style: .editorial, syncOffset: 0.0, attribution: "Midnight Groove • iVinyl Studio")
        controller.refreshFrameLyricsIfNeeded(atElapsed: 6.2, payload: LyricsPayload.demoLyrics, enabled: true, animated: false)
        controller.setTurntableHover(.posterPlayPause, animated: false)
        renderer.pointOfView = controller.cameraNode
        let posterHoverImg = renderer.snapshot(atTime: 0, with: size, antialiasingMode: .multisampling4X)
        if let tiff = posterHoverImg.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: directoryURL.appendingPathComponent("poster_controls_hover.png"))
        }
        controller.setTurntableHover(nil, animated: false)
        let urduLineText = "ہم بے اثر بھی اور بے قدر بھی"
        let urduWords = PhoneticLyricAligner.buildWordTimings(for: urduLineText, lineStart: 0.0, lineEnd: 4.0)
        let urduPayload = LyricsPayload(
            trackKey: "audit-urdu",
            lines: [
                LyricLine(id: 0, time: 0.0, endTime: 4.0, text: urduLineText, words: urduWords, isRTL: true),
                LyricLine(id: 1, time: 4.0, endTime: 8.0, text: "پر دل تو دل ہے نا", words: [], isRTL: true)
            ],
            isSynced: true,
            isInstrumental: false
        )
        controller.applyConfiguration(preset: .listeningRoom, framing: .mid, transparent: false, metrics: .standardMacBook, animated: false)
        controller.updateLyrics(urduPayload, enabled: true)
        controller.refreshFrameLyricsIfNeeded(atElapsed: 1.6, payload: urduPayload, enabled: true, animated: false)
        renderer.pointOfView = controller.cameraNode
        let urduImg = renderer.snapshot(atTime: 0, with: size, antialiasingMode: .multisampling4X)
        if let tiff = urduImg.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: directoryURL.appendingPathComponent("urdu_word_sync.png"))
        }

        // Also test a wide 1280x720 poster passed through aspect-true framing
        let widePoster = NSImage(size: NSSize(width: 1280, height: 720), flipped: false) { rect in
            NSGradient(colors: [
                NSColor(calibratedRed: 0.10, green: 0.22, blue: 0.36, alpha: 1.0),
                NSColor(calibratedRed: 0.72, green: 0.28, blue: 0.18, alpha: 1.0)
            ])?.draw(in: rect, angle: 18)
            let pStyle = NSMutableParagraphStyle()
            pStyle.alignment = .center
            ("WIDE 16:9 SONG POSTER" as NSString).draw(
                in: NSRect(x: 40, y: 295, width: 1200, height: 120),
                withAttributes: [
                    .font: NSFont.systemFont(ofSize: 78, weight: .bold),
                    .foregroundColor: NSColor.white,
                    .paragraphStyle: pStyle
                ]
            )
            return true
        }
        let fittedWide = NowPlayingService.normalizedSquareCoverImage(widePoster)
        let cgWide = fittedWide.cgImage(forProposedRect: nil, context: nil, hints: nil)
        controller.albumFrontMaterial.diffuse.contents = cgWide ?? fittedWide
        controller.centerLabelMaterial.diffuse.contents = cgWide ?? fittedWide
        renderer.pointOfView = controller.cameraNode
        let wideShot = renderer.snapshot(atTime: 0, with: size, antialiasingMode: .multisampling4X)
        if let tiff = wideShot.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: directoryURL.appendingPathComponent("poster_16_9_fit.png"))
        }
    }
}
