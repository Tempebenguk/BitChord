import AVFoundation
import BitChordCore
import MediaToolbox
import os

final class DSPEngine: Sendable {
    private let shared = OSAllocatedUnfairLock(initialState: Snapshot(settings: DSPSettings(), version: 0))

    struct Snapshot: Sendable {
        var settings: DSPSettings
        var version: Int
    }

    var settings: DSPSettings { shared.withLock { $0.settings } }

    func update(_ settings: DSPSettings) {
        shared.withLock { state in
            state.settings = settings
            state.version += 1
        }
    }

    func snapshot(newerThan version: Int) -> Snapshot? {
        shared.withLockIfAvailable { state in state.version == version ? nil : state } ?? nil
    }

    func attach(to item: AVPlayerItem, track: AVAssetTrack, loudnessDb: Double?) -> Bool {
        let info = Unmanaged.passRetained(TapContext(engine: self, loudnessDb: loudnessDb)).toOpaque()
        var callbacks = MTAudioProcessingTapCallbacks(
            version: Int32(kMTAudioProcessingTapCallbacksVersion_0),
            clientInfo: info,
            init: tapInit,
            finalize: tapFinalize,
            prepare: tapPrepare,
            unprepare: tapUnprepare,
            process: tapProcess
        )
        var created: Unmanaged<MTAudioProcessingTap>?
        let status = MTAudioProcessingTapCreate(
            kCFAllocatorDefault,
            &callbacks,
            MTAudioProcessingTapCreationFlags(kMTAudioProcessingTapCreationFlag_PreEffects),
            &created
        )
        guard status == noErr, let tap = created?.takeRetainedValue() else {
            Unmanaged<TapContext>.fromOpaque(info).release()
            return false
        }
        let parameters = AVMutableAudioMixInputParameters(track: track)
        parameters.audioTapProcessor = tap
        let mix = AVMutableAudioMix()
        mix.inputParameters = [parameters]
        item.audioMix = mix
        return true
    }
}

final class TapContext {
    private let engine: DSPEngine
    private let chain = DSPChain()
    private let pointers = UnsafeMutablePointer<UnsafeMutablePointer<Float>>.allocate(capacity: 8)
    private var version = -1
    private var usable = false
    private let loudnessDb: Double?

    init(engine: DSPEngine, loudnessDb: Double?) {
        self.engine = engine
        self.loudnessDb = loudnessDb
    }

    deinit {
        pointers.deallocate()
    }

    func prepare(_ format: AudioStreamBasicDescription) {
        let isFloat = format.mFormatFlags & kAudioFormatFlagIsFloat != 0
        let isPlanar = format.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0
        let channels = Int(format.mChannelsPerFrame)
        usable = isFloat && isPlanar && format.mBitsPerChannel == 32 && (1...8).contains(channels)
        chain.configure(sampleRate: format.mSampleRate, channels: channels)
        chain.trackLoudnessDb = loudnessDb
        version = -1
    }

    func process(_ list: UnsafeMutablePointer<AudioBufferList>, frames: Int) {
        guard usable else { return }
        if let latest = engine.snapshot(newerThan: version) {
            chain.apply(latest.settings)
            version = latest.version
        }
        guard chain.isActive else { return }
        let buffers = UnsafeMutableAudioBufferListPointer(list)
        guard buffers.count == chain.channelCount else { return }
        for index in 0..<buffers.count {
            guard let data = buffers[index].mData else { return }
            pointers[index] = data.assumingMemoryBound(to: Float.self)
        }
        chain.process(UnsafeMutableBufferPointer(start: pointers, count: buffers.count), frames: frames)
    }
}

private func context(_ tap: MTAudioProcessingTap) -> TapContext {
    Unmanaged<TapContext>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
}

private let tapInit: MTAudioProcessingTapInitCallback = { _, clientInfo, storage in
    storage.pointee = clientInfo
}

private let tapFinalize: MTAudioProcessingTapFinalizeCallback = { tap in
    Unmanaged<TapContext>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).release()
}

private let tapPrepare: MTAudioProcessingTapPrepareCallback = { tap, _, format in
    context(tap).prepare(format.pointee)
}

private let tapUnprepare: MTAudioProcessingTapUnprepareCallback = { _ in }

private let tapProcess: MTAudioProcessingTapProcessCallback = { tap, frames, _, buffers, framesOut, flagsOut in
    guard MTAudioProcessingTapGetSourceAudio(tap, frames, buffers, flagsOut, nil, framesOut) == noErr else { return }
    context(tap).process(buffers, frames: Int(framesOut.pointee))
}
