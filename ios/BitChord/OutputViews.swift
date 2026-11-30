import AVFoundation
import AVKit
import BitChordCore
import MediaPlayer
import SwiftUI

struct PipelineInfo {
    struct Row: Identifiable {
        let label: String
        let value: String
        var id: String { label }
    }

    struct Group: Identifiable {
        let title: String
        let rows: [Row]
        var id: String { title }
    }

    let groups: [Group]
}

extension Player {
    var pipelineSummary: String {
        guard let stream else { return "" }
        return [stream.codec, stream.kbps.map { "\($0) kbps" }].compactMap { $0 }.joined(separator: " · ")
    }

    func pipeline() async -> PipelineInfo {
        let session = AVAudioSession.sharedInstance()
        let format = await decodedFormat()
        let outputRate = session.sampleRate
        let off = String(localized: "Off")
        let unknown = String(localized: "Unknown")

        let bitrate: String = {
            if let kbps = stream?.kbps { return "\(kbps) kbps" }
            if let event = currentItem?.accessLog()?.events.last, event.indicatedBitrate > 0 {
                return "\(Int(event.indicatedBitrate / 1000)) kbps"
            }
            return unknown
        }()
        let resampler: String = {
            guard let rate = format?.mSampleRate, rate > 0 else { return unknown }
            if abs(rate - outputRate) >= 1 {
                return "Core Audio · \(Self.khz(rate)) → \(Self.khz(outputRate))"
            }
            return dspAttached && dsp.settings.isEnabled ? "No conversion" : "Bit-perfect · no conversion"
        }()

        let source = PipelineInfo.Group(title: "Source", rows: [
            .init(label: "Format", value: stream.map { "\($0.codec) · \($0.kind == .hls ? "HLS" : "MP4")" } ?? unknown),
            .init(label: "Bitrate", value: bitrate),
            .init(label: "Sources", value: stream.map { "YouTube Music · \($0.client)" } ?? unknown),
        ])
        var groups = [source]
        if isVideo { groups.append(await videoGroup(unknown: unknown)) }

        let rest: [PipelineInfo.Group] = [
            .init(title: "Decoder", rows: [
                .init(label: "Decoder Name", value: format.map { "AudioToolbox · \(Self.codecName($0.mFormatID))" } ?? "AudioToolbox"),
                .init(label: "I/O Rate", value: format.map { Self.khz($0.mSampleRate) } ?? unknown),
                .init(label: "Channels", value: format.map { Self.channels(Int($0.mChannelsPerFrame)) } ?? unknown),
            ]),
            .init(title: "Resampler", rows: [
                .init(label: "Resampler", value: resampler),
            ]),
            .init(title: "DSP", rows: dspRows(off: off)),
            .init(title: "Output Device", rows: [
                .init(label: "Output API", value: "AVAudioSession"),
                .init(label: "Device Name", value: output.name),
                .init(label: "PCM Format", value: "32-bit float"),
                .init(label: "Sample Rate", value: Self.khz(outputRate)),
                .init(label: "Channels", value: Self.channels(session.outputNumberOfChannels)),
                .init(label: "Buffers", value: "\(Int((session.ioBufferDuration * 1000).rounded())) ms"),
                .init(label: "Latency", value: "\(Int((session.outputLatency * 1000).rounded())) ms"),
            ]),
        ]
        return PipelineInfo(groups: groups + rest)
    }

    private func dspRows(off: String) -> [PipelineInfo.Row] {
        let settings = dsp.settings
        guard dspAttached else {
            return [.init(label: "Equalizer", value: String(localized: "Not available for this stream"))]
        }
        guard settings.isActive else {
            return [.init(label: "Equalizer", value: off), .init(label: "Limiter", value: off)]
        }
        let active = settings.preset.bands.filter(\.isEnabled).count
        var rows: [PipelineInfo.Row] = []
        if settings.isEnabled {
            rows.append(.init(label: "Equalizer", value: "\(settings.preset.name) · \(active) PEQ"))
            rows.append(.init(label: "Preamp", value: decibels(settings.preset.preamp)))
        } else {
            rows.append(.init(label: "Equalizer", value: off))
        }
        rows.append(.init(label: "Amp", value: ampDescription(settings.amp, off: off)))
        rows.append(.init(label: "Bass boost", value: settings.bassBoost.isEnabled
            ? "≤ \(decibels(settings.bassBoost.amount)) · \(hertz(settings.bassBoost.frequency))"
            : off))
        rows.append(.init(label: "Compressor", value: compressorDescription(settings.compressor, off: off)))
        rows.append(.init(label: "Loudness", value: settings.normalizesLoudness
            ? decibels(DSPSettings.loudnessGain(for: stream?.loudnessDb))
            : off))
        rows.append(.init(label: "Limiter", value: "-0.3 dBFS · 3 ms lookahead"))
        rows.append(.init(label: "Precision", value: "64-bit float"))
        return rows
    }

    private func ampDescription(_ amp: AmpSettings, off: String) -> String {
        guard amp.model != .off else { return off }
        return "\(amp.model.displayName) · \(percent(amp.drive)) · 2× oversampling"
    }

    private func compressorDescription(_ compressor: CompressorSettings, off: String) -> String {
        guard compressor.isEnabled else { return off }
        let mode = compressor.isMultiband ? String(localized: "3 bands") : String(localized: "Single band")
        return "\(decibels(compressor.threshold)) · \(ratio(compressor.ratio)) · \(mode)"
    }

    private func videoGroup(unknown: String) async -> PipelineInfo.Group {
        let size = currentItem?.presentationSize ?? .zero
        let track = currentItem?.tracks.first(where: { $0.assetTrack?.mediaType == .video })?.assetTrack
        let description = (try? await track?.load(.formatDescriptions))?.first
        let codec = description.map { Self.videoCodecName(CMFormatDescriptionGetMediaSubType($0)) } ?? "H.264"
        return PipelineInfo.Group(title: "Video", rows: [
            .init(label: "Resolution", value: size.width > 0 ? "\(Int(size.width))×\(Int(size.height))" : unknown),
            .init(label: "Codec", value: codec),
        ])
    }

    private static func videoCodecName(_ type: FourCharCode) -> String {
        switch type {
        case kCMVideoCodecType_H264: "H.264"
        case kCMVideoCodecType_HEVC: "HEVC"
        default: String(bytes: withUnsafeBytes(of: type.bigEndian) { Array($0) }, encoding: .ascii) ?? "\(type)"
        }
    }

    private func decodedFormat() async -> AudioStreamBasicDescription? {
        guard let track = currentItem?.tracks.first(where: { $0.assetTrack?.mediaType == .audio })?.assetTrack,
              let descriptions = try? await track.load(.formatDescriptions),
              let description = descriptions.first,
              let basic = CMAudioFormatDescriptionGetStreamBasicDescription(description)
        else { return nil }
        return basic.pointee
    }

    private static func khz(_ rate: Double) -> String {
        let value = rate / 1000
        return value.rounded() == value ? "\(Int(value)) kHz" : String(format: "%.1f kHz", value)
    }

    private static func channels(_ count: Int) -> String {
        switch count {
        case 1: String(localized: "Mono")
        case 2: String(localized: "Stereo")
        default: "\(count) ch"
        }
    }

    private static func codecName(_ id: AudioFormatID) -> String {
        switch id {
        case kAudioFormatMPEG4AAC: "AAC-LC"
        case kAudioFormatMPEG4AAC_HE: "HE-AAC"
        case kAudioFormatMPEG4AAC_HE_V2: "HE-AACv2"
        case kAudioFormatFLAC: "FLAC"
        case kAudioFormatAppleLossless: "ALAC"
        case kAudioFormatOpus: "Opus"
        case kAudioFormatLinearPCM: "PCM"
        default:
            String(bytes: withUnsafeBytes(of: id.bigEndian) { Array($0) }, encoding: .ascii) ?? "\(id)"
        }
    }
}

struct AudioOutputSheet: View {
    @Environment(Player.self) private var player
    @Environment(EqualizerStore.self) private var equalizer
    @Environment(\.dismiss) private var dismiss

    private var equalizerSummary: String {
        equalizer.settings.isEnabled ? equalizer.preset.name : String(localized: "Off")
    }

    private var ampSummary: Text {
        Text(equalizer.settings.amp.model.title)
    }

    private var dynamicsSummary: String {
        let settings = equalizer.settings
        var parts: [String] = []
        if settings.normalizesLoudness { parts.append(String(localized: "Loudness")) }
        if settings.compressor.isEnabled { parts.append(String(localized: "Compressor")) }
        if settings.bassBoost.isEnabled { parts.append(String(localized: "Bass boost")) }
        return parts.isEmpty ? String(localized: "Off") : parts.joined(separator: " · ")
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 14) {
                        OutputIcon(symbol: player.output.symbol)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(player.output.name).font(.bcTitle)
                            Text("Playing now").font(.bcBody).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "checkmark")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.tint)
                            .accessibilityHidden(true)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isSelected)

                    HStack(spacing: 14) {
                        OutputIcon(symbol: "airplayaudio")
                        Text("AirPlay & Bluetooth devices").font(.bcTitle)
                        Spacer()
                        RoutePicker()
                            .frame(width: 44, height: 44)
                            .accessibilityLabel("Choose a device")
                    }
                }

                Section {
                    HStack(spacing: 12) {
                        Image(systemName: "speaker.fill").foregroundStyle(.secondary)
                        VolumeSlider().frame(height: 34)
                        Image(systemName: "speaker.wave.3.fill").foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Volume")
                }

                Section {
                    NavigationLink {
                        EqualizerView()
                    } label: {
                        SoundRow(symbol: "slider.vertical.3", title: "Equalizer", summary: Text(equalizerSummary))
                    }
                    NavigationLink {
                        AmpView()
                    } label: {
                        SoundRow(symbol: "dial.medium", title: "Amp", summary: ampSummary)
                    }
                    NavigationLink {
                        DynamicsView()
                    } label: {
                        SoundRow(symbol: "waveform.path.ecg", title: "Dynamics", summary: Text(dynamicsSummary))
                    }
                    NavigationLink {
                        AudioPipelineView()
                    } label: {
                        HStack(spacing: 14) {
                            OutputIcon(symbol: "waveform")
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Audio Pipeline").font(.bcTitle)
                                if !player.pipelineSummary.isEmpty {
                                    Text(player.pipelineSummary).font(.bcBody).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Audio output")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

struct AudioPipelineView: View {
    @Environment(Player.self) private var player
    @State private var info: PipelineInfo?

    var body: some View {
        List {
            if let info {
                ForEach(info.groups) { group in
                    Section(group.title) {
                        ForEach(group.rows) { row in
                            LabeledContent(row.label) {
                                Text(row.value)
                                    .fontWeight(.semibold)
                                    .foregroundStyle(.primary)
                            }
                        }
                    }
                }
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .navigationTitle("Audio Pipeline")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            while !Task.isCancelled {
                info = await player.pipeline()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
}

private struct SoundRow: View {
    let symbol: String
    let title: LocalizedStringKey
    let summary: Text

    var body: some View {
        HStack(spacing: 14) {
            OutputIcon(symbol: symbol)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.bcTitle)
                summary.font(.bcBody).foregroundStyle(.secondary)
            }
        }
    }
}

private struct OutputIcon: View {
    let symbol: String

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 17, weight: .semibold))
            .frame(width: 40, height: 40)
            .background(Circle().fill(Color.primary.opacity(0.1)))
            .accessibilityHidden(true)
    }
}

struct RoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.tintColor = .label
        picker.activeTintColor = .label
        picker.prioritizesVideoDevices = false
        picker.backgroundColor = .clear
        return picker
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}

private struct VolumeSlider: UIViewRepresentable {
    func makeUIView(context: Context) -> MPVolumeView {
        let view = MPVolumeView(frame: .zero)
        view.tintColor = .label
        return view
    }

    func updateUIView(_ uiView: MPVolumeView, context: Context) {}
}
