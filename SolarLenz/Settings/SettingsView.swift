import SwiftUI

struct SettingsView: View {
    @Environment(Preferences.self) private var prefs
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        @Bindable var prefs = prefs
        NavigationStack {
            Form {
                Section("Words") {
                    Picker("Reading level", selection: $prefs.level) { ForEach(ReadingLevel.allCases) { Text($0.title).tag($0) } }
                    Picker("Distances", selection: $prefs.miles) { Text("Kilometres").tag(false); Text("Miles").tag(true) }
                }
                Section {
                    Toggle("Speak answers", isOn: $prefs.speaksAnswers)
                    Toggle("Keep listening after an answer", isOn: $prefs.followUp)
                } header: { Text("Talking") } footer: { Text("The microphone is only on after you tap Ask, while you hold an object, and for 8 seconds after an answer. Speech is turned into text on your phone and isn't kept.") }
                Section("Sound") {
                    slider("Background", "ambience", $prefs.ambienceVolume)
                    slider("Taps and actions", "effects", $prefs.effectsVolume)
                    slider("Voice", "voice", $prefs.narrationVolume)
                    Toggle("Vibration", isOn: $prefs.haptics)
                }
                Section("Hints") {
                    ForEach(["Drag to look around, pinch to zoom.", "Touch a world to choose it. Touch it again to open it.", "Hold any world or place, ask your question, then lift your finger.", "Say \u{201C}What can I say?\u{201D} for ideas."], id: \.self) { Text($0) }
                }
                Section("About") {
                    NavigationLink("Pictures, sounds and data") { CreditsView() }
                    LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
                    Text("SolarLenz has no account and sends nothing about you anywhere. Your progress stays on this phone.").font(.footnote).foregroundStyle(Theme.secondary)
                }
            }
            .onChange(of: prefs.ambienceVolume) { SoundStage.shared.volumeChanged() }
            .navigationTitle("Settings").toolbarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
        }
    }
    private func slider(_ title: String, _ id: String, _ value: Binding<Double>) -> some View {
        VStack(alignment: .leading) { Text(title); Slider(value: value, in: 0...1) { Text(title) }.accessibilityIdentifier(id) }
    }
}

/// Shows every credit exactly as the asset list gives it.
struct CreditsView: View {
    private let lines: [String] = MediaStore.shared.url("CREDITS.md").flatMap { try? String(contentsOf: $0, encoding: .utf8) }?.components(separatedBy: "\n") ?? []
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Theme.Space.m) {
                ForEach(lines.indices, id: \.self) { i in
                    let l = lines[i]
                    if l.hasPrefix("#") { SectionTitle(l.trimmingCharacters(in: CharacterSet(charactersIn: "# "))).padding(.top, Theme.Space.m) }
                    else if !l.trimmingCharacters(in: .whitespaces).isEmpty { Text((try? AttributedString(markdown: l.hasPrefix("- ") ? String(l.dropFirst(2)) : l)) ?? AttributedString(l)).font(.footnote).textSelection(.enabled) }
                }
            }
            .padding(Theme.Space.l)
        }
        .background(Theme.space).foregroundStyle(Theme.sunlight).tint(Theme.focus)
        .navigationTitle("Credits").toolbarTitleDisplayMode(.inline)
    }
}
