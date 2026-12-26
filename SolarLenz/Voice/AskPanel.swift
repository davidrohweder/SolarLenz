import SwiftUI

/// Always in the same place above the tabs: the microphone, and a question that works here.
struct AskBar: View {
    @Environment(Explorer.self) private var explorer
    @Environment(Talk.self) private var talk
    var body: some View {
        HStack(spacing: Theme.Space.s) {
            Button { talk.ask() } label: {
                HStack(spacing: Theme.Space.m) {
                    Image(systemName: "mic.fill").font(.headline)
                    Text(talk.suggestions.first.map { "Ask: \($0)" } ?? "Ask anything").font(.subheadline.weight(.medium)).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .frame(maxHeight: .infinity).contentShape(Rectangle())
            }
            .accessibilityLabel("Ask a question out loud").accessibilityIdentifier("ask")
            if explorer.canUndo { Button("Undo") { explorer.undo() }.font(.subheadline.weight(.semibold)).padding(.horizontal, 6).frame(maxHeight: .infinity) }
            Button { talk.type() } label: { Image(systemName: "keyboard").frame(width: 44).frame(maxHeight: .infinity).contentShape(Rectangle()) }
                .accessibilityLabel("Type a question").accessibilityIdentifier("type")
        }
        .buttonStyle(.plain).foregroundStyle(Theme.sunlight).padding(.horizontal, Theme.Space.l)
    }
}

/// The conversation, over the lower part of whatever is on screen.
struct AskPanel: View {
    @Environment(Explorer.self) private var explorer
    @Environment(Talk.self) private var talk
    @Environment(Preferences.self) private var prefs
    @State private var typed = ""
    @FocusState private var isTyping: Bool

    private var glow: Color {
        switch talk.target { case .object(let o)?: o.palette.glow; case .feature(_, let o)?: o.palette.glow; default: Theme.focus }
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            if talk.isOpen {
                LinearGradient(colors: [.black.opacity(0), .black.opacity(0.55)], startPoint: .top, endPoint: .bottom).ignoresSafeArea()
                    .contentShape(Rectangle()).onTapGesture { talk.close() }
                    .accessibilityHidden(true)
                panel.transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(Theme.panel, value: talk.isOpen)
        .onChange(of: talk.state) { _, s in if s == .typing { typed = ""; isTyping = true } else { isTyping = false } }
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            HStack {
                if let t = talk.target { Text("About \(t.title)").font(.label).foregroundStyle(glow) }
                Spacer()
                if explorer.canUndo { Button("Undo") { explorer.undo() }.font(.headline).frame(minHeight: 44) }
                Button("Close", systemImage: "xmark") { talk.close() }.labelStyle(.iconOnly).font(.headline).frame(width: 44, height: 44).accessibilityIdentifier("close-ask")
            }
            ViewThatFits(in: .vertical) {
                VStack(alignment: .leading, spacing: Theme.Space.l) { content }
                ScrollView { VStack(alignment: .leading, spacing: Theme.Space.l) { content } }
            }
            .frame(maxHeight: 420, alignment: .top)
        }
        .foregroundStyle(Theme.sunlight).tint(glow)
        .padding(.horizontal, Theme.Space.xl).padding(.top, Theme.Space.m).padding(.bottom, Theme.Space.l)
        .frame(maxWidth: 620, alignment: .leading)
        .background(UnevenRoundedRectangle(topLeadingRadius: 30, topTrailingRadius: 30).fill(.black).ignoresSafeArea())
        .overlay(alignment: .top) { UnevenRoundedRectangle(topLeadingRadius: 30, topTrailingRadius: 30).stroke(Theme.line, lineWidth: 1).ignoresSafeArea() }
    }

    @ViewBuilder private var content: some View {
        switch talk.state {
        case .ready: EmptyView()
        case .listening:
            Text(talk.heard.isEmpty ? (talk.isPreparing ? "Getting ready" : "I'm listening") : talk.heard).font(.title2.weight(.semibold)).foregroundStyle(talk.heard.isEmpty ? Theme.secondary : Theme.sunlight).accessibilityAddTraits(.updatesFrequently)
            Ribbon(level: talk.level, color: glow).frame(height: 64)
            if talk.heard.isEmpty { suggestions }
            Button { talk.ask() } label: { Label("Done talking", systemImage: "stop.fill").frame(maxWidth: .infinity) }.buttonStyle(.bordered).controlSize(.large)
        case .thinking:
            Text(talk.question).font(.title2.weight(.semibold))
            Ribbon(level: 0.12, color: glow).frame(height: 40)
            Text("Looking it up").foregroundStyle(Theme.secondary)
        case .answering, .followUp: answer
        case .choosing(let ids):
            heard
            Text("Did you mean").font(.title2.weight(.semibold))
            ForEach(ids, id: \.self) { id in
                if let r = explorer.index.record(id) { Button { talk.choose(id) } label: { RecordRow(record: r).padding(.horizontal, Theme.Space.m).card() }.buttonStyle(.plain) }
            }
            again
        case .notUnderstood:
            Text("I heard: \u{201C}\(talk.question)\u{201D}").font(.title3).foregroundStyle(Theme.secondary)
            Text("I didn't get that.").font(.title2.weight(.semibold))
            suggestions
            again
        case .tooQuiet:
            Text("I can't hear you over the noise.").font(.title2.weight(.semibold))
            Text("Move closer, or type it.")
            again
        case .noWords:
            Text("I didn't hear anything.").font(.title2.weight(.semibold))
            suggestions
            again
        case .refused:
            Text("The microphone is off for SolarLenz.").font(.title2.weight(.semibold))
            Text("You can type instead, or turn it on in Settings.").foregroundStyle(Theme.secondary)
            keyboard
            Button("Open Settings") { if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) } }.buttonStyle(.bordered).controlSize(.large)
        case .typing:
            keyboard
            suggestions
        case .help:
            Text("Things you can say").font(.title2.weight(.semibold))
            ForEach(helpLines, id: \.0) { title, example in
                Button { talk.respondFromKeys(example) } label: {
                    VStack(alignment: .leading, spacing: 1) { Text(title).font(.footnote).foregroundStyle(Theme.secondary); Text("\u{201C}\(example)\u{201D}").font(.headline) }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            again
        }
    }

    private var helpLines: [(String, String)] {
        let n = explorer.selected?.nameInSentence ?? "Saturn"
        return [("Ask about anything", talk.suggestions.first ?? "How big is Saturn?"), ("Go somewhere", "Take me to Saturn"), ("Look inside", "Look inside \(n)"), ("Compare", "Compare Mars with Earth"), ("Change the view", "Show the Milky Way"), ("Travel in time", "Go to 20 July 1969"), ("Learn", "Start a quiz")]
    }

    @ViewBuilder private var heard: some View {
        if !talk.question.isEmpty { Text(talk.question).font(.headline).foregroundStyle(Theme.secondary) }
    }

    @ViewBuilder private var answer: some View {
        heard
        if let a = talk.action { Label(a, systemImage: "checkmark").font(.title3.weight(.semibold)).foregroundStyle(glow) }
        if let a = talk.answer {
            Text(a.text).font(.title3).lineSpacing(4).textSelection(.enabled).accessibilityIdentifier("answer")
            let from = explorer.store.sourceLabels(a.sources)
            if let first = from.first { Text("From \(first)").font(.footnote).foregroundStyle(Theme.secondary) }
            Flow {
                if let id = a.about.first(where: { explorer.store[$0] != nil }) {
                    if explorer.store.object(id) != nil, !isShowing(id) { Button("Show me") { talk.close(); explorer.undoable { if case .room? = explorer.cover { explorer.select(id) } else { explorer.fly(to: id) } } } }
                    Button("Read more") { talk.close(); explorer.open(id) }
                }
                Button("Tell me more") { talk.respondFromKeys("Tell me more") }
            }
            .buttonStyle(.bordered).controlSize(.large)
        }
        if talk.state == .followUp {
            Ribbon(level: talk.level * 0.6, color: glow).frame(height: 28)
            Button { talk.close() } label: { Text("Ask another, or tap to finish").frame(maxWidth: .infinity) }.buttonStyle(.bordered).controlSize(.large)
        } else if talk.answer != nil {
            HStack { micButton("Ask another"); typeButton }
        }
    }
    private func isShowing(_ id: String) -> Bool { explorer.selection == id && explorer.tab == .explore && explorer.cover == nil && (explorer.paths[.explore] ?? []).isEmpty }

    private var suggestions: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(talk.suggestions, id: \.self) { s in
                Button { talk.respondFromKeys(s) } label: { Text(s).font(.headline).foregroundStyle(glow).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle()) }.buttonStyle(.plain)
            }
        }
    }
    private var again: some View { HStack { micButton("Try again"); typeButton } }
    private func micButton(_ t: String) -> some View { Button { talk.ask() } label: { Label(t, systemImage: "mic.fill").foregroundStyle(.black).frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent).controlSize(.large) }
    private var typeButton: some View { Button { talk.type() } label: { Label("Type it", systemImage: "keyboard").frame(maxWidth: .infinity) }.buttonStyle(.bordered).controlSize(.large) }
    private var keyboard: some View {
        HStack {
            TextField("Ask anything about space", text: $typed).focused($isTyping).font(.title3).submitLabel(.search).onSubmit(send).accessibilityIdentifier("question")
            Button("Ask", systemImage: "arrow.up.circle.fill", action: send).labelStyle(.iconOnly).font(.title).frame(width: 44, height: 44).disabled(typed.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .padding(.leading, Theme.Space.l).frame(minHeight: 54).background(Theme.raised, in: Capsule())
    }
    private func send() {
        let q = typed.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty { talk.respondFromKeys(q) }
    }
}

/// Light that moves with the voice.
struct Ribbon: View {
    @Environment(\.accessibilityReduceMotion) private var still
    let level: Float
    let color: Color
    var body: some View {
        TimelineView(.animation(paused: still)) { time in
            Canvas { ctx, size in
                let t = still ? 0 : time.date.timeIntervalSinceReferenceDate, loud = CGFloat(0.10 + level * 0.9)
                for (i, shade) in [0.35, 0.6, 1.0].enumerated() {
                    var p = Path()
                    for x in stride(from: 0, through: size.width, by: 3) {
                        let u = x / size.width, swell = sin(u * .pi)
                        let y = size.height / 2 + sin(u * (7 + CGFloat(i) * 2.2) + CGFloat(t) * (2.6 + CGFloat(i) * 0.8)) * swell * size.height * 0.46 * loud * (1 - CGFloat(i) * 0.2)
                        if x == 0 { p.move(to: CGPoint(x: x, y: y)) } else { p.addLine(to: CGPoint(x: x, y: y)) }
                    }
                    ctx.stroke(p, with: .color(color.opacity(shade)), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                }
            }
        }
        .accessibilityHidden(true)
    }
}
