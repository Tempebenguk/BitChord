import BitChordCore
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct EqualizerView: View {
    @Environment(EqualizerStore.self) private var store
    @Environment(Player.self) private var player
    @State private var naming = false
    @State private var newName = ""
    @State private var importing = false
    @State private var confirmsReset = false

    var body: some View {
        List {
            graphSection
            preampSection
            filtersSection
            presetsSection
            savedSection
        }
        .navigationTitle("Equalizer")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Save preset", isPresented: $naming) {
            TextField("Name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Save") { saveNamed() }
        }
        .confirmationDialog("Reset the equalizer to flat?", isPresented: $confirmsReset, titleVisibility: .visible) {
            Button("Reset to flat", role: .destructive) { store.settings.preset = .flat }
        }
        .sheet(isPresented: $importing) {
            ImportPresetView()
        }
    }

    private var graphSection: some View {
        @Bindable var store = store
        return Section {
            Toggle("Equalizer", isOn: $store.settings.isEnabled)
            ResponseGraph(preset: store.preset, isEnabled: store.settings.isEnabled)
                .frame(height: 160)
                .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
        } footer: {
            if player.current != nil, !player.dspAttached {
                Text("This track is playing without the equalizer. Music videos and some streams can't be processed.")
            }
        }
    }

    private var preampSection: some View {
        @Bindable var store = store
        let label = decibels(store.preset.preamp)
        return Section("Preamp") {
            HStack {
                Slider(value: $store.settings.preset.preamp, in: -24...6, step: 0.1)
                    .accessibilityValue(Text(label))
                Text(label)
                    .font(.body.monospacedDigit())
                    .frame(width: 76, alignment: .trailing)
            }
            Button("Set automatically") { applyAutoPreamp() }
        }
    }

    private var filtersSection: some View {
        @Bindable var store = store
        let count = store.preset.bands.count
        return Section {
            ForEach($store.settings.preset.bands) { $band in
                NavigationLink {
                    BandEditor(band: $band)
                } label: {
                    BandSummary(band: band)
                }
            }
            .onDelete(perform: deleteBands)
            Button(action: addBand) {
                Label("Add filter", systemImage: "plus")
            }
            .disabled(count >= EQPreset.maxBands)
        } header: {
            Text("Filters \(count)/\(EQPreset.maxBands)")
        }
    }

    private var presetsSection: some View {
        Section {
            Menu {
                Button("Flat") { store.use(.flat) }
                ForEach(store.presets) { preset in
                    Button(preset.name) { store.use(preset) }
                }
            } label: {
                LabeledContent("Preset", value: store.preset.name)
            }
            Button("Save as preset") { startNaming() }
            Button("Import from Squiglink or AutoEQ") { importing = true }
            ShareLink(item: EQText.export(store.preset)) {
                Text("Export as text")
            }
            Button("Reset to flat", role: .destructive) { confirmsReset = true }
        } header: {
            Text("Presets")
        } footer: {
            Text("Squiglink, AutoEQ and Equalizer APO all use the same text: a Preamp line and one Filter line per band.")
        }
    }

    @ViewBuilder private var savedSection: some View {
        if !store.presets.isEmpty {
            Section("Saved") {
                ForEach(store.presets) { preset in
                    Button { store.use(preset) } label: {
                        SavedPresetRow(name: preset.name, isCurrent: isCurrent(preset))
                    }
                }
                .onDelete(perform: deletePresets)
            }
        }
    }

    private func isCurrent(_ preset: EQPreset) -> Bool {
        preset.id == store.preset.id || preset.name == store.preset.name
    }

    private func applyAutoPreamp() {
        store.settings.preset.preamp = store.preset.autoPreamp
    }

    private func addBand() {
        store.settings.preset.bands.append(EQBand(frequency: nextFrequency))
    }

    private func deleteBands(_ offsets: IndexSet) {
        store.settings.preset.bands.remove(atOffsets: offsets)
    }

    private func deletePresets(_ offsets: IndexSet) {
        store.presets.remove(atOffsets: offsets)
    }

    private func startNaming() {
        newName = store.preset.name == EQPreset.flat.name ? "" : store.preset.name
        naming = true
    }

    private func saveNamed() {
        let name = newName.trimmingCharacters(in: .whitespaces)
        if !name.isEmpty { store.saveCurrent(named: name) }
    }

    private var nextFrequency: Double {
        let used = Set(store.preset.bands.map { Int($0.frequency) })
        let candidates: [Int] = [1_000, 100, 3_000, 250, 6_000, 500, 10_000, 60, 2_000, 15_000]
        let free = candidates.first { !used.contains($0) } ?? 1_000
        return Double(free)
    }
}

private struct SavedPresetRow: View {
    let name: String
    let isCurrent: Bool

    var body: some View {
        HStack {
            Text(name).foregroundStyle(.primary)
            Spacer()
            if isCurrent {
                Image(systemName: "checkmark").foregroundStyle(.tint)
            }
        }
    }
}

private struct BandSummary: View {
    let band: EQBand

    var body: some View {
        HStack(spacing: 12) {
            Text(band.type.code)
                .font(.caption.weight(.bold).monospaced())
                .frame(width: 40, height: 26)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.08)))
            VStack(alignment: .leading, spacing: 2) {
                Text(hertz(band.frequency)).font(.bcTitle)
                Text(details).font(.bcBody).foregroundStyle(.secondary)
            }
            .opacity(band.isEnabled ? 1 : 0.5)
        }
        .accessibilityElement(children: .combine)
    }

    private var details: String {
        let q = "Q " + String(format: "%.2f", band.q)
        let parts = band.type.hasGain ? [decibels(band.gain), q] : [q]
        return (band.isEnabled ? parts : parts + [String(localized: "Off")]).joined(separator: " · ")
    }
}

private struct BandEditor: View {
    @Binding var band: EQBand

    var body: some View {
        Form {
            Section {
                Toggle("On", isOn: $band.isEnabled)
                Picker("Type", selection: $band.type) {
                    ForEach(FilterType.allCases, id: \.self) { type in
                        Text(type.label).tag(type)
                    }
                }
            }
            Section("Frequency") {
                LabeledContent("Frequency", value: hertz(band.frequency))
                Slider(value: logBinding($band.frequency, lower: 20, upper: 20_000), in: 0...1)
                    .accessibilityValue(Text(hertz(band.frequency)))
            }
            if band.type.hasGain {
                Section("Gain") {
                    LabeledContent("Gain", value: decibels(band.gain))
                    Slider(value: $band.gain, in: -15...15, step: 0.1)
                        .accessibilityValue(Text(decibels(band.gain)))
                }
            }
            Section("Q") {
                LabeledContent("Q", value: String(format: "%.2f", band.q))
                Slider(value: logBinding($band.q, lower: 0.1, upper: 10), in: 0...1)
                    .accessibilityValue(Text(String(format: "%.2f", band.q)))
            }
            Section {
                ResponseGraph(preset: EQPreset(name: "", preamp: 0, bands: [band]), isEnabled: band.isEnabled)
                    .frame(height: 120)
            }
        }
        .navigationTitle(band.type.label)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func logBinding(_ value: Binding<Double>, lower: Double, upper: Double) -> Binding<Double> {
        Binding(
            get: { log(value.wrappedValue / lower) / log(upper / lower) },
            set: { position in
                let raw = lower * pow(upper / lower, position)
                value.wrappedValue = raw >= 100 ? raw.rounded() : (raw * 100).rounded() / 100
            }
        )
    }
}

private struct ImportPresetView: View {
    @Environment(EqualizerStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var name = ""
    @State private var picksFile = false
    @State private var failed = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name, e.g. the IEM it's for", text: $name)
                }
                Section {
                    TextEditor(text: $text)
                        .font(.footnote.monospaced())
                        .frame(minHeight: 180)
                    Button("Paste") { text = UIPasteboard.general.string ?? text }
                    Button("Open a .txt file") { picksFile = true }
                } header: {
                    Text("Parametric EQ text")
                } footer: {
                    Text("On squig.link, open the equalizer, then copy or export the parametric EQ. AutoEQ's ParametricEQ.txt works the same way.")
                }
                if failed {
                    Section {
                        Label("No filters found in this text.", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(Color.brand)
                    }
                }
            }
            .navigationTitle("Import preset")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Import") {
                        let title = name.trimmingCharacters(in: .whitespaces)
                        if store.importText(text, name: title.isEmpty ? String(localized: "Imported") : title) {
                            dismiss()
                        } else {
                            failed = true
                        }
                    }
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .fileImporter(isPresented: $picksFile, allowedContentTypes: [.plainText, .text]) { result in
                guard case .success(let url) = result else { return }
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                if let contents = try? String(contentsOf: url, encoding: .utf8) {
                    text = contents
                    if name.isEmpty { name = url.deletingPathExtension().lastPathComponent }
                }
            }
        }
    }
}

struct ResponseGraph: View {
    let preset: EQPreset
    let isEnabled: Bool
    private static let range: Double = 15
    private static let frequencies: [Double] = (0...160).map { index in
        20 * pow(1000, Double(index) / 160)
    }

    var body: some View {
        let response = preset.response(at: Self.frequencies)
        let color: Color = isEnabled ? .brand : .secondary
        Canvas { context, size in
            Self.drawGrid(in: &context, size: size)
            context.stroke(Self.curve(response, size: size), with: .color(color), style: StrokeStyle(lineWidth: 2.5, lineJoin: .round))
        }
        .overlay(alignment: .bottom) {
            HStack {
                Text(verbatim: "20 Hz")
                Spacer()
                Text(verbatim: "1 kHz")
                Spacer()
                Text(verbatim: "20 kHz")
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
        .accessibilityElement()
        .accessibilityLabel("Frequency response")
    }

    private static func y(for db: Double, height: CGFloat) -> CGFloat {
        let clamped: Double = max(-range, min(range, db))
        let middle: CGFloat = height / 2
        return middle - CGFloat(clamped / range) * middle
    }

    private static func line(from start: CGPoint, to end: CGPoint) -> Path {
        var path = Path()
        path.move(to: start)
        path.addLine(to: end)
        return path
    }

    private static func drawGrid(in context: inout GraphicsContext, size: CGSize) {
        let levels: [Double] = [-12, -6, 0, 6, 12]
        for db in levels {
            let level = y(for: db, height: size.height)
            let opacity: Double = db == 0 ? 0.25 : 0.08
            context.stroke(line(from: CGPoint(x: 0, y: level), to: CGPoint(x: size.width, y: level)), with: .color(Color.primary.opacity(opacity)), lineWidth: 1)
        }
        let marks: [Double] = [100, 1_000, 10_000]
        for hz in marks {
            let x = CGFloat(log10(hz / 20) / 3) * size.width
            context.stroke(line(from: CGPoint(x: x, y: 0), to: CGPoint(x: x, y: size.height)), with: .color(Color.primary.opacity(0.08)), lineWidth: 1)
        }
    }

    private static func curve(_ response: [Double], size: CGSize) -> Path {
        var path = Path()
        let last = CGFloat(max(response.count - 1, 1))
        for (index, db) in response.enumerated() {
            let point = CGPoint(x: CGFloat(index) / last * size.width, y: y(for: db, height: size.height))
            if index == 0 {
                path.move(to: point)
            } else {
                path.addLine(to: point)
            }
        }
        return path
    }
}

extension FilterType {
    var code: String {
        switch self {
        case .peak: "PK"
        case .lowShelf: "LSC"
        case .highShelf: "HSC"
        case .lowPass: "LP"
        case .highPass: "HP"
        }
    }

    var label: LocalizedStringKey {
        switch self {
        case .peak: "Peak"
        case .lowShelf: "Low shelf"
        case .highShelf: "High shelf"
        case .lowPass: "Low pass"
        case .highPass: "High pass"
        }
    }
}

func decibels(_ value: Double) -> String {
    String(format: "%+.1f dB", value)
}

func hertz(_ value: Double) -> String {
    value >= 1_000 ? String(format: "%.3g kHz", value / 1_000) : "\(Int(value.rounded())) Hz"
}
