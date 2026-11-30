import Foundation

public enum FilterType: String, Codable, Sendable, CaseIterable {
    case peak, lowShelf, highShelf, lowPass, highPass

    public var hasGain: Bool { self == .peak || self == .lowShelf || self == .highShelf }
}

public struct EQBand: Codable, Sendable, Hashable, Identifiable {
    public var id: UUID
    public var type: FilterType
    public var frequency: Double
    public var gain: Double
    public var q: Double
    public var isEnabled: Bool

    public init(id: UUID = UUID(), type: FilterType = .peak, frequency: Double = 1000, gain: Double = 0, q: Double = 0.71, isEnabled: Bool = true) {
        self.id = id
        self.type = type
        self.frequency = frequency
        self.gain = gain
        self.q = q
        self.isEnabled = isEnabled
    }
}

public struct EQPreset: Codable, Sendable, Hashable, Identifiable {
    public static let maxBands = 10
    public static let flat = EQPreset(name: "Flat", preamp: 0, bands: [])

    public var id: UUID
    public var name: String
    public var preamp: Double
    public var bands: [EQBand]

    public init(id: UUID = UUID(), name: String, preamp: Double, bands: [EQBand]) {
        self.id = id
        self.name = name
        self.preamp = preamp
        self.bands = Array(bands.prefix(Self.maxBands))
    }

    public func response(at frequencies: [Double], sampleRate: Double = 48_000) -> [Double] {
        let sections = bands.filter(\.isEnabled).map { Biquad(band: $0, sampleRate: sampleRate) }
        return frequencies.map { frequency in
            sections.reduce(0) { $0 + $1.magnitudeDB(at: frequency, sampleRate: sampleRate) }
        }
    }

    public var autoPreamp: Double {
        let grid = (0...1_200).map { 20 * pow(1000, Double($0) / 1_200) }
        let peak = response(at: grid).max() ?? 0
        return peak > 0 ? -(peak * 10).rounded(.up) / 10 : 0
    }
}

public struct DSPSettings: Codable, Sendable, Equatable {
    public var isEnabled: Bool
    public var preset: EQPreset
    public var amp = AmpSettings()
    public var compressor = CompressorSettings()
    public var bassBoost = BassBoostSettings()
    public var normalizesLoudness = false

    public init(isEnabled: Bool = false, preset: EQPreset = .flat) {
        self.isEnabled = isEnabled
        self.preset = preset
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? false
        preset = try container.decodeIfPresent(EQPreset.self, forKey: .preset) ?? .flat
        amp = try container.decodeIfPresent(AmpSettings.self, forKey: .amp) ?? AmpSettings()
        compressor = try container.decodeIfPresent(CompressorSettings.self, forKey: .compressor) ?? CompressorSettings()
        bassBoost = try container.decodeIfPresent(BassBoostSettings.self, forKey: .bassBoost) ?? BassBoostSettings()
        normalizesLoudness = try container.decodeIfPresent(Bool.self, forKey: .normalizesLoudness) ?? false
    }

    public var isActive: Bool {
        isEnabled || amp.model != .off || compressor.isEnabled || bassBoost.isEnabled || normalizesLoudness
    }

    public static func loudnessGain(for loudnessDb: Double?) -> Double {
        guard let loudnessDb else { return 0 }
        return (-loudnessDb).clamped(-15, 3)
    }
}

struct Biquad: Equatable {
    var b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0

    init() {}

    init(band: EQBand, sampleRate: Double) {
        let frequency = min(max(band.frequency, 10), sampleRate * 0.49)
        let q = max(band.q, 0.05)
        let a = pow(10, band.gain / 40)
        let w0 = 2 * Double.pi * frequency / sampleRate
        let cosine = cos(w0), alpha = sin(w0) / (2 * q)
        let root = 2 * a.squareRoot() * alpha
        let (nb0, nb1, nb2, na0, na1, na2): (Double, Double, Double, Double, Double, Double) = switch band.type {
        case .peak:
            (1 + alpha * a, -2 * cosine, 1 - alpha * a, 1 + alpha / a, -2 * cosine, 1 - alpha / a)
        case .lowShelf:
            (a * ((a + 1) - (a - 1) * cosine + root), 2 * a * ((a - 1) - (a + 1) * cosine), a * ((a + 1) - (a - 1) * cosine - root),
             (a + 1) + (a - 1) * cosine + root, -2 * ((a - 1) + (a + 1) * cosine), (a + 1) + (a - 1) * cosine - root)
        case .highShelf:
            (a * ((a + 1) + (a - 1) * cosine + root), -2 * a * ((a - 1) + (a + 1) * cosine), a * ((a + 1) + (a - 1) * cosine - root),
             (a + 1) - (a - 1) * cosine + root, 2 * ((a - 1) - (a + 1) * cosine), (a + 1) - (a - 1) * cosine - root)
        case .lowPass:
            ((1 - cosine) / 2, 1 - cosine, (1 - cosine) / 2, 1 + alpha, -2 * cosine, 1 - alpha)
        case .highPass:
            ((1 + cosine) / 2, -(1 + cosine), (1 + cosine) / 2, 1 + alpha, -2 * cosine, 1 - alpha)
        }
        b0 = nb0 / na0
        b1 = nb1 / na0
        b2 = nb2 / na0
        a1 = na1 / na0
        a2 = na2 / na0
    }

    func magnitudeDB(at frequency: Double, sampleRate: Double) -> Double {
        let w = 2 * Double.pi * frequency / sampleRate
        let (c1, s1, c2, s2) = (cos(w), sin(w), cos(2 * w), sin(2 * w))
        let numeratorRe = b0 + b1 * c1 + b2 * c2, numeratorIm = -(b1 * s1 + b2 * s2)
        let denominatorRe = 1 + a1 * c1 + a2 * c2, denominatorIm = -(a1 * s1 + a2 * s2)
        let numerator = numeratorRe * numeratorRe + numeratorIm * numeratorIm
        let denominator = denominatorRe * denominatorRe + denominatorIm * denominatorIm
        return 10 * log10(max(numerator, 1e-30) / max(denominator, 1e-30))
    }
}

public final class DSPChain {
    public static let ceiling: Float = 0.966
    public static let lookahead: TimeInterval = 0.003

    public private(set) var sampleRate = 44_100.0
    public private(set) var channelCount = 2
    public var trackLoudnessDb: Double? {
        didSet { updateGain() }
    }
    private var settings = DSPSettings()
    private var sections = [Biquad](repeating: Biquad(), count: EQPreset.maxBands)
    private var sectionCount = 0
    private var state: [Double] = []
    private var currentGain: Float = 1
    private var targetGain: Float = 1
    private var gainStep: Float = 0
    private var rampRemaining = 0
    private var limiter = PeakLimiter(channels: 2, length: 132)
    private var amp = AmpStage()
    private var compressor = CompressorStage()
    private var bassBoost = BassBoostStage()

    public init() {}

    public func configure(sampleRate: Double, channels: Int) {
        self.sampleRate = sampleRate
        channelCount = max(1, channels)
        state = [Double](repeating: 0, count: channelCount * EQPreset.maxBands * 2)
        limiter = PeakLimiter(channels: channelCount, length: max(1, Int(sampleRate * Self.lookahead)))
        amp.configure(sampleRate: sampleRate, channels: channelCount)
        compressor.configure(sampleRate: sampleRate, channels: channelCount)
        bassBoost.configure(sampleRate: sampleRate, channels: channelCount)
        apply(settings)
        currentGain = targetGain
        rampRemaining = 0
    }

    public func apply(_ settings: DSPSettings) {
        self.settings = settings
        let bands = settings.isEnabled ? settings.preset.bands.filter(\.isEnabled) : []
        sectionCount = min(bands.count, EQPreset.maxBands)
        for index in 0..<sectionCount {
            sections[index] = Biquad(band: bands[index], sampleRate: sampleRate)
        }
        amp.apply(settings.amp)
        compressor.apply(settings.compressor, sampleRate: sampleRate)
        bassBoost.apply(settings.bassBoost)
        updateGain()
    }

    private func updateGain() {
        let preamp = settings.isEnabled ? settings.preset.preamp : 0
        let loudness = settings.normalizesLoudness ? DSPSettings.loudnessGain(for: trackLoudnessDb) : 0
        targetGain = Float(pow(10, (preamp + loudness) / 20))
        rampRemaining = max(1, Int(sampleRate * 0.01))
        gainStep = (targetGain - currentGain) / Float(rampRemaining)
    }

    public var isActive: Bool { settings.isActive }
    public var gainReduction: Double { compressor.currentReduction }
    public var bassBoostGain: Double { bassBoost.currentBoost.isNaN ? 0 : bassBoost.currentBoost }

    public func process(_ channels: UnsafeMutableBufferPointer<UnsafeMutablePointer<Float>>, frames: Int) {
        guard settings.isActive, frames > 0, channels.count == channelCount else { return }
        let shaping = amp.isActive
        for (channel, samples) in channels.enumerated() {
            var gain = currentGain
            var ramp = rampRemaining
            let base = channel * EQPreset.maxBands * 2
            for frame in 0..<frames {
                if ramp > 0 {
                    gain += gainStep
                    ramp -= 1
                    if ramp == 0 { gain = targetGain }
                }
                var x = Double(samples[frame] * gain)
                for section in 0..<sectionCount {
                    let s = sections[section]
                    let z = base + section * 2
                    let y = s.b0 * x + state[z]
                    state[z] = s.b1 * x - s.a1 * y + state[z + 1]
                    state[z + 1] = s.b2 * x - s.a2 * y
                    x = y
                }
                if shaping { x = amp.process(x, channel: channel) }
                samples[frame] = Float(x)
            }
        }
        let used = min(frames, rampRemaining)
        rampRemaining -= used
        currentGain = rampRemaining == 0 ? targetGain : currentGain + gainStep * Float(used)
        bassBoost.process(channels, frames: frames)
        compressor.process(channels, frames: frames)
        limiter.process(channels, frames: frames, ceiling: Self.ceiling)
    }
}

struct PeakLimiter {
    private let channels: Int
    private let length: Int
    private var delay: [Float]
    private var position = 0
    private var windowValues: [Float]
    private var windowFrames: [Int]
    private var head = 0
    private var count = 0
    private var frame = 0
    private var gain: Float = 1
    private let release: Float = 0.0005

    init(channels: Int, length: Int) {
        self.channels = channels
        self.length = length
        delay = [Float](repeating: 0, count: channels * length)
        windowValues = [Float](repeating: 1, count: length + 1)
        windowFrames = [Int](repeating: 0, count: length + 1)
    }

    mutating func process(_ buffers: UnsafeMutableBufferPointer<UnsafeMutablePointer<Float>>, frames: Int, ceiling: Float) {
        let capacity = length + 1
        for index in 0..<frames {
            var peak: Float = 0
            for channel in 0..<channels { peak = max(peak, abs(buffers[channel][index])) }
            let target = peak > ceiling ? ceiling / peak : 1

            while count > 0, windowValues[(head + count - 1) % capacity] >= target { count -= 1 }
            windowValues[(head + count) % capacity] = target
            windowFrames[(head + count) % capacity] = frame
            count += 1
            while windowFrames[head] <= frame - capacity {
                head = (head + 1) % capacity
                count -= 1
            }
            let floor = windowValues[head]
            gain = min(gain + (1 - gain) * release, floor)

            for channel in 0..<channels {
                let slot = channel * length + position
                let delayed = delay[slot]
                delay[slot] = buffers[channel][index]
                buffers[channel][index] = delayed * gain
            }
            position = (position + 1) % length
            frame += 1
        }
    }
}

public enum EQText {
    public static func parse(_ text: String, name: String) -> EQPreset? {
        var preamp = 0.0
        var bands: [EQBand] = []
        for line in text.split(whereSeparator: \.isNewline).map(String.init) {
            if let value = match(#"(?i)^\s*preamp\s*:\s*([-+]?\d+(?:[.,]\d+)?)\s*db"#, in: line)?.first {
                preamp = number(value) ?? 0
                continue
            }
            guard
                let groups = match(
                    #"(?i)^\s*filter\s*\d*\s*:\s*(on|off)\s+(pk|peq|peak|ls|lsc|lsq|lowshelf|hs|hsc|hsq|highshelf|lp|lpq|hp|hpq)\s+fc\s+([\d.,]+)\s*hz(?:\s+gain\s+([-+]?[\d.,]+)\s*db)?(?:\s+q\s+([\d.,]+))?"#,
                    in: line
                ),
                let frequency = number(groups[2])
            else { continue }
            let type: FilterType = switch groups[1].lowercased() {
            case "ls", "lsc", "lsq", "lowshelf": .lowShelf
            case "hs", "hsc", "hsq", "highshelf": .highShelf
            case "lp", "lpq": .lowPass
            case "hp", "hpq": .highPass
            default: .peak
            }
            bands.append(EQBand(
                type: type,
                frequency: frequency,
                gain: number(groups[3]) ?? 0,
                q: number(groups[4]) ?? 0.71,
                isEnabled: groups[0].lowercased() == "on"
            ))
        }
        guard !bands.isEmpty else { return nil }
        return EQPreset(name: name, preamp: preamp, bands: bands)
    }

    public static func export(_ preset: EQPreset) -> String {
        var lines = [String(format: "Preamp: %.1f dB", preset.preamp)]
        for (index, band) in preset.bands.enumerated() {
            let code = switch band.type {
            case .peak: "PK"
            case .lowShelf: "LSC"
            case .highShelf: "HSC"
            case .lowPass: "LPQ"
            case .highPass: "HPQ"
            }
            let gain = band.type.hasGain ? " Gain " + String(format: "%.1f", band.gain) + " dB" : ""
            let state = band.isEnabled ? "ON" : "OFF"
            let q = String(format: "%.2f", band.q)
            lines.append("Filter \(index + 1): \(state) \(code) Fc \(Int(band.frequency.rounded())) Hz\(gain) Q \(q)")
        }
        return lines.joined(separator: "\n")
    }

    private static func match(_ pattern: String, in line: String) -> [String]? {
        guard
            let regex = try? NSRegularExpression(pattern: pattern),
            let result = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line))
        else { return nil }
        return (1..<result.numberOfRanges).map { index in
            Range(result.range(at: index), in: line).map { String(line[$0]) } ?? ""
        }
    }

    private static func number(_ text: String) -> Double? {
        Double(text.replacingOccurrences(of: ",", with: "."))
    }
}
