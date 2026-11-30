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
        @Bindable var store = store
        List {
            Section {
                Toggle("Equalizer", isOn: $store.settings.isEnabled)
                ResponseGraph(preset: store.preset, isEnabled: store.settings.isEnabled)
                    .frame(height: 160)
                    .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
            } footer: {
                if player.current != nil, !player.dspAttached {
                    Text("This track is playing without the equalizer. Music videos and some streams can't be processed.")
                }
            }

            Section("Preamp") {
                HStack {
                    Slider(value: $store.settings.preset.preamp, in: -24...6, step: 0.1)
                        .accessibilityValue(Text(decibels(store.preset.preamp)))
                    Text(decibels(store.preset.preamp))
                        .font(.body.monospacedDigit())
                        .frame(width: 76, alignment: .trailing)
                }
                Button("Set automatically") {
                    store.settings.preset.preamp = store.preset.autoPreamp
                }
            }

            Section {
                ForEach($store.settings.preset.bands) { $band in
                    NavigationLink {
                        BandEditor(band: $band)
                    } label: {
                        BandSummary(band: band)
                    }
                }
                .onDelete { store.settings.preset.bands.remove(atOffsets: $0) }
                Button {
                    store.settings.preset.bands.append(EQBand(frequency: nextFrequency))
                } label: {
                    Label("Add filter", systemImage: "plus")
                }
                .disabled(store.preset.bands.count >= EQPreset.maxBands)
            } header: {
                Text("Filters \(store.preset.bands.count)/\(EQPreset.maxBands)")
            }

            Section {
                Menu {
                    Button("Flat") { store.use(.flat) }
                    ForEach(store.presets) { preset in
                        Button(preset.name) { store.use(preset) }
                    }
                } label: {
                    LabeledContent("Preset", value: store.preset.name)
                }
                Button("Save as preset") {
                    newName = store.preset.name == EQPreset.flat.name ? "" : store.preset.name
                    naming = true
                }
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

            if !store.presets.isEmpty {
                Section("Saved") {
                    ForEach(store.presets) { preset in
                        Button { store.use(preset) } label: {
                            HStack {
                                Text(preset.name).foregroundStyle(.primary)
                                Spacer()
                                if preset.id == store.preset.id || preset.name == store.preset.name {
                                    Image(systemName: "checkmark").foregroundStyle(.tint)
                                }
                            }
                        }
                    }
                    .onDelete { store.presets.remove(atOffsets: $0) }
                }
            }
        }
        .navigationTitle("Equalizer")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Save preset", isPresented: $naming) {
            TextField("Name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                let name = newName.trimmingCharacters(in: .whitespaces)
                if !name.isEmpty { store.saveCurrent(named: name) }
            }
        }
        .confirmationDialog("Reset the equalizer to flat?", isPresented: $confirmsReset, titleVisibility: .visible) {
            Button("Reset to flat", role: .destructive) { store.settings.preset = .flat }
        }
        .sheet(isPresented: $importing) {
            ImportPresetView()
        }
    }

    private var nextFrequency: Double {
        let used = Set(store.preset.bands.map { Int($0.frequency) })
        return [1_000, 100, 3_000, 250, 6_000, 500, 10_000, 60, 2_000, 15_000].first { !used.contains($0) }.map(Double.init) ?? 1_000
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
    private static let range = 15.0
    private static let frequencies = (0...160).map { 20 * pow(1000, Double($0) / 160) }

    var body: some View {
        let response = preset.response(at: Self.frequencies)
        Canvas { context, size in
            let mid = size.height / 2
            for db in [-12.0, -6, 0, 6, 12] {
                let y = mid - CGFloat(db / Self.range) * mid
                context.stroke(
                    Path { $0.move(to: CGPoint(x: 0, y: y)); $0.addLine(to: CGPoint(x: size.width, y: y)) },
                    with: .color(.primary.opacity(db == 0 ? 0.25 : 0.08)),
                    lineWidth: 1
                )
            }
            for hz in [100.0, 1_000, 10_000] {
                let x = CGFloat(log10(hz / 20) / 3) * size.width
                context.stroke(
                    Path { $0.move(to: CGPoint(x: x, y: 0)); $0.addLine(to: CGPoint(x: x, y: size.height)) },
                    with: .color(.primary.opacity(0.08)),
                    lineWidth: 1
                )
            }
            var curve = Path()
            for (index, db) in response.enumerated() {
                let x = CGFloat(index) / CGFloat(response.count - 1) * size.width
                let y = mid - CGFloat(max(-Self.range, min(Self.range, db)) / Self.range) * mid
                if index == 0 {
                    curve.move(to: CGPoint(x: x, y: y))
                } else {
                    curve.addLine(to: CGPoint(x: x, y: y))
                }
            }
            context.stroke(curve, with: .color(isEnabled ? .brand : .secondary), style: StrokeStyle(lineWidth: 2.5, lineJoin: .round))
        }
        .overlay(alignment: .bottom) {
            HStack {
                Text("20 Hz")
                Spacer()
                Text("1 kHz")
                Spacer()
                Text("20 kHz")
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
        .accessibilityElement()
        .accessibilityLabel("Frequency response")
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
