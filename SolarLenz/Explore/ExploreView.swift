import SwiftUI

struct ExploreView: View {
    @Environment(Explorer.self) private var explorer
    @Environment(Talk.self) private var talk
    @Environment(Preferences.self) private var prefs
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showsHint = false

    var body: some View {
        @Bindable var explorer = explorer
        @Bindable var prefs = prefs
        ZStack {
            Theme.space.ignoresSafeArea()
            if explorer.mode == .flat {
                FlatMapView().transition(.opacity)
            } else {
                GeometryReader { g in
                    SpaceMapView(explorer: explorer, talk: talk, top: g.safeAreaInsets.top + 4, bottom: g.safeAreaInsets.bottom + 130,
                                 isActive: explorer.tab == .explore && explorer.cover == nil && explorer.path(.explore).wrappedValue.isEmpty)
                    .ignoresSafeArea()
                }
                .transition(.opacity)
                VStack(alignment: .leading, spacing: Theme.Space.s) {
                    HStack(alignment: .top) {
                        ScaleCaption()
                        Spacer()
                        ScaleControl()
                    }
                    Spacer()
                    if let o = explorer.selected { SelectionCard(object: o) }
                }
                .padding(.horizontal, Theme.Space.l)
                .padding(.top, Theme.Space.s)
                .padding(.bottom, Theme.Space.s)
            }
            if !prefs.hasChosenLevel { LevelQuestion { showsHint = true }.transition(.opacity) }
            if showsHint {
                Text("Drag to look around. Touch a world to choose it, or hold it and ask a question.")
                    .font(.body).multilineTextAlignment(.center).padding(Theme.Space.l).floating(RoundedRectangle(cornerRadius: Theme.cardRadius))
                    .padding(Theme.Space.xl)
                    .task { try? await Task.sleep(for: .seconds(6)); withAnimation(Theme.fade) { showsHint = false } }
                    .onTapGesture { withAnimation(Theme.fade) { showsHint = false } }
                    .transition(.opacity)
            }
        }
        .animation(Theme.fade, value: explorer.mode)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button { explorer.showsTime = true } label: {
                    Text(explorer.isLive ? "Today" : explorer.date.formatted(.dateTime.day().month(.abbreviated).year())).font(.label).monospacedDigit()
                }
                .accessibilityLabel("Date: \(explorer.date.formatted(date: .long, time: .omitted))")
                .accessibilityHint("Opens time travel")
            }
            ToolbarItem(placement: .principal) {
                Picker("View", selection: Binding(get: { explorer.mode }, set: { explorer.show($0) })) {
                    Text("2D").tag(ViewMode.flat)
                    Text("3D").tag(ViewMode.space)
                    if RoomView.isSupported { Text("AR").tag(ViewMode.room) }
                }
                .pickerStyle(.segmented)
                .frame(width: 168)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Toggle("Names", isOn: $prefs.showsLabels)
                    Toggle("Orbits", isOn: $prefs.showsOrbits)
                    Toggle("True sizes", isOn: $prefs.trueSizes)
                    Divider()
                    Button("Settings", systemImage: "gearshape") { explorer.showsSettings = true }
                } label: { Label("Map options", systemImage: "ellipsis") }
            }
        }
        .toolbarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .sheet(isPresented: $explorer.showsTime) { TimeSheet().environment(explorer).presentationDetents([.height(330), .large]).presentationBackgroundInteraction(.enabled(upThrough: .height(330))).preferredColorScheme(.dark) }
    }
}

/// Says which step this is, how wide it is, and what has been changed to make it fit.
private struct ScaleCaption: View {
    @Environment(Explorer.self) private var explorer
    @Environment(Preferences.self) private var prefs
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(explorer.scale.title).font(.headline.width(.expanded)).foregroundStyle(Theme.sunlight)
            Text(explorer.scale.width).font(.footnote).foregroundStyle(Theme.secondary)
            Text(note).font(.footnote).foregroundStyle(Theme.secondary)
        }
        .shadow(color: .black, radius: 4)
        .frame(maxWidth: 230, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
    private var note: String {
        explorer.scale.rawValue < 2 ? (prefs.trueSizes ? "True sizes, distances squeezed" : "Sizes enlarged, distances squeezed") : explorer.scale == .galaxy ? "Sizes enlarged" : "Sizes enlarged, distances squeezed"
    }
}

private struct ScaleControl: View {
    @Environment(Explorer.self) private var explorer
    var body: some View {
        VStack(spacing: 0) {
            button("plus.magnifyingglass", "Closer: \(neighbour(-1)?.title ?? "")", -1)
            VStack(spacing: 5) {
                ForEach(ScaleStep.allCases.reversed()) { s in
                    Capsule().fill(s == explorer.scale ? Theme.focus : Theme.secondary.opacity(0.6)).frame(width: s == explorer.scale ? 18 : 10, height: 3)
                }
            }
            .rotationEffect(.degrees(180))
            .padding(.vertical, 2)
            .accessibilityHidden(true)
            button("minus.magnifyingglass", "Farther out: \(neighbour(1)?.title ?? "")", 1)
        }
        .floating(Capsule())
    }
    private func neighbour(_ n: Int) -> ScaleStep? { ScaleStep(rawValue: explorer.scale.rawValue + n) }
    private func button(_ symbol: String, _ label: String, _ n: Int) -> some View {
        Button { if let s = neighbour(n) { explorer.setScale(s) } } label: {
            Image(systemName: symbol).font(.body.weight(.semibold)).frame(width: 48, height: 48).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Theme.sunlight.opacity(neighbour(n) == nil ? 0.3 : 1))
        .disabled(neighbour(n) == nil)
        .accessibilityLabel(label)
        .accessibilityIdentifier(n > 0 ? "scale-out" : "scale-in")
    }
}

struct SelectionCard: View {
    @Environment(Explorer.self) private var explorer
    let object: SpaceObject
    var body: some View {
        HStack(spacing: Theme.Space.m) {
            Portrait(object: object, size: 52)
            VStack(alignment: .leading, spacing: 2) {
                Text(object.name).font(.headline.width(.expanded)).foregroundStyle(object.palette.glow)
                Text(object.tagline).font(.subheadline).foregroundStyle(Theme.sunlight).lineLimit(3)
            }
            Spacer(minLength: 0)
            Button("Open") { SoundStage.shared.play(.open); explorer.open(object.id) }
                .buttonStyle(.borderedProminent).tint(object.palette.field).foregroundStyle(object.palette.ink)
                .controlSize(.large)
                .accessibilityLabel("Open \(object.name)")
                .accessibilityIdentifier("open-selection")
        }
        .padding(Theme.Space.m)
        .background(Theme.raised.opacity(0.94), in: RoundedRectangle(cornerRadius: Theme.cardRadius))
        .contentShape(Rectangle())
        .onTapGesture { explorer.fly(to: object.id) }
        .accessibilityElement(children: .contain)
        .id(object.id)
        .transition(.opacity)
        .animation(Theme.panel, value: object.id)
    }
}

/// The one question at first launch.
private struct LevelQuestion: View {
    @Environment(Preferences.self) private var prefs
    let done: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            Text("How should SolarLenz explain things?").font(.heading)
            ForEach(ReadingLevel.allCases) { level in
                Button {
                    prefs.level = level
                    withAnimation(Theme.panel) { prefs.hasChosenLevel = true }
                    done()
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(level.title).font(.headline)
                        Text(["Short and friendly, good for age 8", "Clear, for anyone curious", "With numbers and terms"][ReadingLevel.allCases.firstIndex(of: level)!]).font(.subheadline).foregroundStyle(Theme.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).padding(Theme.Space.m)
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.line))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("level-\(level.rawValue)")
            }
            Text("You can change this at any time.").font(.footnote).foregroundStyle(Theme.secondary)
        }
        .foregroundStyle(Theme.sunlight)
        .padding(Theme.Space.xl)
        .background(Theme.raised, in: RoundedRectangle(cornerRadius: 28))
        .padding(Theme.Space.l)
        .frame(maxWidth: 480)
    }
}

struct TimeSheet: View {
    @Environment(Explorer.self) private var explorer
    private let range = Calendar(identifier: .gregorian).date(from: .init(year: 1800))!...Calendar(identifier: .gregorian).date(from: .init(year: 2050))!
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Theme.Space.l) {
                    DatePicker("Date", selection: Binding(get: { min(max(explorer.date, range.lowerBound), range.upperBound) }, set: { explorer.setDate($0) }), in: range, displayedComponents: .date)
                        .font(.headline)
                    HStack(spacing: Theme.Space.m) {
                        control("backward.fill", "Slower") { explorer.changeSpeed(-1) }
                        control(explorer.rate == 0 ? "play.fill" : "pause.fill", explorer.rate == 0 ? "Play" : "Pause") { explorer.rate == 0 ? explorer.play() : explorer.pause() }
                        control("forward.fill", "Faster") { explorer.changeSpeed(1) }
                    }
                    Text(explorer.isLive ? "The planets are where they are right now." : Say.sentence(explorer.speedText)).font(.subheadline).foregroundStyle(Theme.secondary)
                    Button("Back to today") { explorer.goLive() }.buttonStyle(.bordered).controlSize(.large).disabled(explorer.isLive)
                }
                .padding(Theme.Space.l)
            }
            .navigationTitle("Time")
            .toolbarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { explorer.showsTime = false } } }
        }
        .tint(Theme.sunlight)
    }
    private func control(_ symbol: String, _ label: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { Image(systemName: symbol).font(.title3).frame(maxWidth: .infinity, minHeight: 44) }.buttonStyle(.bordered).accessibilityLabel(label)
    }
}
