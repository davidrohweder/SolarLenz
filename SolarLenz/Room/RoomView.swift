import ARKit
import AVFoundation
import RealityKit
import SwiftUI

struct RoomView: View {
    static var isSupported: Bool { RoomStage.isSupported || isPreview }
    #if DEBUG
    /// The simulator has no camera, so -room draws the same scene on a plain background.
    static let isPreview = ProcessInfo.processInfo.arguments.contains("-room")
    #else
    static let isPreview = false
    #endif

    @Environment(Explorer.self) private var explorer
    @Environment(\.dismiss) private var dismiss
    let start: RoomLayout
    @State private var camera = AVCaptureDevice.authorizationStatus(for: .video)

    var body: some View {
        Group {
            if Self.isPreview || camera == .authorized { RoomScene(layout: start) } else { primer }
        }
        .background(.black).foregroundStyle(Theme.sunlight)
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in camera = AVCaptureDevice.authorizationStatus(for: .video) }
    }

    private var primer: some View {
        VStack(spacing: Theme.Space.l) {
            Spacer()
            Image(systemName: "arkit").font(.system(size: 64)).foregroundStyle(Theme.focus)
            if camera == .notDetermined {
                Text("Put planets in your room").font(.display)
                Text("SolarLenz needs the camera to place worlds on your table. Nothing is recorded.").foregroundStyle(Theme.secondary)
                Button { Task { _ = await AVCaptureDevice.requestAccess(for: .video); camera = AVCaptureDevice.authorizationStatus(for: .video) } } label: { Text("Continue").foregroundStyle(.black).frame(maxWidth: 260) }.buttonStyle(.borderedProminent)
            } else {
                Text("The camera is off for SolarLenz").font(.display)
                Text("Turn on Camera in Settings to put planets in your room. Everything also works in 3D.").foregroundStyle(Theme.secondary)
                Button { if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) } } label: { Text("Open Settings").foregroundStyle(.black).frame(maxWidth: 260) }.buttonStyle(.borderedProminent)
            }
            Button { explorer.cover = nil; explorer.show(.space) } label: { Text("Use 3D instead").frame(maxWidth: 260) }.buttonStyle(.bordered)
            Spacer()
        }
        .multilineTextAlignment(.center).controlSize(.large).padding(Theme.Space.xl).frame(maxWidth: .infinity)
    }
}

private struct RoomScene: View {
    @Environment(Explorer.self) private var explorer
    @Environment(Talk.self) private var talk
    @Environment(\.dismiss) private var dismiss
    let layout: RoomLayout
    @State private var stage: RoomStage?
    @State private var showsWorlds = false

    private var world: SpaceObject? { explorer.selected }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let stage {
                RoomContainer(stage: stage, talk: talk, explorer: explorer).ignoresSafeArea()
                if !RoomView.isPreview, layout != .sky { Coaching(session: stage.view.session, isActive: stage.phase == .finding && !stage.takesLong).ignoresSafeArea().allowsHitTesting(false) }
                if let e = stage.edge, stage.phase == .placed || layout == .sky { EdgeArrow(edge: e) }
                controls(stage)
            }
        }
        .onAppear {
            guard stage == nil else { return }
            let s = RoomStage(explorer, preview: RoomView.isPreview)
            stage = s
            talk.aim = { [weak s] in s?.aimed }
            s.show(layout)
            UIApplication.shared.isIdleTimerDisabled = true
        }
        .onDisappear { stage?.stop(); talk.aim = nil; explorer.roomLens = nil; UIApplication.shared.isIdleTimerDisabled = false }
        .onChange(of: layout) { _, l in stage?.show(l) }
        .sheet(isPresented: $showsWorlds) { WorldPicker { explorer.select($0); showsWorlds = false } .environment(explorer).presentationDetents([.medium, .large]).preferredColorScheme(.dark) }
    }

    @ViewBuilder private func controls(_ stage: RoomStage) -> some View {
        VStack(spacing: Theme.Space.m) {
            HStack {
                Button("Close", systemImage: "xmark") { dismiss() }.labelStyle(.iconOnly).frame(width: 60, height: 60).floating(Circle()).accessibilityIdentifier("close")
                Spacer()
                if stage.phase == .placed || layout == .sky, let n = stage.aimedName {
                    VStack(spacing: 1) {
                        Text(n).font(.headline)
                        if let t = stage.aimedNote { Text(t).font(.footnote).foregroundStyle(Theme.secondary).lineLimit(2).multilineTextAlignment(.center) }
                    }
                    .padding(.horizontal, Theme.Space.l).padding(.vertical, Theme.Space.s)
                    .background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 18))
                    .accessibilityElement(children: .combine).accessibilityLabel("Pointing at \(n)")
                }
                Spacer()
                Button("Ask about this", systemImage: "mic.fill") { talk.ask() }.labelStyle(.iconOnly).frame(width: 60, height: 60).floating(Circle())
            }
            if stage.isNearSun { notice("Never look at the Sun through a camera, binoculars or a telescope", Theme.warning) }
            if let h = stage.hint { notice(h, Theme.sunlight) }
            Spacer()
            if stage.needsLocation, layout == .sky {
                VStack(spacing: Theme.Space.m) {
                    Text("SolarLenz needs your location to know which stars are above you.").multilineTextAlignment(.center)
                    Button("Open Settings") { if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) } }.buttonStyle(.borderedProminent).foregroundStyle(.black).controlSize(.large)
                }
                .padding(Theme.Space.xl).background(.black.opacity(0.8), in: RoundedRectangle(cornerRadius: Theme.cardRadius))
            }
            if stage.phase == .ready, layout != .sky {
                Button { stage.placeHere() } label: { Text("Place it here").foregroundStyle(.black).frame(maxWidth: .infinity, minHeight: 44) }.buttonStyle(.borderedProminent).font(.headline)
            } else if stage.phase == .finding, stage.takesLong {
                Button { stage.placeHere() } label: { Text("Place it in front of me").frame(maxWidth: .infinity, minHeight: 44) }.buttonStyle(.borderedProminent).foregroundStyle(.black).font(.headline)
            } else if stage.phase == .interrupted, stage.takesLong {
                Button { stage.startAgain() } label: { Text("Start again").foregroundStyle(.black).frame(maxWidth: .infinity, minHeight: 44) }.buttonStyle(.borderedProminent).font(.headline)
            }
            if layout == .oneWorld, stage.phase == .placed { worldTools }
            if layout == .sky, stage.phase != .interrupted { Text("If the names look off, drag to line them up.").font(.footnote).foregroundStyle(Theme.sunlight).shadow(color: .black, radius: 3) }
            HStack(spacing: Theme.Space.s) {
                ForEach(RoomLayout.allCases) { l in
                    Button { explorer.cover = .room(l); SoundStage.shared.play(.toggle) } label: {
                        VStack(spacing: 3) { Image(systemName: l.symbol).font(.title3); Text(l.title).font(.caption).lineLimit(1).minimumScaleFactor(0.8) }
                            .foregroundStyle(l == layout ? .black : Theme.sunlight)
                            .frame(maxWidth: .infinity, minHeight: 60)
                            .background(l == layout ? Theme.sunlight : .clear, in: RoundedRectangle(cornerRadius: 16))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityAddTraits(l == layout ? .isSelected : []).accessibilityIdentifier("layout-\(l.rawValue)")
                }
                Button("Start again", systemImage: "arrow.counterclockwise") { stage.startAgain() }.labelStyle(.iconOnly).frame(width: 50, height: 60)
            }
            .padding(5).background(.black.opacity(0.62), in: RoundedRectangle(cornerRadius: 21))
        }
        .padding(Theme.Space.l)
    }

    private var worldTools: some View {
        HStack(spacing: Theme.Space.s) {
            Button { showsWorlds = true } label: { Label(world?.name ?? "World", systemImage: "globe").frame(minHeight: 44).padding(.horizontal, Theme.Space.m) }
            Spacer()
            if world?.layers?.isEmpty == false { lens(.interior, "circle.grid.cross") }
            if world?.physical?.temperatureC != nil { lens(.temperature, "thermometer.medium") }
        }
        .buttonStyle(.plain).padding(5).background(.black.opacity(0.62), in: Capsule())
    }
    private func lens(_ l: LensLayer, _ symbol: String) -> some View {
        let on = explorer.roomLens == l
        return Button { explorer.roomLens = on ? nil : l; SoundStage.shared.play(on ? .lensOff : .lensOn) } label: {
            Label(l.title, systemImage: symbol).font(.subheadline.weight(.medium)).foregroundStyle(on ? .black : Theme.sunlight).padding(.horizontal, Theme.Space.m).frame(minHeight: 44).background(on ? Theme.sunlight : .clear, in: Capsule())
        }
        .accessibilityAddTraits(on ? .isSelected : [])
    }
    private func notice(_ s: String, _ c: Color) -> some View {
        Text(s).font(.headline).foregroundStyle(c).multilineTextAlignment(.center).padding(.horizontal, Theme.Space.l).padding(.vertical, Theme.Space.m).background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 18))
    }
}

private struct WorldPicker: View {
    @Environment(Explorer.self) private var explorer
    let pick: (String) -> Void
    var body: some View {
        let s = explorer.store, list = [s.object("sun")].compactMap { $0 } + s.planets + s.objects(.dwarfPlanet) + s.objects(.moon).filter { ($0.radiusKm ?? 0) > 190 } + s.objects(.exoplanet, .star).filter { $0.id != "sun" }
        NavigationStack {
            List(list) { o in Button { pick(o.id) } label: { RecordRow(record: .object(o)) } }
                .navigationTitle("Choose a world").toolbarTitleDisplayMode(.inline)
        }
    }
}

private struct EdgeArrow: View {
    let edge: RoomStage.Edge
    var body: some View {
        GeometryReader { g in
            let a = edge.angle * .pi / 180, w = g.size.width / 2 - 46, h = g.size.height / 2 - 230
            let k = min(w / max(abs(cos(a)), 0.001), h / max(abs(sin(a)), 0.001))
            VStack(spacing: 2) {
                Image(systemName: "arrow.right").font(.title2.weight(.bold)).rotationEffect(.degrees(edge.angle))
                Text(edge.name).font(.footnote.weight(.semibold))
            }
            .padding(10).background(.black.opacity(0.62), in: RoundedRectangle(cornerRadius: 14))
            .position(x: g.size.width / 2 + k * cos(a), y: g.size.height / 2 + k * sin(a))
        }
        .allowsHitTesting(false)
        .accessibilityElement().accessibilityLabel("\(edge.name) is off screen")
    }
}

/// Apple's own moving picture that shows how to hold the phone.
private struct Coaching: UIViewRepresentable {
    let session: ARSession
    let isActive: Bool
    func makeUIView(context: Context) -> ARCoachingOverlayView {
        let v = ARCoachingOverlayView()
        v.session = session
        v.goal = .horizontalPlane
        v.activatesAutomatically = false
        return v
    }
    func updateUIView(_ v: ARCoachingOverlayView, context: Context) { if v.isActive != isActive { v.setActive(isActive, animated: true) } }
}

private struct RoomContainer: UIViewRepresentable {
    let stage: RoomStage, talk: Talk, explorer: Explorer
    func makeCoordinator() -> Hands { Hands(stage, talk, explorer) }
    func makeUIView(context: Context) -> ARView {
        let v = stage.view, h = context.coordinator
        let tap = UITapGestureRecognizer(target: h, action: #selector(Hands.tap)), pan = UIPanGestureRecognizer(target: h, action: #selector(Hands.pan))
        let pinch = UIPinchGestureRecognizer(target: h, action: #selector(Hands.pinch)), twist = UIRotationGestureRecognizer(target: h, action: #selector(Hands.twist))
        let hold = UILongPressGestureRecognizer(target: h, action: #selector(Hands.hold))
        pan.maximumNumberOfTouches = 1
        hold.minimumPressDuration = 0.5
        for g in [tap, pan, pinch, twist, hold] { g.delegate = h; v.addGestureRecognizer(g) }
        v.isAccessibilityElement = true
        v.accessibilityLabel = "Camera view"
        return v
    }
    func updateUIView(_ v: ARView, context: Context) {}

    final class Hands: NSObject, UIGestureRecognizerDelegate {
        let stage: RoomStage, talk: Talk, explorer: Explorer
        private var isHolding = false
        init(_ s: RoomStage, _ t: Talk, _ e: Explorer) { (stage, talk, explorer) = (s, t, e) }

        @objc func tap(_ g: UITapGestureRecognizer) {
            if stage.phase == .ready, explorer.cover != .room(.sky) { stage.placeHere(); return }
            guard let id = stage.thing(at: g.location(in: g.view)) else { return }
            SoundStage.shared.play(.select)
            if explorer.store.object(id) != nil, explorer.cover != .room(.oneWorld) { explorer.select(id) }
            talk.point(at: id)
        }
        @objc func pan(_ g: UIPanGestureRecognizer) {
            stage.drag(to: g.location(in: g.view), by: g.translation(in: g.view).x)
            g.setTranslation(.zero, in: g.view)
        }
        @objc func pinch(_ g: UIPinchGestureRecognizer) { stage.scale(Float(g.scale)); g.scale = 1 }
        @objc func twist(_ g: UIRotationGestureRecognizer) { stage.rotate(Float(g.rotation)); g.rotation = 0 }
        @objc func hold(_ g: UILongPressGestureRecognizer) {
            switch g.state {
            case .began: if let id = stage.thing(at: g.location(in: g.view)) ?? stage.aimed { isHolding = true; talk.beginHold(target: id) }
            case .ended, .cancelled, .failed: if isHolding { isHolding = false; talk.endHold() }
            default: break
            }
        }
        func gestureRecognizer(_ a: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith b: UIGestureRecognizer) -> Bool {
            (a is UIPinchGestureRecognizer || a is UIRotationGestureRecognizer) && (b is UIPinchGestureRecognizer || b is UIRotationGestureRecognizer)
        }
    }
}
