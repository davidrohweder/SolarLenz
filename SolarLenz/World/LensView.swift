import SwiftUI

/// The signature tool: a glass circle that shows what eyes can't.
struct LensView: View {
    @Environment(Explorer.self) private var explorer
    @Environment(Talk.self) private var talk
    @Environment(\.dismiss) private var dismiss
    let object: SpaceObject
    @State private var control = StageControl()
    @State private var centre: CGPoint?
    @State private var start: CGPoint?
    @State private var isWhole = false
    @State private var isGround = false
    private let radius: CGFloat = 100

    private var layers: [LensLayer] {
        LensLayer.allCases.filter { $0 == .interior ? !(object.layers ?? []).isEmpty : object.physical?.temperatureC != nil || object.physical?.temperatureK != nil }
    }
    private var hasGround: Bool { MediaStore.shared.visual(object.id)?.surfaceMap != nil }

    var body: some View {
        @Bindable var explorer = explorer
        GeometryReader { g in
            let middle = CGPoint(x: g.size.width / 2, y: g.size.height * 0.43), c = centre ?? middle
            let whole = isWhole || UIAccessibility.isVoiceOverRunning
            ZStack {
                WorldStage(object: object, control: control, layer: isGround || layers.isEmpty ? nil : explorer.lensLayer, lensCentre: whole ? nil : CGPoint(x: c.x, y: c.y + g.safeAreaInsets.top), lensRadius: radius, isGround: isGround, fill: 0.62, spins: false,
                           onHold: { talk.beginHold(target: $0) }, onRelease: { talk.endHold() })
                    .ignoresSafeArea()
                if !whole, !isGround, !layers.isEmpty {
                    Circle().strokeBorder(LinearGradient(colors: [.white.opacity(0.95), .white.opacity(0.35), .white.opacity(0.75)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 3)
                        .background(Circle().fill(.white.opacity(0.02)))
                        .shadow(color: object.palette.glow.opacity(0.5), radius: 10)
                        .frame(width: radius * 2, height: radius * 2)
                        .contentShape(Circle())
                        .position(c)
                        .gesture(DragGesture().onChanged { v in
                            let from = start ?? c
                            start = from
                            centre = CGPoint(x: min(max(from.x + v.translation.width, 30), g.size.width - 30), y: min(max(from.y + v.translation.height, 60), g.size.height - 200))
                        }.onEnded { _ in start = nil })
                        .accessibilityHidden(true)
                }
                VStack(spacing: Theme.Space.m) {
                    HStack {
                        Button("Close", systemImage: "xmark") { SoundStage.shared.play(.lensOff); dismiss() }.labelStyle(.iconOnly).frame(width: 48, height: 48).floating(Circle()).accessibilityIdentifier("close")
                        Spacer()
                        Text(object.name).font(.headline.width(.expanded)).shadow(color: .black, radius: 4)
                        Spacer()
                        Button("Ask", systemImage: "mic.fill") { talk.ask() }.labelStyle(.iconOnly).frame(width: 48, height: 48).floating(Circle())
                    }
                    Spacer()
                    Text(isGround ? "The ground, mapped by radar and infrared through the clouds" : control.legend.isEmpty ? "Drag the circle over \(object.nameInSentence)" : control.legend)
                        .font(.headline).multilineTextAlignment(.center).padding(.horizontal, Theme.Space.l).padding(.vertical, Theme.Space.m)
                        .background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: Theme.cardRadius))
                        .accessibilityAddTraits(.updatesFrequently)
                    Picker("Layer", selection: Binding(get: { isGround ? "ground" : explorer.lensLayer.rawValue }, set: { v in isGround = v == "ground"; if let l = LensLayer(rawValue: v) { explorer.lensLayer = l } })) {
                        ForEach(layers) { Text($0.title).tag($0.rawValue) }
                        if hasGround { Text("Ground").tag("ground") }
                    }
                    .pickerStyle(.segmented)
                    HStack(spacing: Theme.Space.s) {
                        Toggle(isOn: $isWhole.animation(Theme.tap)) { Text("Whole").fixedSize() }.toggleStyle(.button).buttonStyle(.bordered).disabled(isGround).accessibilityLabel("Show the whole world")
                        Spacer()
                        tool("arrow.left", "Turn left") { control.send(.turn(-0.5)) }
                        tool("arrow.right", "Turn right") { control.send(.turn(0.5)) }
                        tool("minus.magnifyingglass", "Zoom out") { control.send(.zoom(0.75)) }
                        tool("plus.magnifyingglass", "Zoom in") { control.send(.zoom(1.33)) }
                    }
                    .controlSize(.large)
                    Text("Colours of the layers are chosen to tell them apart.").font(.footnote).foregroundStyle(Theme.secondary)
                }
                .padding(Theme.Space.l)
            }
        }
        .background(.black)
        .foregroundStyle(Theme.sunlight)
        .tint(object.palette.glow)
        .onAppear { if !layers.contains(explorer.lensLayer), let l = layers.first { explorer.lensLayer = l } else if layers.isEmpty { isGround = hasGround } }
    }
    private func tool(_ symbol: String, _ label: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { Image(systemName: symbol).frame(width: 18, height: 24) }.buttonStyle(.bordered).accessibilityLabel(label)
    }
}
