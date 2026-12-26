import SwiftUI

struct SearchView: View {
    @Environment(Explorer.self) private var explorer
    @Environment(Talk.self) private var talk
    @Environment(Preferences.self) private var prefs
    @State private var text = ""
    @State private var hits: [SearchIndex.Hit] = []
    private let examples = ["How big is Jupiter?", "Which planet has the most moons?", "What is a black hole?", "How far is the Moon?"]

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Theme.Space.s) {
                if text.trimmingCharacters(in: .whitespaces).isEmpty {
                    if !prefs.recent.isEmpty {
                        HStack { SectionTitle("Recent"); Spacer(); Button("Clear") { prefs.clearRecent() }.frame(minHeight: 44) }
                        ForEach(prefs.recent.compactMap(explorer.index.record), id: \.id) { row($0) }
                    }
                    SectionTitle("Ask a question").padding(.top, prefs.recent.isEmpty ? 0 : Theme.Space.xl)
                    ForEach(examples, id: \.self) { q in
                        Button { talk.respondFromKeys(q) } label: { HStack { Image(systemName: "sparkle.magnifyingglass").foregroundStyle(Theme.focus); Text(q); Spacer() }.frame(minHeight: 48).contentShape(Rectangle()) }.buttonStyle(.plain)
                    }
                } else {
                    if text.contains(" ") {
                        Button { talk.respondFromKeys(text) } label: { Label("Ask: \(text)", systemImage: "text.bubble.fill").frame(maxWidth: .infinity, minHeight: 48, alignment: .leading) }.foregroundStyle(Theme.focus)
                    }
                    ForEach(hits, id: \.self) { row($0.record) }
                    if hits.isEmpty { Text("Nothing called \u{201C}\(text)\u{201D}. Try a planet, a star or a mission, or ask a whole question.").foregroundStyle(Theme.secondary).padding(.top, Theme.Space.l) }
                }
            }
            .padding(Theme.Space.l).padding(.bottom, 110)
        }
        .background(Theme.space).foregroundStyle(Theme.sunlight)
        .navigationTitle("Search")
        .searchable(text: $text, prompt: "Worlds, stars, missions, ideas")
        .autocorrectionDisabled()
        .onChange(of: text) { _, t in hits = explorer.index.search(t) }
        .onSubmit(of: .search) { if text.contains(" "), hits.first.map({ TextTools.normalize($0.record.title) != TextTools.normalize(text) }) ?? true { talk.respondFromKeys(text) } else if let h = hits.first { go(h.record) } }
    }
    private func row(_ r: Record) -> some View { Button { go(r) } label: { RecordRow(record: r) }.buttonStyle(.plain).accessibilityIdentifier("hit-\(r.id)") }
    private func go(_ r: Record) {
        prefs.remember(search: r.id)
        switch r {
        case .object, .topic, .mission, .person: explorer.open(r.id)
        case .feature(let f, let on): explorer.showPlace(f.id, on: on.id)
        case .constellation(let c): explorer.paths[.search, default: []].append(.sky(c.id))
        case .term, .event: talk.respondFromKeys("Tell me about \(r.title)")
        }
    }
}
