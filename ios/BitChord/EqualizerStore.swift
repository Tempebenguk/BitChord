import BitChordCore
import Foundation
import Observation

@MainActor @Observable
final class EqualizerStore {
    private var storedSettings: DSPSettings
    private var storedPresets: [EQPreset]

    var settings: DSPSettings {
        get { storedSettings }
        set {
            storedSettings = newValue
            engine.update(newValue)
            save(newValue, key: Self.settingsKey)
        }
    }

    var presets: [EQPreset] {
        get { storedPresets }
        set {
            storedPresets = newValue
            save(newValue, key: Self.presetsKey)
        }
    }

    @ObservationIgnored private let engine: DSPEngine
    private static let settingsKey = "equalizer.settings"
    private static let presetsKey = "equalizer.presets"

    init(engine: DSPEngine) {
        self.engine = engine
        let settings = Self.load(DSPSettings.self, key: Self.settingsKey) ?? DSPSettings()
        storedSettings = settings
        storedPresets = Self.load([EQPreset].self, key: Self.presetsKey) ?? []
        engine.update(settings)
    }

    var preset: EQPreset {
        get { settings.preset }
        set { settings.preset = newValue }
    }

    func use(_ preset: EQPreset) {
        settings.preset = preset
        settings.isEnabled = true
    }

    func saveCurrent(named name: String) {
        var copy = settings.preset
        copy.id = UUID()
        copy.name = name
        presets.append(copy)
        settings.preset.name = name
    }

    func importText(_ text: String, name: String) -> Bool {
        guard let preset = EQText.parse(text, name: name) else { return false }
        presets.append(preset)
        use(preset)
        return true
    }

    private func save<Value: Encodable>(_ value: Value, key: String) {
        UserDefaults.standard.set(try? JSONEncoder().encode(value), forKey: key)
    }

    private static func load<Value: Decodable>(_ type: Value.Type, key: String) -> Value? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }
}
