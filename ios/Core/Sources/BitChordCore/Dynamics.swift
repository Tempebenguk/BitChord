import Foundation

public enum AmpModel: String, Codable, Sendable, CaseIterable {
    case off, clean, classA, classAB, tubeSET, tubePushPull, transformer
}

public struct AmpSettings: Codable, Sendable, Equatable {
    public var model: AmpModel = .off
    public var drive: Double = 0.4
    public var mix: Double = 1
    public var output: Double = 0

    public init() {}
}

public struct CompressorSettings: Codable, Sendable, Equatable {
    public var isEnabled = false
    public var isMultiband = false
    public var threshold: Double = -18
    public var ratio: Double = 3
    public var attack: Double = 10
    public var release: Double = 150
    public var knee: Double = 6
    public var makeup: Double = 0

    public init() {}
}

public struct BassBoostSettings: Codable, Sendable, Equatable {
    public var isEnabled = false
    public var amount: Double = 6
    public var frequency: Double = 80

    public init() {}
}

struct AmpStage {
    private var model: AmpModel = .off
    private var pregain = 1.0
    private var normalizer = 1.0
    private var mix = 1.0
    private var trim = 1.0
    private var up: [[Biquad]] = []
    private var down: [[Biquad]] = []
    private var upState: [Double] = []
    private var downState: [Double] = []
    private var dcState: [Double] = []
    private var lowState: [Double] = []
    private var lowCoefficient = 0.0
    private var channels = 0

    var isActive: Bool { model != .off }

    mutating func configure(sampleRate: Double, channels: Int) {
        self.channels = channels
        let rate = sampleRate * 2
        let cutoff = min(20_000, sampleRate * 0.45)
        let sections = [0.5176, 0.7071, 1.9319].map {
            Biquad(band: EQBand(type: .lowPass, frequency: cutoff, q: $0), sampleRate: rate)
        }
        up = Array(repeating: sections, count: channels)
        down = Array(repeating: sections, count: channels)
        upState = [Double](repeating: 0, count: channels * 6)
        downState = [Double](repeating: 0, count: channels * 6)
        dcState = [Double](repeating: 0, count: channels * 2)
        lowState = [Double](repeating: 0, count: channels)
        lowCoefficient = exp(-2 * Double.pi * 120 / rate)
    }

    mutating func apply(_ settings: AmpSettings) {
        model = settings.model
        pregain = pow(10, settings.drive.clamped(0, 1) * 24 / 20)
        normalizer = 1 / (pregain * Self.slope(model))
        mix = settings.mix.clamped(0, 1)
        trim = pow(10, settings.output / 20)
    }

    mutating func process(_ x: Double, channel: Int) -> Double {
        guard model != .off else { return x }
        let sections = up[channel]
        let decimate = down[channel]
        let offset = channel * 6
        let first = Self.filter(2 * x, sections: sections, state: &upState, offset: offset)
        let second = Self.filter(0, sections: sections, state: &upState, offset: offset)
        let shapedFirst = shape(first, channel: channel)
        let shapedSecond = shape(second, channel: channel)
        _ = Self.filter(shapedFirst, sections: decimate, state: &downState, offset: offset)
        var wet = Self.filter(shapedSecond, sections: decimate, state: &downState, offset: offset)
        if model == .classA || model == .tubeSET {
            let index = channel * 2
            let blocked = wet - dcState[index] + 0.9995 * dcState[index + 1]
            dcState[index] = wet
            dcState[index + 1] = blocked
            wet = blocked
        }
        return (x * (1 - mix) + wet * mix) * trim
    }

    private mutating func shape(_ x: Double, channel: Int) -> Double {
        let u = x * pregain
        let y: Double = switch model {
        case .off: u
        case .clean: u / pow(1 + pow(abs(u), 6), 1.0 / 6)
        case .classA: tanh(u + 0.3) - tanh(0.3)
        case .classAB: tanh(u) * (1 - 0.35 * exp(-(u / 0.08) * (u / 0.08)))
        case .tubeSET: tanh(u + 0.5) - tanh(0.5)
        case .tubePushPull: tanh(u)
        case .transformer: transformer(u, channel: channel)
        }
        return y * normalizer
    }

    private mutating func transformer(_ u: Double, channel: Int) -> Double {
        let low = lowCoefficient * lowState[channel] + (1 - lowCoefficient) * u
        lowState[channel] = low
        return tanh(low * 1.5) / 1.5 + tanh((u - low) * 0.5) / 0.5
    }

    static func slope(_ model: AmpModel) -> Double {
        switch model {
        case .classA: 1 - tanh(0.3) * tanh(0.3)
        case .classAB: 0.65
        case .tubeSET: 1 - tanh(0.5) * tanh(0.5)
        default: 1
        }
    }

    private static func filter(_ input: Double, sections: [Biquad], state: inout [Double], offset: Int) -> Double {
        var x = input
        for (index, s) in sections.enumerated() {
            let z = offset + index * 2
            let y = s.b0 * x + state[z]
            state[z] = s.b1 * x - s.a1 * y + state[z + 1]
            state[z + 1] = s.b2 * x - s.a2 * y
            x = y
        }
        return x
    }
}

struct CompressorStage {
    private var settings = CompressorSettings()
    private var attack = 0.0
    private var release = 0.0
    private var makeup = 1.0
    private var reduction = [0.0, 0.0, 0.0]
    private var crossovers: [[Biquad]] = []
    private var state: [Double] = []
    private var bands: [Double] = []
    private var channels = 0

    var isActive: Bool { settings.isEnabled }

    mutating func configure(sampleRate: Double, channels: Int) {
        self.channels = channels
        bands = [Double](repeating: 0, count: channels * 3)
        let lr4 = { (type: FilterType, frequency: Double) -> [Biquad] in
            let band = EQBand(type: type, frequency: frequency, q: 0.7071)
            return [Biquad(band: band, sampleRate: sampleRate), Biquad(band: band, sampleRate: sampleRate)]
        }
        crossovers = [lr4(.lowPass, 200), lr4(.highPass, 200), lr4(.lowPass, 3_000), lr4(.highPass, 3_000), lr4(.lowPass, 3_000), lr4(.highPass, 3_000)]
        state = [Double](repeating: 0, count: channels * 6 * 4)
        reduction = [0, 0, 0]
        apply(settings, sampleRate: sampleRate)
    }

    mutating func apply(_ settings: CompressorSettings, sampleRate: Double) {
        self.settings = settings
        attack = exp(-1 / (max(settings.attack, 0.05) / 1000 * sampleRate))
        release = exp(-1 / (max(settings.release, 1) / 1000 * sampleRate))
        makeup = pow(10, settings.makeup / 20)
    }

    func gainReduction(at level: Double) -> Double {
        let slope = 1 / max(settings.ratio, 1) - 1
        let over = level - settings.threshold
        let knee = max(settings.knee, 0)
        if 2 * over < -knee { return 0 }
        if knee > 0, 2 * abs(over) <= knee {
            return slope * (over + knee / 2) * (over + knee / 2) / (2 * knee)
        }
        return slope * over
    }

    var currentReduction: Double { min(reduction[0], reduction[1], reduction[2]) }

    mutating func process(_ buffers: UnsafeMutableBufferPointer<UnsafeMutablePointer<Float>>, frames: Int) {
        guard settings.isEnabled else { return }
        if settings.isMultiband {
            processMultiband(buffers, frames: frames)
            return
        }
        for frame in 0..<frames {
            var peak: Float = 0
            for channel in 0..<channels { peak = max(peak, abs(buffers[channel][frame])) }
            let gain = Float(follow(band: 0, peak: Double(peak)) * makeup)
            for channel in 0..<channels { buffers[channel][frame] *= gain }
        }
    }

    private mutating func processMultiband(_ buffers: UnsafeMutableBufferPointer<UnsafeMutablePointer<Float>>, frames: Int) {
        for frame in 0..<frames {
            var peakLow = 0.0, peakMid = 0.0, peakHigh = 0.0
            for channel in 0..<channels {
                let x = Double(buffers[channel][frame])
                let base = channel * 24
                let lowRaw = run(x, 0, base)
                let rest = run(x, 1, base + 4)
                let low = run(lowRaw, 4, base + 16) + run(lowRaw, 5, base + 20)
                let mid = run(rest, 2, base + 8)
                let high = run(rest, 3, base + 12)
                bands[channel * 3] = low
                bands[channel * 3 + 1] = mid
                bands[channel * 3 + 2] = high
                peakLow = max(peakLow, abs(low))
                peakMid = max(peakMid, abs(mid))
                peakHigh = max(peakHigh, abs(high))
            }
            let gainLow = follow(band: 0, peak: peakLow)
            let gainMid = follow(band: 1, peak: peakMid)
            let gainHigh = follow(band: 2, peak: peakHigh)
            for channel in 0..<channels {
                let sum = bands[channel * 3] * gainLow + bands[channel * 3 + 1] * gainMid + bands[channel * 3 + 2] * gainHigh
                buffers[channel][frame] = Float(sum * makeup)
            }
        }
    }

    private mutating func follow(band: Int, peak: Double) -> Double {
        let level = 20 * log10(max(peak, 1e-9))
        let target = gainReduction(at: level)
        let coefficient = target < reduction[band] ? attack : release
        reduction[band] = target + (reduction[band] - target) * coefficient
        return pow(10, reduction[band] / 20)
    }

    private mutating func run(_ input: Double, _ crossover: Int, _ offset: Int) -> Double {
        var x = input
        for index in 0..<2 {
            let s = crossovers[crossover][index]
            let z = offset + index * 2
            let y = s.b0 * x + state[z]
            state[z] = s.b1 * x - s.a1 * y + state[z + 1]
            state[z + 1] = s.b2 * x - s.a2 * y
            x = y
        }
        return x
    }
}

struct BassBoostStage {
    private var settings = BassBoostSettings()
    private var sampleRate = 44_100.0
    private var section = Biquad()
    private var state: [Double] = []
    private var weight = 1.0
    private var appliedGain = 0.0
    private var channels = 0

    var isActive: Bool { settings.isEnabled }
    var currentBoost: Double { appliedGain }

    mutating func configure(sampleRate: Double, channels: Int) {
        self.sampleRate = sampleRate
        self.channels = channels
        state = [Double](repeating: 0, count: channels * 2)
        appliedGain = .nan
    }

    mutating func apply(_ settings: BassBoostSettings) {
        self.settings = settings
        appliedGain = .nan
    }

    static func weight(forLevel level: Double) -> Double {
        ((-12 - level) / 24).clamped(0, 1)
    }

    mutating func process(_ buffers: UnsafeMutableBufferPointer<UnsafeMutablePointer<Float>>, frames: Int) {
        guard settings.isEnabled, frames > 0 else { return }
        var energy = 0.0
        for channel in 0..<channels {
            for frame in 0..<frames {
                let x = Double(buffers[channel][frame])
                energy += x * x
            }
        }
        let level = 10 * log10(max(energy / Double(frames * channels), 1e-12))
        weight += (Self.weight(forLevel: level) - weight) * 0.2
        let gain = settings.amount.clamped(0, 18) * weight
        if appliedGain.isNaN || abs(gain - appliedGain) > 0.05 {
            section = Biquad(band: EQBand(type: .lowShelf, frequency: settings.frequency, gain: gain, q: 0.7), sampleRate: sampleRate)
            appliedGain = gain
        }
        for channel in 0..<channels {
            let z = channel * 2
            for frame in 0..<frames {
                let x = Double(buffers[channel][frame])
                let y = section.b0 * x + state[z]
                state[z] = section.b1 * x - section.a1 * y + state[z + 1]
                state[z + 1] = section.b2 * x - section.a2 * y
                buffers[channel][frame] = Float(y)
            }
        }
    }
}

extension Comparable {
    func clamped(_ lower: Self, _ upper: Self) -> Self { min(max(self, lower), upper) }
}
