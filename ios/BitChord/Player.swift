import AVFoundation
import BitChordCore
import MediaPlayer
import Observation
import UIKit

@MainActor @Observable
final class Player {
    private(set) var queue: [Song] = []
    private(set) var index = 0
    private(set) var isPlaying = false
    private(set) var isBuffering = false
    private(set) var elapsed: Double = 0
    private(set) var duration: Double = 0
    private(set) var artwork: UIImage?
    private(set) var artworkTint: UIColor?
    private(set) var errorMessage: String?
    private(set) var radio: RadioState = .idle
    private(set) var output = AudioOutput(name: "", symbol: "iphone")

    enum RadioState { case idle, loading, failed }
    enum LyricsState { case idle, loading, loaded(Lyrics), missing }

    private(set) var stream: AudioStream?
    private(set) var dspAttached = false
    @ObservationIgnored let dsp = DSPEngine()
    private(set) var lyrics: LyricsState = .idle
    @ObservationIgnored private var lyricsTask: Task<Void, Never>?
    @ObservationIgnored private var lyricsVideoId: String?

    var currentItem: AVPlayerItem? { player.currentItem }
    var avPlayer: AVPlayer { player }
    var isVideo: Bool { stream?.isVideo == true }

    var current: Song? { queue.indices.contains(index) ? queue[index] : nil }
    var upNext: ArraySlice<Song> { queue.indices.contains(index) ? queue[(index + 1)...] : [] }

    @ObservationIgnored private let api = InnerTube.shared
    @ObservationIgnored private let player = AVPlayer()
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var radioTask: Task<Void, Never>?
    @ObservationIgnored private var artworkTask: Task<Void, Never>?
    @ObservationIgnored private var itemStatus: NSKeyValueObservation?
    @ObservationIgnored private var controlStatus: NSKeyValueObservation?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var retriedCurrentItem = false

    init() {
        output = .current
        player.automaticallyWaitsToMinimizeStalling = true
        observePlayer()
        configureRemoteCommands()
    }

    func play(_ song: Song, in list: [Song]? = nil) {
        radioTask?.cancel()
        if let list, let position = list.firstIndex(of: song) {
            queue = list
            index = position
            radio = .idle
        } else {
            queue = [song]
            index = 0
            loadRadio()
        }
        load()
    }

    func playShuffled(_ songs: [Song]) {
        let shuffled = songs.shuffled()
        guard let first = shuffled.first else { return }
        play(first, in: shuffled)
    }

    func jump(to song: Song) {
        guard let position = queue.firstIndex(of: song) else { return }
        index = position
        load()
    }

    func next() {
        guard index + 1 < queue.count else {
            player.pause()
            seek(to: 0)
            return
        }
        index += 1
        load()
    }

    func previous() {
        if elapsed > 3 || index == 0 {
            seek(to: 0)
        } else {
            index -= 1
            load()
        }
    }

    func loadLyricsIfNeeded() {
        guard let song = current, lyricsVideoId != song.videoId else { return }
        lyricsVideoId = song.videoId
        lyrics = .loading
        lyricsTask?.cancel()
        let length = Double(song.durationSeconds ?? Int(duration))
        lyricsTask = Task {
            let found = await api.lyrics(for: song, duration: length)
            guard !Task.isCancelled, current?.videoId == song.videoId else { return }
            lyrics = found.map(LyricsState.loaded) ?? .missing
        }
    }

    func retryRadio() {
        loadRadio()
    }

    private func loadRadio() {
        guard let seed = current else { return }
        radio = .loading
        radioTask = Task {
            do {
                let songs = try await api.radio(for: seed.videoId)
                guard queue.first?.videoId == seed.videoId else { return }
                let known = Set(queue.map(\.videoId))
                queue += songs.filter { !known.contains($0.videoId) }
                radio = .idle
            } catch is CancellationError {
            } catch {
                radio = .failed
            }
        }
    }

    func togglePlayback() {
        isPlaying ? pause() : resume()
    }

    func resume() {
        guard current != nil else { return }
        if player.currentItem == nil {
            load(at: elapsed)
            return
        }
        activateSession()
        player.play()
    }

    func pause() {
        player.pause()
    }

    func seek(to seconds: Double) {
        elapsed = seconds
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600))
        updateNowPlaying()
    }

    private func load(at position: Double = 0, isRetry: Bool = false) {
        guard let song = current else { return }
        loadTask?.cancel()
        player.replaceCurrentItem(with: nil)
        errorMessage = nil
        elapsed = position
        duration = 0
        isPlaying = true
        isBuffering = true
        retriedCurrentItem = isRetry
        if !isRetry {
            fetchArtwork(for: song)
            stream = nil
            dspAttached = false
            if lyricsVideoId != song.videoId {
                lyricsTask?.cancel()
                lyricsVideoId = nil
                lyrics = .idle
            }
        }
        updateNowPlaying()

        loadTask = Task {
            do {
                let stream = try await api.stream(for: song.videoId)
                self.stream = stream
                try Task.checkCancellation()
                let options: [String: Any]? = stream.headers.isEmpty
                    ? nil
                    : ["AVURLAssetHTTPHeaderFieldsKey": stream.headers]
                let asset = AVURLAsset(url: stream.url, options: options)
                let item = AVPlayerItem(asset: asset)
                var processed = false
                if stream.kind == .progressive, !stream.isVideo,
                   let track = try? await asset.loadTracks(withMediaType: .audio).first {
                    try Task.checkCancellation()
                    processed = dsp.attach(to: item, track: track, loudnessDb: stream.loudnessDb)
                }
                dspAttached = processed
                observe(item)
                player.replaceCurrentItem(with: item)
                if position > 0 {
                    _ = await player.seek(to: CMTime(seconds: position, preferredTimescale: 600))
                }
                activateSession()
                player.play()
            } catch is CancellationError {
            } catch {
                fail(error.localizedDescription)
            }
        }
    }

    private func fail(_ message: String) {
        player.replaceCurrentItem(with: nil)
        isBuffering = false
        isPlaying = false
        errorMessage = message
        updateNowPlaying()
    }

    private func observe(_ item: AVPlayerItem) {
        itemStatus = item.observe(\.status) { [weak self] item, _ in
            Task { @MainActor [weak self] in self?.itemStatusChanged(item) }
        }
    }

    private func itemStatusChanged(_ item: AVPlayerItem) {
        guard item === player.currentItem else { return }
        switch item.status {
        case .readyToPlay:
            let seconds = item.duration.seconds
            if seconds.isFinite { duration = seconds }
            updateNowPlaying()
        case .failed:
            if !retriedCurrentItem {
                load(at: elapsed, isRetry: true)
            } else {
                fail(item.error?.localizedDescription ?? "The stream stopped playing.")
            }
        default:
            break
        }
    }

    private func observePlayer() {
        controlStatus = player.observe(\.timeControlStatus) { [weak self] _, _ in
            Task { @MainActor [weak self] in self?.controlStatusChanged() }
        }
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.25, preferredTimescale: 600),
            queue: .main
        ) { [weak self] time in
            MainActor.assumeIsolated { self?.elapsed = time.seconds.isFinite ? time.seconds : 0 }
        }
        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification, object: nil, queue: .main
        ) { [weak self] note in
            let item = note.object as? AVPlayerItem
            MainActor.assumeIsolated {
                guard let self, item === self.player.currentItem else { return }
                self.next()
            }
        })
        observers.append(center.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.output = AudioOutput.current }
        })
        observers.append(center.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] note in
            let info = note.userInfo
            MainActor.assumeIsolated { self?.interrupted(info) }
        })
    }

    private func controlStatusChanged() {
        guard player.currentItem != nil else { return }
        isPlaying = player.timeControlStatus != .paused
        isBuffering = player.timeControlStatus == .waitingToPlayAtSpecifiedRate
        updateNowPlaying()
    }

    private func interrupted(_ info: [AnyHashable: Any]?) {
        guard
            let rawType = info?[AVAudioSessionInterruptionTypeKey] as? UInt,
            AVAudioSession.InterruptionType(rawValue: rawType) == .ended,
            let rawOptions = info?[AVAudioSessionInterruptionOptionKey] as? UInt,
            AVAudioSession.InterruptionOptions(rawValue: rawOptions).contains(.shouldResume)
        else { return }
        resume()
    }

    private func activateSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, policy: .longFormAudio)
            try session.setActive(true)
        } catch {
            errorMessage = "Audio could not start: \(error.localizedDescription)"
        }
    }

    private func fetchArtwork(for song: Song) {
        artworkTask?.cancel()
        artwork = nil
        artworkTint = nil
        guard let url = song.artworkURL(size: 544) else { return }
        artworkTask = Task {
            guard
                let response = try? await URLSession.shared.data(from: url),
                !Task.isCancelled,
                let image = UIImage(data: response.0)
            else { return }
            artwork = image
            artworkTint = image.averageColor
            updateNowPlaying()
        }
    }

    private func updateNowPlaying() {
        guard let song = current else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: song.title,
            MPMediaItemPropertyArtist: song.artist,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: elapsed,
            MPNowPlayingInfoPropertyPlaybackRate: player.rate,
        ]
        if let album = song.album { info[MPMediaItemPropertyAlbumTitle] = album }
        if duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = duration }
        if let artwork { info[MPMediaItemPropertyArtwork] = Self.systemArtwork(artwork) }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    nonisolated private static func systemArtwork(_ image: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }

    private func configureRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.resume() }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pause() }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.togglePlayback() }
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.next() }
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.previous() }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let position = event.positionTime
            Task { @MainActor in self?.seek(to: position) }
            return .success
        }
    }
}

struct AudioOutput: Equatable {
    let name: String
    let symbol: String

    @MainActor static var current: AudioOutput {
        guard let port = AVAudioSession.sharedInstance().currentRoute.outputs.first else {
            return AudioOutput(name: UIDevice.current.model, symbol: "iphone")
        }
        switch port.portType {
        case .builtInSpeaker, .builtInReceiver:
            return AudioOutput(name: UIDevice.current.model, symbol: "iphone")
        case .bluetoothA2DP, .bluetoothHFP, .bluetoothLE:
            return AudioOutput(name: port.portName, symbol: "headphones")
        case .headphones, .usbAudio:
            return AudioOutput(name: port.portName, symbol: "headphones")
        case .airPlay:
            return AudioOutput(name: port.portName, symbol: "airplayaudio")
        case .carAudio:
            return AudioOutput(name: port.portName, symbol: "car.fill")
        case .HDMI:
            return AudioOutput(name: port.portName, symbol: "tv")
        default:
            return AudioOutput(name: port.portName, symbol: "speaker.wave.2.fill")
        }
    }
}
