import SwiftUI
import SceneKit
import UIKit

// MARK: - Input data for the 3D scene

/// Measurements the view is computed from (not a real body pose!)
struct SceneInput: Equatable {
    var online = false
    var presence = false
    var motion = false
    var level = 0.0            // 0…100, 50 = threshold
    var breathBpm = 0.0
    var breathOk = false
    var paired = false
    var partnerSeen = false
    var ownLevel = 0.0         // link router ↔ this sensor
    var crossLevel = 0.0       // link partner ↔ this sensor
    var theirLevel = 0.0       // what the partner measures
    var amp: [Int] = []

    init() {}

    init(live: LiveData?, online: Bool) {
        guard let l = live else { return }
        self.online = online
        presence = l.presence
        motion = l.motion
        level = l.level
        breathBpm = l.vitals.breathBpm
        breathOk = l.vitals.state == "ok" && l.vitals.breathConf > 0.25
        if let p = l.partner, p.configured {
            paired = true
            partnerSeen = p.seen
            theirLevel = p.theirLevel
        }
        if let links = l.links {
            ownLevel = links.first?.level ?? l.level
            crossLevel = links.count > 1 ? links[1].level : 0
        } else {
            ownLevel = l.level
        }
        amp = l.csi.amp
    }

    /// Estimated position between the sensors: -1 = at this sensor, +1 = at the partner
    var side: Double {
        guard paired, partnerSeen else { return 0 }
        let a = ownLevel + 1, b = theirLevel + 1
        return max(-1, min(1, (b - a) / (a + b)))
    }
}

// MARK: - SceneKit controller

final class RoomScene: NSObject, SCNSceneRendererDelegate {
    let scene = SCNScene()
    private let lock = NSLock()
    private var input = SceneInput()

    private let figure = SCNNode()
    private let hips = SCNNode()
    private let torso = SCNNode()
    private let head = SCNNode()
    private var armL = SCNNode(), armR = SCNNode(), foreL = SCNNode(), foreR = SCNNode()
    private var legL = SCNNode(), legR = SCNNode(), shinL = SCNNode(), shinR = SCNNode()
    private var bodyMaterials: [SCNMaterial] = []
    private var tiles: [SCNNode] = []
    private let cols = 14, rows = 10
    private let sensorA = SCNNode()
    private let sensorB = SCNNode()
    private let beam = SCNNode()
    private let label = SCNNode()

    // animation state (only used on the render thread)
    private var lastTime: TimeInterval = 0
    private var walkPhase = 0.0
    private var pathAngle = 0.0
    private var smoothLevel = 0.0
    private var smoothSide = 0.0
    private var opacity = 0.25
    private var lastTiles: TimeInterval = 0
    private var pos = SIMD2<Float>(0, 0)

    override init() {
        super.init()
        build()
    }

    func set(_ i: SceneInput) {
        lock.lock(); input = i; lock.unlock()
    }

    private func current() -> SceneInput {
        lock.lock(); defer { lock.unlock() }
        return input
    }

    // MARK: Setup

    private func build() {
        scene.background.contents = UIColor(red: 0.02, green: 0.03, blue: 0.07, alpha: 1)
        scene.fogStartDistance = 12
        scene.fogEndDistance = 26
        scene.fogColor = UIColor(red: 0.02, green: 0.03, blue: 0.07, alpha: 1)

        let cam = SCNNode()
        cam.camera = SCNCamera()
        cam.camera?.fieldOfView = 50
        cam.camera?.wantsHDR = true
        cam.camera?.bloomIntensity = 1.2
        cam.camera?.bloomThreshold = 0.5
        cam.position = SCNVector3(0, 5.2, 8.5)
        cam.look(at: SCNVector3(0, 0.8, 0))
        scene.rootNode.addChildNode(cam)

        let amb = SCNNode()
        amb.light = SCNLight()
        amb.light?.type = .ambient
        amb.light?.intensity = 250
        scene.rootNode.addChildNode(amb)

        let key = SCNNode()
        key.light = SCNLight()
        key.light?.type = .omni
        key.light?.intensity = 600
        key.position = SCNVector3(0, 6, 3)
        scene.rootNode.addChildNode(key)

        // floor tiles (color from CSI amplitudes)
        let size: CGFloat = 0.5
        for r in 0..<rows {
            for c in 0..<cols {
                let box = SCNBox(width: size * 0.94, height: 0.02, length: size * 0.94, chamferRadius: 0.02)
                let m = SCNMaterial()
                m.lightingModel = .constant
                m.diffuse.contents = UIColor(red: 0.05, green: 0.1, blue: 0.2, alpha: 1)
                box.materials = [m]
                let n = SCNNode(geometry: box)
                n.position = SCNVector3(Float(CGFloat(c) - CGFloat(cols - 1) / 2) * Float(size), 0,
                                        Float(CGFloat(r) - CGFloat(rows - 1) / 2) * Float(size))
                scene.rootNode.addChildNode(n)
                tiles.append(n)
            }
        }

        // room edges
        let frame = SCNNode(geometry: SCNBox(width: CGFloat(cols) * size, height: 2.6, length: CGFloat(rows) * size, chamferRadius: 0))
        let fm = SCNMaterial()
        fm.fillMode = .lines
        fm.lightingModel = .constant
        fm.diffuse.contents = UIColor(red: 0.2, green: 0.5, blue: 0.9, alpha: 0.25)
        frame.geometry?.materials = [fm]
        frame.position = SCNVector3(0, 1.3, 0)
        scene.rootNode.addChildNode(frame)

        // sensors
        setupSensor(sensorA, color: .systemCyan)
        sensorA.position = SCNVector3(-3.2, 1.0, -2.2)
        setupSensor(sensorB, color: .systemPurple)
        sensorB.position = SCNVector3(3.2, 1.0, -2.2)
        sensorB.isHidden = true

        // radio link between the sensors
        let cyl = SCNCylinder(radius: 0.015, height: 6.4)
        let bm = SCNMaterial()
        bm.lightingModel = .constant
        bm.diffuse.contents = UIColor.systemTeal
        bm.emission.contents = UIColor.systemTeal
        cyl.materials = [bm]
        beam.geometry = cyl
        beam.eulerAngles = SCNVector3(0, 0, Float.pi / 2)
        beam.position = SCNVector3(0, 1.0, -2.2)
        beam.opacity = 0.5
        beam.isHidden = true
        scene.rootNode.addChildNode(beam)

        buildFigure()
    }

    private func setupSensor(_ n: SCNNode, color: UIColor) {
        let box = SCNBox(width: 0.25, height: 0.12, length: 0.18, chamferRadius: 0.03)
        let m = SCNMaterial()
        m.diffuse.contents = UIColor.darkGray
        m.emission.contents = color.withAlphaComponent(0.6)
        box.materials = [m]
        n.geometry = box

        for i in 0..<2 {
            let s = SCNSphere(radius: 0.6)
            let sm = SCNMaterial()
            sm.fillMode = .lines
            sm.lightingModel = .constant
            sm.diffuse.contents = color
            s.materials = [sm]
            s.segmentCount = 18
            let wave = SCNNode(geometry: s)
            wave.opacity = 0
            n.addChildNode(wave)
            wave.scale = SCNVector3(0.2, 0.2, 0.2)
            let grow = SCNAction.group([
                SCNAction.scale(to: 2.4, duration: 2.4),
                SCNAction.sequence([SCNAction.fadeOpacity(to: 0.45, duration: 0.2),
                                    SCNAction.fadeOpacity(to: 0, duration: 2.2)])
            ])
            let reset = SCNAction.scale(to: 0.2, duration: 0)
            wave.runAction(SCNAction.sequence([SCNAction.wait(duration: 1.2 * Double(i)),
                                               SCNAction.repeatForever(SCNAction.sequence([grow, reset]))]))
        }
        scene.rootNode.addChildNode(n)
    }

    private func bodyMaterial() -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = UIColor(red: 0.3, green: 0.8, blue: 1, alpha: 1)
        m.emission.contents = UIColor(red: 0.1, green: 0.55, blue: 1, alpha: 1)
        m.transparency = 0.85
        m.blendMode = .add
        m.writesToDepthBuffer = false
        bodyMaterials.append(m)
        return m
    }

    private func joint(_ r: CGFloat = 0.055) -> SCNNode {
        let s = SCNSphere(radius: r)
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = UIColor.systemRed
        m.emission.contents = UIColor.systemRed
        s.materials = [m]
        return SCNNode(geometry: s)
    }

    /// Limb with its pivot at the top; the capsule mesh hangs down
    private func limb(length: CGFloat, radius: CGFloat) -> SCNNode {
        let pivot = SCNNode()
        let cap = SCNCapsule(capRadius: radius, height: length)
        cap.materials = [bodyMaterial()]
        let mesh = SCNNode(geometry: cap)
        mesh.position = SCNVector3(0, Float(-length / 2), 0)
        pivot.addChildNode(mesh)
        pivot.addChildNode(joint())
        return pivot
    }

    private func buildFigure() {
        scene.rootNode.addChildNode(figure)
        hips.position = SCNVector3(0, 0.95, 0)
        figure.addChildNode(hips)

        let t = SCNCapsule(capRadius: 0.17, height: 0.62)
        t.materials = [bodyMaterial()]
        torso.geometry = t
        torso.position = SCNVector3(0, 0.3, 0)
        hips.addChildNode(torso)
        hips.addChildNode(joint(0.07))

        let h = SCNSphere(radius: 0.13)
        h.materials = [bodyMaterial()]
        head.geometry = h
        head.position = SCNVector3(0, 0.75, 0)
        hips.addChildNode(head)

        armL = limb(length: 0.32, radius: 0.05); armL.position = SCNVector3(-0.24, 0.55, 0)
        armR = limb(length: 0.32, radius: 0.05); armR.position = SCNVector3(0.24, 0.55, 0)
        foreL = limb(length: 0.3, radius: 0.045); foreL.position = SCNVector3(0, -0.32, 0)
        foreR = limb(length: 0.3, radius: 0.045); foreR.position = SCNVector3(0, -0.32, 0)
        armL.addChildNode(foreL); armR.addChildNode(foreR)
        hips.addChildNode(armL); hips.addChildNode(armR)

        legL = limb(length: 0.46, radius: 0.065); legL.position = SCNVector3(-0.11, 0, 0)
        legR = limb(length: 0.46, radius: 0.065); legR.position = SCNVector3(0.11, 0, 0)
        shinL = limb(length: 0.44, radius: 0.055); shinL.position = SCNVector3(0, -0.46, 0)
        shinR = limb(length: 0.44, radius: 0.055); shinR.position = SCNVector3(0, -0.46, 0)
        legL.addChildNode(shinL); legR.addChildNode(shinR)
        hips.addChildNode(legL); hips.addChildNode(legR)
    }

    // MARK: Per-frame animation

    func renderer(_ renderer: SCNSceneRenderer, updateAtTime time: TimeInterval) {
        let inp = current()
        let dt = lastTime == 0 ? 1.0 / 60 : min(0.1, time - lastTime)
        lastTime = time

        let k = 1 - exp(-dt * 3)
        let target = inp.online ? inp.level : 0
        smoothLevel += (target - smoothLevel) * k
        smoothSide += (inp.side - smoothSide) * (1 - exp(-dt * 1.2))

        // visibility: ghost when nobody is detected
        let targetOpacity = !inp.online ? 0.08 : (inp.presence || inp.motion ? 1.0 : 0.18)
        opacity += (targetOpacity - opacity) * k
        figure.opacity = CGFloat(opacity)

        // walk when motion is detected
        let activity = max(0, min(1, (smoothLevel - 25) / 60))
        let walking = inp.motion || activity > 0.45
        let speed = walking ? 0.6 + activity * 1.6 : 0
        walkPhase += dt * (walking ? 5 + activity * 4 : 0)
        pathAngle += dt * speed * 0.35

        // position: without partner wander the room, with partner lean to the side with more signal
        let centerX = Float(smoothSide) * 2.2
        let rx: Float = inp.paired && inp.partnerSeen ? 0.9 : 2.0
        let target2 = SIMD2<Float>(centerX + rx * Float(cos(pathAngle)), 0.3 + 1.2 * Float(sin(pathAngle)))
        pos += (target2 - pos) * Float(1 - exp(-dt * 2))
        let dir = SIMD2<Float>(-Float(sin(pathAngle)), Float(cos(pathAngle)))
        figure.position = SCNVector3(pos.x, 0, pos.y)
        if walking {
            figure.eulerAngles.y = atan2(dir.x * rx, dir.y * 1.2)
        }

        let sw = Float(walking ? 0.55 * (0.6 + activity * 0.6) : 0.0)
        let s = Float(sin(walkPhase))
        legL.eulerAngles.x = sw * s
        legR.eulerAngles.x = -sw * s
        shinL.eulerAngles.x = -max(0, -s) * sw * 1.2
        shinR.eulerAngles.x = -max(0, s) * sw * 1.2
        armL.eulerAngles.x = -sw * s * 0.8
        armR.eulerAngles.x = sw * s * 0.8
        foreL.eulerAngles.x = walking ? -0.35 : -0.08
        foreR.eulerAngles.x = walking ? -0.35 : -0.08
        hips.position.y = 0.95 + (walking ? abs(s) * 0.04 : 0)

        // breathing: chest rises/falls at the measured rate
        let bpm = inp.breathOk ? inp.breathBpm : 14
        let br = sin(time * 2 * .pi * bpm / 60)
        let amp = Float(walking ? 0.01 : (inp.breathOk ? 0.05 : 0.02))
        torso.scale = SCNVector3(1 + amp * Float(br), 1 + amp * 0.4 * Float(br), 1 + amp * Float(br))
        head.position.y = 0.75 + amp * 0.3 * Float(br)

        // color: blue = quiet, orange/red = motion
        let hot = CGFloat(max(0, min(1, (smoothLevel - 30) / 50)))
        let col = UIColor(red: 0.1 + 0.9 * hot, green: 0.55 - 0.2 * hot, blue: 1 - 0.8 * hot, alpha: 1)
        for m in bodyMaterials { m.emission.contents = col }

        // partner + radio link
        sensorB.isHidden = !inp.paired
        beam.isHidden = !inp.paired
        if inp.paired {
            let pulse = 0.25 + 0.5 * (0.5 + 0.5 * sin(time * 4))
            let strength = inp.partnerSeen ? min(1, 0.3 + inp.crossLevel / 80) : 0.1
            beam.opacity = CGFloat(pulse * strength)
        }

        if time - lastTiles > 0.15 {
            lastTiles = time
            updateTiles(inp, time: time)
        }
    }

    private func updateTiles(_ inp: SceneInput, time: TimeInterval) {
        let amp = inp.amp
        let maxA = Double(amp.max() ?? 1)
        let heat = max(0, min(1, smoothLevel / 100))
        for (i, n) in tiles.enumerated() {
            let r = i / cols, c = i % cols
            var v = 0.12
            if !amp.isEmpty && inp.online {
                let a = Double(amp[(c * 3 + r * 7) % amp.count]) / max(1, maxA)
                v = 0.1 + 0.35 * a
            }
            // heat spot around the figure
            let p = n.position
            let dx = Double(p.x - pos.x), dz = Double(p.z - pos.y)
            let d = sqrt(dx * dx + dz * dz)
            let spot = (inp.presence || inp.motion) ? exp(-d * d / 0.8) * (0.3 + heat) : 0
            let ripple = 0.06 * sin(d * 5 - time * 3) * heat
            let x = max(0, min(1, v + spot + ripple))
            let color = UIColor(red: CGFloat(0.05 + 0.9 * max(0, x - 0.5) * 2),
                                green: CGFloat(0.1 + 0.6 * x),
                                blue: CGFloat(0.25 + 0.6 * (1 - x)),
                                alpha: 1)
            n.geometry?.firstMaterial?.diffuse.contents = color
        }
    }
}

// MARK: - SwiftUI wrapper

struct SceneKitRoom: UIViewRepresentable {
    var input: SceneInput

    func makeCoordinator() -> RoomScene { RoomScene() }

    func makeUIView(context: Context) -> SCNView {
        let v = SCNView()
        v.scene = context.coordinator.scene
        v.delegate = context.coordinator
        v.allowsCameraControl = true
        v.isPlaying = true
        v.rendersContinuously = true
        v.preferredFramesPerSecond = 60
        v.antialiasingMode = .multisampling4X
        v.backgroundColor = .black
        context.coordinator.set(input)
        return v
    }

    func updateUIView(_ v: SCNView, context: Context) {
        context.coordinator.set(input)
    }
}

// MARK: - "3D live view" screen

struct Scene3DScreen: View {
    @EnvironmentObject var client: DeviceClient
    @Environment(\.dismiss) private var dismiss
    @State private var showInfo = false

    private var input: SceneInput { SceneInput(live: client.live, online: client.isConnected || client.mode == .remote) }

    var body: some View {
        ZStack {
            SceneKitRoom(input: input).ignoresSafeArea()
            VStack(spacing: 10) {
                HStack(alignment: .top) {
                    PresenceBadge(input: input)
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark.circle.fill").font(.title)
                            .symbolRenderingMode(.hierarchical)
                    }
                }
                Spacer()
                HStack(alignment: .bottom, spacing: 10) {
                    vitalsPanel
                    signalPanel
                }
                Button { showInfo = true } label: {
                    Label(L("Estimated view – no real pose detection"), systemImage: "info.circle")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .padding()
            .foregroundStyle(.white)
        }
        .statusBarHidden()
        .alert(L("How does the 3D view work?"), isPresented: $showInfo) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(L("An ESP32 cannot measure a real body pose. The figure shows what the sensor really measures: presence (figure glows / ghost), motion level (walking, color), breathing rhythm (chest) and the radio disturbance in the room (floor tiles). With two paired sensors, the side of the room you are on is roughly estimated."))
        }
    }

    private var vitalsPanel: some View {
        let v = client.live?.vitals
        return VStack(alignment: .leading, spacing: 6) {
            Text(L("VITALS")).font(.caption2.weight(.bold)).foregroundStyle(.secondary)
            HStack {
                Image(systemName: "lungs.fill").foregroundStyle(.cyan)
                Text(v.map { $0.breathConf > 0.25 ? "\(Int($0.breathBpm.rounded())) /min" : "–" } ?? "–")
                    .font(.headline.monospacedDigit())
            }
            HStack {
                Image(systemName: "heart.fill").foregroundStyle(.pink)
                Text(v.map { $0.heartConf > 0.25 ? "\(Int($0.heartBpm.rounded())) bpm" : "–" } ?? "–")
                    .font(.headline.monospacedDigit())
            }
            Text(v?.stateText ?? L("No data")).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
    }

    private var signalPanel: some View {
        let l = client.live
        return VStack(alignment: .leading, spacing: 6) {
            Text(L("RADIO SIGNAL")).font(.caption2.weight(.bold)).foregroundStyle(.secondary)
            row("RSSI", l.map { "\($0.csi.rssi) dBm" } ?? "–")
            row(L("Motion"), l.map { "\(Int($0.level))" } ?? "–")
            row(L("Samples"), l.map { "\(Int($0.csi.rate))/s" } ?? "–")
            if let p = l?.partner, p.configured {
                row("Partner", p.seen ? "\(p.name) · \(Int(p.theirLevel))" : L("not found"))
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
    }

    private func row(_ k: String, _ v: String) -> some View {
        HStack {
            Text(k).font(.caption).foregroundStyle(.secondary)
            Spacer()
            Text(v).font(.caption.monospacedDigit().weight(.semibold)).lineLimit(1)
        }
    }
}

struct PresenceBadge: View {
    var input: SceneInput
    var body: some View {
        let (text, color, icon): (String, Color, String) =
            !input.online ? ("Offline", .gray, "wifi.slash") :
            input.motion ? (L("Motion"), .orange, "figure.walk") :
            input.presence ? (L("Person present"), .green, "person.fill") :
            (L("Room empty"), .blue, "person.slash")
        return Label(text, systemImage: icon)
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(color.opacity(0.35), in: Capsule())
            .overlay(Capsule().stroke(color, lineWidth: 1))
            .animation(.easeInOut, value: text)
    }
}

// MARK: - Card on the overview

struct Scene3DCard: View {
    @EnvironmentObject var client: DeviceClient
    @State private var open = false

    var body: some View {
        let input = SceneInput(live: client.live, online: client.isConnected || client.mode == .remote)
        GlassCard(title: L("3D live view"), systemImage: "cube.transparent", tint: .cyan) {
            Button { open = true } label: {
                ZStack {
                    MiniRoom(input: input)
                        .frame(height: 140)
                    VStack {
                        Spacer()
                        HStack {
                            PresenceBadge(input: input).scaleEffect(0.8, anchor: .bottomLeading)
                            Spacer()
                            Label(L("Open"), systemImage: "arrow.up.left.and.arrow.down.right")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .background(.ultraThinMaterial, in: Capsule())
                        }
                    }
                    .padding(8)
                }
                .clipShape(RoundedRectangle(cornerRadius: 14))
            }
            .buttonStyle(PressableStyle())
        }
        .fullScreenCover(isPresented: $open) { Scene3DScreen().environmentObject(client) }
    }
}

/// Lightweight 2D preview (perspective floor + glowing figure) for the overview
struct MiniRoom: View {
    var input: SceneInput
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            Canvas { ctx, size in
                ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(red: 0.02, green: 0.04, blue: 0.09)))
                let horizon = size.height * 0.25
                let hot = max(0, min(1, (input.level - 30) / 50))
                // floor grid
                for i in 0...8 {
                    let f = CGFloat(i) / 8
                    var p = Path()
                    p.move(to: CGPoint(x: size.width * (0.35 + 0.3 * f), y: horizon))
                    p.addLine(to: CGPoint(x: size.width * (-0.3 + 1.6 * f), y: size.height))
                    ctx.stroke(p, with: .color(.cyan.opacity(0.18)), lineWidth: 1)
                }
                for j in 0...6 {
                    let f = pow(CGFloat(j) / 6, 1.7)
                    let y = horizon + (size.height - horizon) * f
                    var p = Path()
                    p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: size.width, y: y))
                    ctx.stroke(p, with: .color(.cyan.opacity(0.18)), lineWidth: 1)
                }
                // figure (stick figure with knees and elbows)
                let walking = input.motion
                let x = size.width * (0.5 + 0.25 * CGFloat(sin(walking ? t * 0.5 : 0)) + 0.2 * CGFloat(input.side))
                let alpha = !input.online ? 0.12 : (input.presence || input.motion ? 1.0 : 0.25)
                let col = Color(red: 0.1 + 0.9 * hot, green: 0.6 - 0.2 * hot, blue: 1 - 0.8 * hot)
                let fig = Self.stickFigure(x: x, ground: size.height * 0.92, height: size.height * 0.72,
                                           phase: walking ? t * 6 : 0, walking: walking,
                                           breath: sin(t * 2 * .pi * (input.breathOk ? input.breathBpm : 14) / 60))
                var glow = ctx
                glow.addFilter(.blur(radius: 6))
                glow.stroke(fig, with: .color(col.opacity(alpha)), style: StrokeStyle(lineWidth: 7, lineCap: .round))
                ctx.stroke(fig, with: .color(col.opacity(alpha)), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
            }
        }
    }

    /// Human proportions: head ≈ 1/7.5 of body height, hips at half height
    static func stickFigure(x: CGFloat, ground: CGFloat, height h: CGFloat,
                            phase: Double, walking: Bool, breath: Double) -> Path {
        let headR = h * 0.075
        let s = sin(phase), c = cos(phase)
        let bob: CGFloat = walking ? CGFloat(abs(c)) * h * 0.02 : 0
        let hipY = ground - h * 0.50 - bob
        let shoulderY = ground - h * 0.80 - CGFloat(breath) * h * 0.006 - bob
        let neckY = ground - h * 0.84 - bob
        let thigh = h * 0.25, shin = h * 0.25, upper = h * 0.18, fore = h * 0.17

        func pt(_ from: CGPoint, _ len: CGFloat, _ angle: Double) -> CGPoint {
            CGPoint(x: from.x + len * CGFloat(sin(angle)), y: from.y + len * CGFloat(cos(angle)))
        }
        var p = Path()
        let hip = CGPoint(x: x, y: hipY)
        let sh = CGPoint(x: x, y: shoulderY)
        // torso + head
        p.move(to: hip); p.addLine(to: CGPoint(x: x, y: neckY))
        p.addEllipse(in: CGRect(x: x - headR, y: neckY - headR * 2.1, width: headR * 2, height: headR * 2))
        for side in [1.0, -1.0] {
            // leg: the knee bends while swinging forward
            let la = walking ? 0.45 * s * side : 0.13 * side
            let bend = walking ? 0.7 * max(0, c * side) : 0
            let knee = pt(hip, thigh, la)
            p.move(to: hip); p.addLine(to: knee); p.addLine(to: pt(knee, shin, la - bend))
            // arm: swings opposite to the leg
            let aa = walking ? -0.45 * s * side : 0.22 * side
            let ab = walking ? 0.35 + 0.3 * max(0, -s * side) : 0.05 * side
            let elbow = pt(sh, upper, aa)
            p.move(to: sh); p.addLine(to: elbow); p.addLine(to: pt(elbow, fore, aa + ab))
        }
        return p
    }
}
