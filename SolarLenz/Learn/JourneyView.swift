import SwiftUI

/// The picture for one stop: a world, a place on it, a photograph, a spacecraft or a drawing.
struct JourneyStage: View {
    @Environment(Explorer.self) private var explorer
    let ref: String
    var flat = false

    /// The object that best pictures a record.
    static func object(for ref: String, in explorer: Explorer) -> SpaceObject? {
        switch explorer.index.record(ref) {
        case .object(let o)?: o
        case .feature(_, let o)?: o
        case .topic(let t)?: (t.related ?? []).lazy.compactMap(explorer.store.object).first ?? explorer.store.object("sun")
        case .mission(let m)?: (m.targets ?? []).lazy.compactMap(explorer.store.object).first
        case .person(let p)?: (p.related ?? []).lazy.compactMap(explorer.store.object).first
        default: nil
        }
    }

    var body: some View {
        Group {
            if ref == "moon-phases" { MoonPhases() }
            else if ref == "finding-your-way-around-the-sky", let c = explorer.store.constellations.first(where: { $0.id == "uma" }) { ConstellationDrawing(constellation: c) }
            else if case .mission(let m)? = explorer.index.record(ref), let url = MissionPage(mission: m).model { ModelStage(url: url) }
            else if let o = Self.object(for: ref, in: explorer) {
                if flat, o.radiusKm != nil, o.parent == "sun" { FlatOrbit(object: o) }
                else if let art = MediaStore.shared.visual(o.id)?.art, let image = MediaStore.shared.image(art, maxPixels: 1400), !isRoundWorld(o) {
                    Color.black.overlay { Image(uiImage: image).resizable().scaledToFill() }.clipped()
                        .overlay(alignment: .bottomLeading) { if let l = MediaStore.shared.label(o.id) { Text(l).font(.footnote).foregroundStyle(Theme.secondary).shadow(color: .black, radius: 3).padding(Theme.Space.m) } }
                        .accessibilityElement().accessibilityLabel("Picture of \(o.name)")
                } else {
                    WorldStage(object: o, showsPlaces: place != nil, place: place, fill: 0.7, onHold: { Talk.shared.beginHold(target: $0) }, onRelease: { Talk.shared.endHold() })
                }
            } else { Color.black }
        }
        .id(ref)
    }
    private var place: String? { if case .feature(let f, _)? = explorer.index.record(ref) { f.id } else { nil } }
    private func isRoundWorld(_ o: SpaceObject) -> Bool { [.planet, .moon, .dwarfPlanet, .star, .exoplanet].contains(o.kind) }
}

/// Where a world goes around the Sun, seen from above.
private struct FlatOrbit: View {
    @Environment(Explorer.self) private var explorer
    let object: SpaceObject
    var body: some View {
        Canvas { ctx, size in
            let jd = OrbitMath.julianDate(.now), all = (explorer.store.planets + [object]).compactMap { o in o.orbit.flatMap { OrbitMath.elements($0, at: jd) }.map { (o, $0) } }
            guard let mine = all.last?.1 else { return }
            // Room for the whole orbit, with distances evened out so that the inner planets still show.
            let far = pow(abs(mine.a) * (1 + min(mine.e, 0.98)), 0.5) * 1.15, k = min(size.width, size.height) / 2 / far, c = CGPoint(x: size.width / 2, y: size.height / 2)
            func screen(_ p: SIMD3<Double>) -> CGPoint { let r = (p.x * p.x + p.y * p.y).squareRoot(), q = r.squareRoot() / max(r, 1e-9) * k; return CGPoint(x: c.x + p.x * q, y: c.y - p.y * q) }
            for (o, el) in all where o.id == object.id || abs(el.a) < abs(mine.a) * 2.2 {
                var path = Path()
                path.addLines(OrbitMath.path(el, points: 220).map(screen))
                if el.e < 1 { path.closeSubpath() }
                let isMine = o.id == object.id
                ctx.stroke(path, with: .color(isMine ? object.palette.ink : object.palette.ink.opacity(0.4)), lineWidth: isMine ? 2.5 : 1)
                let p = screen(OrbitMath.position(el)), r: CGFloat = isMine ? 9 : 5
                ctx.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)), with: .color(Color(hex: o.color)))
                ctx.stroke(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)), with: .color(object.palette.ink), lineWidth: 1.5)
                ctx.draw(Text(o.name).font(.footnote.weight(isMine ? .bold : .medium)).foregroundStyle(object.palette.ink), at: CGPoint(x: p.x, y: p.y + r + 10))
            }
            ctx.fill(Path(ellipseIn: CGRect(x: c.x - 10, y: c.y - 10, width: 20, height: 20)), with: .color(Color(hex: "#FFC53D")))
            ctx.stroke(Path(ellipseIn: CGRect(x: c.x - 10, y: c.y - 10, width: 20, height: 20)), with: .color(object.palette.ink), lineWidth: 1.5)
        }
        .background(object.palette.field)
        .accessibilityElement().accessibilityLabel("The path of \(object.name) around the Sun, seen from above")
    }
}

/// Drag the Moon around Earth and watch its lit side.
struct MoonPhases: View {
    @State private var angle = 0.9
    static func name(_ a: Double) -> String {
        let names = ["New moon", "Waxing crescent", "First quarter", "Waxing gibbous", "Full moon", "Waning gibbous", "Last quarter", "Waning crescent"]
        let t = (a / (2 * .pi)).truncatingRemainder(dividingBy: 1)
        return names[Int((((t < 0 ? t + 1 : t) * 8).rounded())) % 8]
    }
    var body: some View {
        let ink = Color.white
        VStack(spacing: Theme.Space.m) {
            GeometryReader { g in
                let c = CGPoint(x: g.size.width / 2 + 10, y: g.size.height / 2), r = min(g.size.width / 2 - 50, g.size.height / 2 - 24)
                // Sunlight comes from the left, so the new moon sits on the left.
                let m = CGPoint(x: c.x - r * cos(angle), y: c.y + r * sin(angle))
                ZStack {
                    Canvas { ctx, _ in
                        ctx.stroke(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)), with: .color(ink.opacity(0.6)), lineWidth: 1.2)
                        for i in 0..<5 { let y = g.size.height * (0.14 + 0.18 * Double(i)); var p = Path(); p.move(to: CGPoint(x: 12, y: y)); p.addLine(to: CGPoint(x: 38, y: y)); p.move(to: CGPoint(x: 31, y: y - 5)); p.addLine(to: CGPoint(x: 38, y: y)); p.addLine(to: CGPoint(x: 31, y: y + 5)); ctx.stroke(p, with: .color(Color(hex: "#FFC53D")), lineWidth: 2) }
                        for (p, s, col) in [(c, 26.0, Color(hex: "#8CC2FF")), (m, 13.0, Color(hex: "#C9C9C6"))] {
                            let box = CGRect(x: p.x - s, y: p.y - s, width: s * 2, height: s * 2)
                            ctx.fill(Path(ellipseIn: box), with: .color(.black))
                            var lit = ctx
                            lit.clip(to: Path(CGRect(x: p.x - s, y: p.y - s, width: s, height: s * 2)))
                            lit.fill(Path(ellipseIn: box), with: .color(col))
                            ctx.stroke(Path(ellipseIn: box), with: .color(ink), lineWidth: 1.2)
                        }
                    }
                    Text("Sunlight").font(.footnote).position(x: 34, y: 14)
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { v in angle = atan2(v.location.y - c.y, c.x - v.location.x) })
            }
            HStack(spacing: Theme.Space.l) {
                PhaseDisc(angle: angle).frame(width: 84, height: 84)
                VStack(alignment: .leading) {
                    Text(Self.name(angle)).font(.headline)
                    Text("Drag the Moon to see how it looks from Earth's northern half.").font(.footnote)
                }
            }
            .padding(.horizontal, Theme.Space.l)
        }
        .foregroundStyle(ink)
        .padding(.top, 60).padding(.bottom, Theme.Space.m)
        .background(Color(hex: "#1F5FBF"))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Moon phases").accessibilityValue(Self.name(angle))
        .accessibilityAdjustableAction { angle += ($0 == .increment ? 1 : -1) * .pi / 4 }
    }
}

struct PhaseDisc: View {
    /// 0 is new, pi is full.
    let angle: Double
    var body: some View {
        Canvas { ctx, size in
            let r = min(size.width, size.height) / 2 - 1, c = CGPoint(x: size.width / 2, y: size.height / 2)
            var a = angle.truncatingRemainder(dividingBy: 2 * .pi)
            if a < 0 { a += 2 * .pi }
            let growing = a < .pi, k = cos(a) * (growing ? 1 : -1)
            ctx.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)), with: .color(Color(hex: "#2B2B30")))
            var p = Path()
            let steps = 40
            // The bright edge, then back along the line between day and night.
            for i in 0...steps { let t = -Double.pi / 2 + .pi * Double(i) / Double(steps); let q = CGPoint(x: c.x + r * cos(t) * (growing ? 1 : -1), y: c.y + r * sin(t)); if i == 0 { p.move(to: q) } else { p.addLine(to: q) } }
            for i in 0...steps { let t = .pi / 2 - .pi * Double(i) / Double(steps); p.addLine(to: CGPoint(x: c.x + r * cos(t) * k, y: c.y + r * sin(t))) }
            p.closeSubpath()
            ctx.fill(p, with: .color(Color(hex: "#F4EBDD")))
        }
        .accessibilityHidden(true)
    }
}

struct JourneyView: View {
    @Environment(Explorer.self) private var explorer
    @Environment(Talk.self) private var talk
    @Environment(Preferences.self) private var prefs
    @Environment(\.dismiss) private var dismiss
    let lesson: Lesson
    @State private var step = 0
    @State private var isNarrating = false
    @State private var isDone = false

    private var current: Lesson.Step { lesson.steps[step] }
    private var record: Record? { explorer.index.record(current.ref) }
    private var glow: Color { JourneyStage.object(for: current.ref, in: explorer)?.palette.glow ?? Theme.focus }

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                if isDone { finished } else {
                    JourneyStage(ref: current.ref, flat: current.view == "2d").ignoresSafeArea(edges: .top).transition(.opacity)
                }
                HStack {
                    Button("Close", systemImage: "xmark") { dismiss() }.labelStyle(.iconOnly).frame(width: 48, height: 48).floating(Circle()).accessibilityIdentifier("close")
                    Spacer()
                    Button(prefs.speaksAnswers ? "Narration on" : "Narration off", systemImage: prefs.speaksAnswers ? "speaker.wave.2.fill" : "speaker.slash.fill") {
                        prefs.speaksAnswers.toggle()
                        if prefs.speaksAnswers { narrate() } else { Speaker.shared.stop() }
                    }
                    .labelStyle(.iconOnly).frame(width: 48, height: 48).floating(Circle())
                    Button("Ask", systemImage: "mic.fill") { talk.ask() }.labelStyle(.iconOnly).frame(width: 48, height: 48).floating(Circle())
                }
                .padding(.horizontal, Theme.Space.l)
            }
            if !isDone { words }
        }
        .background(.black).foregroundStyle(Theme.sunlight).tint(glow)
        .animation(Theme.fade, value: step)
        .onAppear {
            talk.journeyControl = { intent in
                switch intent {
                case .next: move(1); return true
                case .back: if step > 0 { move(-1); return true }; return false
                case .stop: dismiss(); return true
                default: return false
                }
            }
            narrate()
        }
        .onDisappear { talk.journeyControl = nil; Speaker.shared.stop() }
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            HStack(spacing: 5) {
                ForEach(lesson.steps.indices, id: \.self) { i in Capsule().fill(i <= step ? glow : Theme.line).frame(height: 4) }
            }
            .accessibilityElement().accessibilityLabel("Stop \(step + 1) of \(lesson.steps.count)")
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.s) {
                    Text(record?.title ?? lesson.title).font(.heading).foregroundStyle(glow).accessibilityAddTraits(.isHeader)
                    Text(current.say).font(.title3)
                    if case .topic(let t)? = record, current.view != "2d" { Text(t.text[prefs.level]).font(.body).foregroundStyle(Theme.secondary).padding(.top, 4) }
                    else if case .mission(let m)? = record, let s = m.summary { Text(s).font(.body).foregroundStyle(Theme.secondary).padding(.top, 4) }
                    if RoomView.isSupported, current.view == "ar", let o = JourneyStage.object(for: current.ref, in: explorer) {
                        Button("Put it in your room", systemImage: "arkit") { explorer.select(o.id); explorer.cover = .room(.oneWorld) }.buttonStyle(.bordered).controlSize(.large)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 210)
            HStack(spacing: Theme.Space.m) {
                Button { move(-1) } label: { Text("Back").frame(maxWidth: .infinity) }.buttonStyle(.bordered).disabled(step == 0).accessibilityIdentifier("back")
                Button { move(1) } label: { Text(step == lesson.steps.count - 1 ? "Finish" : "Next").foregroundStyle(.black).frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent).accessibilityIdentifier("next")
            }
            .controlSize(.large).font(.headline)
        }
        .padding(Theme.Space.l)
    }

    private var finished: some View {
        VStack(spacing: Theme.Space.l) {
            Spacer()
            Image(systemName: "checkmark.circle.fill").font(.system(size: 64)).foregroundStyle(Theme.success)
            Text("You finished \(lesson.title)").font(.display).multilineTextAlignment(.center)
            Text("\(lesson.steps.count) stops explored.").foregroundStyle(Theme.secondary)
            if !(lesson.quiz ?? []).isEmpty {
                Button { explorer.cover = .quiz(lesson.id) } label: { Text("Try the quiz").foregroundStyle(.black).frame(maxWidth: 260) }.buttonStyle(.borderedProminent)
            }
            Button { dismiss() } label: { Text("Done").frame(maxWidth: 260) }.buttonStyle(.bordered)
            Spacer()
        }
        .controlSize(.large).padding(Theme.Space.xl).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func move(_ n: Int) {
        let next = step + n
        guard next >= 0 else { return }
        if next >= lesson.steps.count {
            Speaker.shared.stop()
            prefs.finish(lesson.id)
            SoundStage.shared.play(.complete)
            withAnimation(Theme.panel) { isDone = true }
            return
        }
        step = next
        if let o = JourneyStage.object(for: current.ref, in: explorer) { explorer.select(o.id); prefs.visit(o.id) }
        SoundStage.shared.play(.arrive)
        narrate()
    }
    private func narrate() {
        guard prefs.speaksAnswers, !UIAccessibility.isVoiceOverRunning else { return }
        let text = current.say
        Task { await Speaker.shared.say(text) }
    }
}

struct QuizView: View {
    @Environment(Explorer.self) private var explorer
    @Environment(\.dismiss) private var dismiss
    let about: String?
    @State private var questions: [QuizQuestion] = []
    @State private var i = 0
    @State private var tried: Set<Int> = []
    @State private var firstTry = 0

    private var isDone: Bool { i >= questions.count }

    static func pick(_ about: String?, store: ContentStore, level: ReadingLevel) -> [QuizQuestion] {
        if let l = store.lessons.first(where: { $0.id == about }) { return (l.quiz ?? []).compactMap { store.quiz[$0] } }
        let family = about.map { id in Set([id] + store.children(of: id).map(\.id)) } ?? []
        let near = store.quizList.filter { family.contains($0.about ?? "") }.shuffled()
        let rest = store.quizList.filter { !family.contains($0.about ?? "") }.shuffled().sorted { ($0.level == level.rawValue ? 0 : 1) < ($1.level == level.rawValue ? 0 : 1) }
        return Array((near + rest).prefix(5))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                if isDone && !questions.isEmpty { result } else if let q = questions.indices.contains(i) ? questions[i] : nil { ask(q) }
            }
            .background(.black).foregroundStyle(Theme.sunlight)
            .navigationTitle(isDone || questions.isEmpty ? "Quiz" : "Question \(i + 1) of \(questions.count)").toolbarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarLeading) { Button("Close", systemImage: "xmark") { dismiss() }.accessibilityIdentifier("close") } }
        }
        .onAppear { if questions.isEmpty { questions = Self.pick(about, store: explorer.store, level: explorer.prefs.level) } }
    }

    private func ask(_ q: QuizQuestion) -> some View {
        let solved = tried.contains(q.answer)
        return VStack(alignment: .leading, spacing: Theme.Space.l) {
            if let o = JourneyStage.object(for: q.about ?? "", in: explorer), solved { Portrait(object: o, size: 130).frame(maxWidth: .infinity) }
            Text(q.question).font(.title.weight(.semibold)).accessibilityAddTraits(.isHeader)
            ForEach(q.choices.indices, id: \.self) { n in
                let isRight = solved && n == q.answer, isWrong = tried.contains(n) && n != q.answer
                Button { choose(n, q) } label: {
                    HStack {
                        Text(q.choices[n]).font(.headline).multilineTextAlignment(.leading)
                        Spacer()
                        if isRight { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.success).accessibilityLabel("Right") }
                        if isWrong { Image(systemName: "xmark.circle").foregroundStyle(Theme.warning).accessibilityLabel("Not this one") }
                    }
                    .padding(Theme.Space.l).frame(minHeight: 60)
                    .background(Theme.raised, in: RoundedRectangle(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(isRight ? Theme.success : isWrong ? Theme.warning : Theme.line, lineWidth: isRight || isWrong ? 2 : 1))
                }
                .buttonStyle(.plain).disabled(solved || isWrong)
            }
            if solved {
                Text(q.explain ?? "That's right.").font(.title3)
                HStack(spacing: Theme.Space.m) {
                    if let a = q.about, explorer.index.record(a) != nil { Button { SoundStage.shared.play(.open); explorer.open(a) } label: { Text("Learn more").frame(maxWidth: .infinity) }.buttonStyle(.bordered) }
                    Button { i += 1; tried = [] } label: { Text(i == questions.count - 1 ? "Finish" : "Next").foregroundStyle(.black).frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent)
                }
                .controlSize(.large).font(.headline)
            } else if !tried.isEmpty { Text("Not quite. Have another go.").font(.title3).foregroundStyle(Theme.warning) }
        }
        .padding(Theme.Space.l)
        .animation(Theme.tap, value: tried)
    }
    private var result: some View {
        VStack(spacing: Theme.Space.l) {
            Text("\(firstTry) of \(questions.count) right first time").font(.display).multilineTextAlignment(.center)
            Text(firstTry == questions.count ? "You know this part of space well." : "Every one you missed is worth another look.").foregroundStyle(Theme.secondary)
            Button { questions = Self.pick(about, store: explorer.store, level: explorer.prefs.level); i = 0; firstTry = 0; tried = [] } label: { Text("Go again").foregroundStyle(.black).frame(maxWidth: 260) }.buttonStyle(.borderedProminent)
            Button { dismiss() } label: { Text("Done").frame(maxWidth: 260) }.buttonStyle(.bordered)
        }
        .controlSize(.large).padding(Theme.Space.xl).padding(.top, 80).frame(maxWidth: .infinity)
        .onAppear { SoundStage.shared.play(.complete) }
    }
    private func choose(_ n: Int, _ q: QuizQuestion) {
        if n == q.answer { if tried.isEmpty { firstTry += 1 }; SoundStage.shared.play(.correct) } else { SoundStage.shared.play(.wrong) }
        tried.insert(n)
        UIAccessibility.post(notification: .announcement, argument: n == q.answer ? "Right. \(q.explain ?? "")" : "Not quite. Have another go.")
    }
}
