import BitChordCore
import SwiftUI

struct ParameterSlider: View {
    let title: LocalizedStringKey
    @Binding var value: Double
    let range: ClosedRange<Double>
    var logarithmic = false
    let format: (Double) -> String

    var body: some View {
        let text = format(value)
        VStack(alignment: .leading, spacing: 4) {
            LabeledContent(title, value: text)
            Slider(value: position, in: 0...1)
                .accessibilityLabel(Text(title))
                .accessibilityValue(Text(text))
        }
    }

    private var position: Binding<Double> {
        let lower = range.lowerBound, upper = range.upperBound
        let isLog = logarithmic && lower > 0
        return Binding(
            get: {
                let clamped = min(max(value, lower), upper)
                return isLog ? log(clamped / lower) / log(upper / lower) : (clamped - lower) / (upper - lower)
            },
            set: { position in
                if isLog {
                    let raw = lower * pow(upper / lower, position)
                    let scale = pow(10, 2 - floor(log10(raw)))
                    value = (raw * scale).rounded() / scale
                } else {
                    let step = (upper - lower) / 100
                    value = lower + ((upper - lower) * position / step).rounded() * step
                }
            }
        )
    }
}

extension AmpModel {
    var displayName: String {
        switch self {
        case .off: String(localized: "Off")
        case .clean: String(localized: "Clean (solid state)")
        case .classA: String(localized: "Class A")
        case .classAB: String(localized: "Class AB")
        case .tubeSET: String(localized: "Tube, single-ended triode")
        case .tubePushPull: String(localized: "Tube, push-pull")
        case .transformer: String(localized: "Output transformer")
        }
    }

    var title: LocalizedStringKey {
        switch self {
        case .off: "Off"
        case .clean: "Clean (solid state)"
        case .classA: "Class A"
        case .classAB: "Class AB"
        case .tubeSET: "Tube, single-ended triode"
        case .tubePushPull: "Tube, push-pull"
        case .transformer: "Output transformer"
        }
    }

    var summary: LocalizedStringKey {
        switch self {
        case .off: "The signal passes untouched."
        case .clean: "Neutral. Only rounds off peaks when pushed hard."
        case .classA: "Warm, with a soft second harmonic."
        case .classAB: "Almost clean: a hint of crossover grit at low levels, odd harmonics when pushed."
        case .tubeSET: "The most coloured: a strong second harmonic and gentle compression."
        case .tubePushPull: "Cleaner than single-ended, with a third harmonic."
        case .transformer: "Thicker bass that saturates first."
        }
    }
}

struct AmpView: View {
    @Environment(EqualizerStore.self) private var store

    var body: some View {
        List {
            AmpModelSection()
            if store.settings.amp.model != .off {
                AmpControlsSection()
            }
        }
        .navigationTitle("Amp")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct AmpModelSection: View {
    @Environment(EqualizerStore.self) private var store

    var body: some View {
        Section {
            ForEach(AmpModel.allCases, id: \.self) { model in
                Button { store.settings.amp.model = model } label: {
                    AmpModelRow(model: model, isSelected: store.settings.amp.model == model)
                }
                .buttonStyle(.plain)
            }
        } header: {
            Text("Model")
        } footer: {
            Text("Each model imitates how that kind of amplifier shapes sound. Quiet passages keep their level; only louder ones are shaped.")
        }
    }
}

private struct AmpModelRow: View {
    let model: AmpModel
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(model.title).font(.bcTitle)
                Text(model.summary).font(.bcBody).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if isSelected {
                Image(systemName: "checkmark")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.tint)
            }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct AmpControlsSection: View {
    @Environment(EqualizerStore.self) private var store

    var body: some View {
        @Bindable var store = store
        return Section("Character") {
            ParameterSlider(title: "Drive", value: $store.settings.amp.drive, range: 0...1) { percent($0) }
            ParameterSlider(title: "Mix", value: $store.settings.amp.mix, range: 0...1) { percent($0) }
            ParameterSlider(title: "Output", value: $store.settings.amp.output, range: -12...6) { decibels($0) }
        }
    }
}

struct DynamicsView: View {
    var body: some View {
        List {
            LoudnessSection()
            CompressorSection()
            BassBoostSection()
        }
        .navigationTitle("Dynamics")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct LoudnessSection: View {
    @Environment(EqualizerStore.self) private var store

    var body: some View {
        @Bindable var store = store
        return Section {
            Toggle("Normalize loudness", isOn: $store.settings.normalizesLoudness)
        } header: {
            Text("Loudness")
        } footer: {
            Text("Uses YouTube's own loudness figure for each song, as the Android app does: loud songs come down, quiet ones come up by at most 3 dB.")
        }
    }
}

private struct CompressorSection: View {
    @Environment(EqualizerStore.self) private var store

    var body: some View {
        @Bindable var store = store
        let isOn = store.settings.compressor.isEnabled
        return Section {
            Toggle("Compressor", isOn: $store.settings.compressor.isEnabled)
            if isOn {
                Toggle("Multiband (3 bands)", isOn: $store.settings.compressor.isMultiband)
                ParameterSlider(title: "Threshold", value: $store.settings.compressor.threshold, range: -60...0) { decibels($0) }
                ParameterSlider(title: "Ratio", value: $store.settings.compressor.ratio, range: 1...20, logarithmic: true) { ratio($0) }
                ParameterSlider(title: "Attack", value: $store.settings.compressor.attack, range: 0.1...100, logarithmic: true) { milliseconds($0) }
                ParameterSlider(title: "Release", value: $store.settings.compressor.release, range: 10...1_000, logarithmic: true) { milliseconds($0) }
                ParameterSlider(title: "Knee", value: $store.settings.compressor.knee, range: 0...12) { decibels($0) }
                ParameterSlider(title: "Makeup gain", value: $store.settings.compressor.makeup, range: 0...24) { decibels($0) }
            }
        } header: {
            Text("Compressor")
        } footer: {
            Text("Multiband splits the sound at 200 Hz and 3 kHz and compresses bass, mids and treble separately.")
        }
    }
}

private struct BassBoostSection: View {
    @Environment(EqualizerStore.self) private var store

    var body: some View {
        @Bindable var store = store
        let isOn = store.settings.bassBoost.isEnabled
        return Section {
            Toggle("Dynamic bass boost", isOn: $store.settings.bassBoost.isEnabled)
            if isOn {
                ParameterSlider(title: "Amount", value: $store.settings.bassBoost.amount, range: 0...12) { decibels($0) }
                ParameterSlider(title: "Frequency", value: $store.settings.bassBoost.frequency, range: 40...200, logarithmic: true) { hertz($0) }
            }
        } header: {
            Text("Bass boost")
        } footer: {
            Text("Full boost on quiet passages and less as the music gets louder, so the bass never overloads.")
        }
    }
}

func percent(_ value: Double) -> String {
    "\(Int((value * 100).rounded()))%"
}

func ratio(_ value: Double) -> String {
    String(format: "%.1f:1", value)
}

func milliseconds(_ value: Double) -> String {
    value < 10 ? String(format: "%.1f ms", value) : "\(Int(value.rounded())) ms"
}
