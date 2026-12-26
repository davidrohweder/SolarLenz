import SwiftUI

struct LearnView: View {
    @Environment(Explorer.self) private var explorer
    @Environment(Preferences.self) private var prefs

    var body: some View {
        let worlds = explorer.store.planets + ["sun", "moon", "ceres", "pluto"].compactMap(explorer.store.object)
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.xxl) {
                if let t = Today.now(explorer.store) {
                    Button { if let id = t.link { explorer.open(id) } } label: {
                        VStack(alignment: .leading, spacing: Theme.Space.s) {
                            Text(t.when).font(.label)
                            Text(t.title).font(.heading)
                            Text(t.text).font(.body).multilineTextAlignment(.leading)
                        }
                        .foregroundStyle(Color(hex: "#241500"))
                        .frame(maxWidth: .infinity, alignment: .leading).padding(Theme.Space.xl)
                        .background(Color(hex: "#FFC53D"), in: RoundedRectangle(cornerRadius: Theme.cardRadius))
                    }
                    .buttonStyle(.plain)
                }
                VStack(alignment: .leading, spacing: Theme.Space.m) {
                    SectionTitle("Journeys")
                    ForEach(explorer.store.lessons) { l in JourneyRow(lesson: l) }
                }
                VStack(alignment: .leading, spacing: Theme.Space.m) {
                    SectionTitle("Quick quiz")
                    Text("Five questions from anywhere in space. No timer, and you can try again.").foregroundStyle(Theme.secondary)
                    Button("Start a quiz", systemImage: "questionmark.circle.fill") { explorer.cover = .quiz("") }.buttonStyle(.borderedProminent).foregroundStyle(.black).controlSize(.large)
                }
                VStack(alignment: .leading, spacing: Theme.Space.m) {
                    SectionTitle("Worlds you've visited")
                    Flow(spacing: 10) {
                        ForEach(worlds) { o in
                            let seen = prefs.visited.contains(o.id)
                            NavigationLink(value: Route.world(o.id)) {
                                Circle().fill(seen ? o.palette.field : .clear).overlay(Circle().stroke(seen ? .clear : Theme.line, lineWidth: 2)).frame(width: 34, height: 34).frame(width: 44, height: 44)
                            }
                            .accessibilityLabel(o.name).accessibilityValue(seen ? "Visited" : "Not visited yet")
                        }
                    }
                    let n = worlds.filter { prefs.visited.contains($0.id) }.count
                    Text("\(n) of \(worlds.count). \(prefs.finished.count) of \(explorer.store.lessons.count) journeys finished.").font(.subheadline).foregroundStyle(Theme.secondary)
                }
                VStack(alignment: .leading, spacing: Theme.Space.m) {
                    SectionTitle("How we learned it")
                    NavigationLink(value: Route.category("History")) { row("clock.fill", "From the Big Bang to today") }
                    NavigationLink(value: Route.category("Words")) { row("character.book.closed.fill", "Space words explained") }
                    NavigationLink(value: Route.category("Sky events")) { row("calendar", "Eclipses and meteor showers") }
                }
            }
            .padding(Theme.Space.l).padding(.bottom, 110)
        }
        .background(Theme.space).foregroundStyle(Theme.sunlight)
        .navigationTitle("Learn")
    }
    private func row(_ symbol: String, _ title: String) -> some View {
        HStack(spacing: Theme.Space.m) {
            Image(systemName: symbol).frame(width: 30)
            Text(title).font(.headline)
            Spacer()
            Image(systemName: "chevron.right").foregroundStyle(Theme.secondary)
        }
        .padding(Theme.Space.l).card()
    }
}

struct JourneyRow: View {
    @Environment(Explorer.self) private var explorer
    @Environment(Preferences.self) private var prefs
    let lesson: Lesson
    var body: some View {
        Button { explorer.cover = .journey(lesson.id); SoundStage.shared.play(.open) } label: {
            HStack(spacing: Theme.Space.m) {
                if let o = JourneyStage.object(for: lesson.steps.first?.ref ?? "", in: explorer) { Portrait(object: o, size: 60) }
                VStack(alignment: .leading, spacing: 3) {
                    Text(lesson.title).font(.headline)
                    if let g = lesson.goal { Text(g).font(.subheadline).foregroundStyle(Theme.secondary).multilineTextAlignment(.leading) }
                    Text("\(lesson.steps.count) stops, about \(lesson.minutes ?? 5) minutes").font(.footnote).foregroundStyle(Theme.secondary)
                }
                Spacer(minLength: 0)
                if prefs.finished.contains(lesson.id) { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.success).accessibilityLabel("Finished") }
            }
            .padding(Theme.Space.m).card()
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("journey-\(lesson.id)")
    }
}

/// One thing that is true today.
struct Today {
    var when: String, title: String, text: String, link: String?

    static func now(_ store: ContentStore, date: Date = .now, calendar: Calendar = .current) -> Today? {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        guard let year = c.year, let month = c.month, let day = c.day else { return nil }
        let monthDay = String(format: "%02d-%02d", month, day)
        if let e = store.timeline.first(where: { $0.date?.hasSuffix(monthDay) == true }), let y = e.year ?? e.date.flatMap({ Int($0.prefix(4)) }) {
            return Today(when: y == year ? "Today" : "On this day in \(y)", title: e.title, text: e.text ?? "", link: e.related?.first)
        }
        func days(to s: String) -> Int? {
            guard let d = try? Date(s, strategy: .iso8601.year().month().day()) else { return nil }
            var utc = Calendar(identifier: .gregorian)
            utc.timeZone = .gmt
            return utc.dateComponents([.day], from: utc.date(from: c)!, to: d).day
        }
        let coming = store.skyEvents.compactMap { e -> (Int, SkyEvent)? in
            guard let s = e.date ?? e.peak.map({ "\($0 < monthDay ? year + 1 : year)-\($0)" }), let n = days(to: s), n >= 0 else { return nil }
            return (n, e)
        }.min { $0.0 < $1.0 }
        if let (n, e) = coming, n <= 30 {
            return Today(when: n == 0 ? "Tonight" : n == 1 ? "Tomorrow" : "In \(n) days", title: e.title, text: ([e.text, e.where.map { "Where to see it: \($0)." }] as [String?]).compactMap { $0 }.joined(separator: " "), link: nil)
        }
        // Otherwise, where a planet is.
        let engine = AnswerEngine(store: store, index: Explorer.shared.index, miles: Preferences.shared.miles)
        let worlds = store.planets.filter { $0.id != "earth" }
        guard !worlds.isEmpty else { return nil }
        let o = worlds[(month * 31 + day) % worlds.count]
        guard let km = engine.separation(store.object("earth")!, o, at: date) else { return nil }
        return Today(when: "Right now", title: "\(o.name) is \(Say.distance(km: km, miles: Preferences.shared.miles)) away", text: "Its light left it \(Say.lightTime(km: km)) ago.", link: o.id)
    }
}

extension SkyEvent {
    var title: String {
        if let name { return name }
        let how = subtype.map { Say.sentence($0) + " " } ?? ""
        return switch type { case "solarEclipse": how + "solar eclipse"; case "lunarEclipse": how + "lunar eclipse"; case "meteorShower": "Meteor shower"; default: "Sky event" }
    }
}
