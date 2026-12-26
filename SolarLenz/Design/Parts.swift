import SwiftUI

/// A flat portrait of any record, falling back to a plain disc in its own colour.
struct Portrait: View {
    let object: SpaceObject
    var size: CGFloat = 64
    var flat = false

    var body: some View {
        Group {
            if !flat, let path = MediaStore.shared.portraitPath(object.id), let image = MediaStore.shared.image(path, maxPixels: size * 3) {
                let isArt = path.hasPrefix("art/")
                Image(uiImage: image).resizable().aspectRatio(contentMode: isArt ? .fill : .fit)
                    .frame(width: size, height: size)
                    .clipShape(isArt ? AnyShape(Circle()) : AnyShape(Rectangle()))
            } else {
                Circle().fill(Color(hex: object.color)).frame(width: size * 0.86, height: size * 0.86).frame(width: size, height: size)
            }
        }
        .accessibilityHidden(true)
    }
}

/// A row for any record, used in search and in lists.
struct RecordRow: View {
    let record: Record
    var body: some View {
        HStack(spacing: Theme.Space.m) {
            icon.frame(width: 48, height: 48)
            VStack(alignment: .leading, spacing: 2) {
                Text(record.title).font(.headline).foregroundStyle(Theme.sunlight)
                Text(record.kindLabel).font(.footnote).foregroundStyle(Theme.secondary)
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: 56)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
    @ViewBuilder private var icon: some View {
        switch record {
        case .object(let o): Portrait(object: o, size: 48)
        case .feature(_, let o): Portrait(object: o, size: 40)
        case .mission(let m):
            if let image = MediaStore.shared.image("portraits/\(m.id).webp", maxPixels: 150) { Image(uiImage: image).resizable().scaledToFit().accessibilityHidden(true) } else { symbol("paperplane.fill") }
        case .topic: symbol("lightbulb.fill")
        case .person: symbol("person.fill")
        case .term: symbol("character.book.closed.fill")
        case .constellation: symbol("sparkles")
        case .event: symbol("calendar")
        }
    }
    private func symbol(_ name: String) -> some View {
        Image(systemName: name).font(.title3).foregroundStyle(Theme.sunlight).frame(width: 44, height: 44).background(Theme.raised, in: Circle()).accessibilityHidden(true)
    }
}

struct SectionTitle: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.heading).foregroundStyle(Theme.sunlight).accessibilityAddTraits(.isHeader) }
}

/// Glass that turns solid when someone has asked for less transparency.
struct Floating<S: Shape>: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast
    let shape: S
    func body(content: Content) -> some View {
        if solid || contrast == .increased {
            content.background(Theme.raised, in: shape).overlay(shape.stroke(Theme.line, lineWidth: 1))
        } else { content.glassEffect(.regular, in: shape) }
    }
}
extension View {
    func floating(_ shape: some Shape = Capsule()) -> some View { modifier(Floating(shape: shape)) }
    func card() -> some View { background(Theme.raised, in: RoundedRectangle(cornerRadius: Theme.cardRadius)) }
}

/// Wraps its children onto new lines when they don't fit, so large text is never cut off.
struct Flow: Layout {
    var spacing: CGFloat = 8
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(proposal.width ?? .infinity, subviews)
        return CGSize(width: proposal.width ?? rows.map(\.width).max() ?? 0, height: rows.last.map { $0.y + $0.height } ?? 0)
    }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for row in arrange(b.width, subviews) {
            var x = b.minX
            for (i, size) in row.items {
                subviews[i].place(at: CGPoint(x: x, y: b.minY + row.y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
        }
    }
    private struct Row { var items: [(Int, CGSize)] = []; var y: CGFloat = 0; var width: CGFloat = 0; var height: CGFloat = 0 }
    private func arrange(_ width: CGFloat, _ subviews: Subviews) -> [Row] {
        var rows = [Row()]
        for (i, v) in subviews.enumerated() {
            var size = v.sizeThatFits(.unspecified)
            if size.width > width { size = v.sizeThatFits(.init(width: width, height: nil)) }
            if !rows[rows.count - 1].items.isEmpty, rows[rows.count - 1].width + spacing + size.width > width {
                let last = rows[rows.count - 1]
                rows.append(Row(y: last.y + last.height + spacing))
            }
            let k = rows.count - 1
            rows[k].width += (rows[k].items.isEmpty ? 0 : spacing) + size.width
            rows[k].height = max(rows[k].height, size.height)
            rows[k].items.append((i, size))
        }
        return rows
    }
}

/// Reads text aloud and shows that it is doing so.
struct ListenButton: View {
    let text: String
    @State private var isPlaying = false
    var body: some View {
        Button {
            if isPlaying { Speaker.shared.stop() } else {
                isPlaying = true
                Task { await Speaker.shared.say(text); isPlaying = false }
            }
        } label: { Label(isPlaying ? "Stop" : "Listen", systemImage: isPlaying ? "stop.fill" : "speaker.wave.2.fill") }
        .onDisappear { if isPlaying { Speaker.shared.stop() } }
    }
}

struct SourcesView: View {
    @Environment(Explorer.self) private var explorer
    let ids: [String]
    var body: some View {
        let list = ids.compactMap { explorer.store.sources[$0] }
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: Theme.Space.s) {
                Text("Where the facts come from").font(.headline).foregroundStyle(Theme.sunlight).accessibilityAddTraits(.isHeader)
                ForEach(list) { s in
                    if let u = s.url.flatMap(URL.init) { Link(s.label, destination: u).font(.footnote).frame(minHeight: 32) } else { Text(s.label).font(.footnote) }
                }
            }
            .foregroundStyle(Theme.secondary)
            .tint(Theme.secondary)
        }
    }
}
