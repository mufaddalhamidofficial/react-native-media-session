import Foundation
import MediaPlayer
import AVFoundation

/// Ordered listener storage where each listener can be removed individually.
private final class Listeners<Callback> {
    private var entries: [(id: Int, callback: Callback)] = []
    private var nextId = 0

    var isEmpty: Bool { entries.isEmpty }
    var callbacks: [Callback] { entries.map { $0.callback } }

    func add(_ callback: Callback) -> Int {
        nextId += 1
        entries.append((id: nextId, callback: callback))
        return nextId
    }

    func remove(_ id: Int) {
        entries.removeAll { $0.id == id }
    }

    func removeAll() {
        entries.removeAll()
    }
}

class MediaSession: HybridMediaSessionSpec {

    // MARK: - Listener storage

    private let playListeners = Listeners<() -> Void>()
    private let pauseListeners = Listeners<() -> Void>()
    private let stopListeners = Listeners<() -> Void>()
    private let nextListeners = Listeners<() -> Void>()
    private let previousListeners = Listeners<() -> Void>()
    private let seekListeners = Listeners<(Double) -> Void>()
    private var commandTargets: [Any] = []

    // MARK: - Init

    override init() {
        super.init()
        configureAudioSession()
        setupRemoteCommands()
    }

    // MARK: - Audio Session

    private func configureAudioSession() {
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            print("[MediaSession] Failed to configure audio session: \(error)")
        }
    }

    // MARK: - Remote Commands

    private func setupRemoteCommands() {
        let commandCenter = MPRemoteCommandCenter.shared()

        let playTarget = commandCenter.playCommand.addTarget { [weak self] _ in
            self?.playListeners.callbacks.forEach { $0() }
            return .success
        }
        commandCenter.playCommand.isEnabled = false
        commandTargets.append(playTarget)

        let pauseTarget = commandCenter.pauseCommand.addTarget { [weak self] _ in
            self?.pauseListeners.callbacks.forEach { $0() }
            return .success
        }
        commandCenter.pauseCommand.isEnabled = false
        commandTargets.append(pauseTarget)

        let stopTarget = commandCenter.stopCommand.addTarget { [weak self] _ in
            self?.stopListeners.callbacks.forEach { $0() }
            return .success
        }
        commandCenter.stopCommand.isEnabled = false
        commandTargets.append(stopTarget)

        let nextTarget = commandCenter.nextTrackCommand.addTarget { [weak self] _ in
            self?.nextListeners.callbacks.forEach { $0() }
            return .success
        }
        commandCenter.nextTrackCommand.isEnabled = false
        commandTargets.append(nextTarget)

        let prevTarget = commandCenter.previousTrackCommand.addTarget { [weak self] _ in
            self?.previousListeners.callbacks.forEach { $0() }
            return .success
        }
        commandCenter.previousTrackCommand.isEnabled = false
        commandTargets.append(prevTarget)

        let seekTarget = commandCenter.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let positionEvent = event as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            self?.seekListeners.callbacks.forEach { $0(positionEvent.positionTime) }
            return .success
        }
        commandCenter.changePlaybackPositionCommand.isEnabled = false
        commandTargets.append(seekTarget)
    }

    // MARK: - Now Playing

    func updateNowPlaying(info: NowPlayingInfo) throws {
        var nowPlayingInfo: [String: Any] = [
            MPMediaItemPropertyTitle: info.title,
            MPMediaItemPropertyArtist: info.artist,
            MPMediaItemPropertyAlbumTitle: info.album,
            MPMediaItemPropertyPlaybackDuration: info.duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: info.elapsedTime,
            MPNowPlayingInfoPropertyPlaybackRate: info.speed,
        ]

        MPNowPlayingInfoCenter.default().nowPlayingInfo = nowPlayingInfo

        if !info.artwork.isEmpty {
            loadArtwork(from: info.artwork) { artwork in
                if let artwork = artwork {
                    nowPlayingInfo[MPMediaItemPropertyArtwork] = artwork
                    MPNowPlayingInfoCenter.default().nowPlayingInfo = nowPlayingInfo
                }
            }
        }
    }

    // MARK: - Playback State

    func updatePlaybackState(state: PlaybackState, elapsedTime: Double, speed: Double) throws {
        var nowPlayingInfo = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
        nowPlayingInfo[MPNowPlayingInfoPropertyElapsedPlaybackTime] = elapsedTime
        nowPlayingInfo[MPNowPlayingInfoPropertyPlaybackRate] = state == .playing ? speed : 0.0
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nowPlayingInfo
    }

    // MARK: - Reset

    func reset() throws {
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil

        let commandCenter = MPRemoteCommandCenter.shared()
        commandCenter.playCommand.isEnabled = false
        commandCenter.pauseCommand.isEnabled = false
        commandCenter.stopCommand.isEnabled = false
        commandCenter.nextTrackCommand.isEnabled = false
        commandCenter.previousTrackCommand.isEnabled = false
        commandCenter.changePlaybackPositionCommand.isEnabled = false

        playListeners.removeAll()
        pauseListeners.removeAll()
        stopListeners.removeAll()
        nextListeners.removeAll()
        previousListeners.removeAll()
        seekListeners.removeAll()
    }

    // MARK: - Listener Registration

    /// Adds `callback`, enables `command` and returns a function removing only this callback.
    /// The command is disabled again once its last listener is removed, so the
    /// lock screen never shows a button that does nothing.
    private func subscribe<Callback>(
        _ callback: Callback,
        to listeners: Listeners<Callback>,
        command: MPRemoteCommand
    ) -> () -> Void {
        let id = listeners.add(callback)
        command.isEnabled = true
        return {
            listeners.remove(id)
            command.isEnabled = !listeners.isEmpty
        }
    }

    func onRemotePlay(callback: @escaping () -> Void) throws -> (() -> Void) {
        return subscribe(callback, to: playListeners, command: MPRemoteCommandCenter.shared().playCommand)
    }

    func onRemotePause(callback: @escaping () -> Void) throws -> (() -> Void) {
        return subscribe(callback, to: pauseListeners, command: MPRemoteCommandCenter.shared().pauseCommand)
    }

    func onRemoteStop(callback: @escaping () -> Void) throws -> (() -> Void) {
        return subscribe(callback, to: stopListeners, command: MPRemoteCommandCenter.shared().stopCommand)
    }

    func onRemoteNextTrack(callback: @escaping () -> Void) throws -> (() -> Void) {
        return subscribe(callback, to: nextListeners, command: MPRemoteCommandCenter.shared().nextTrackCommand)
    }

    func onRemotePreviousTrack(callback: @escaping () -> Void) throws -> (() -> Void) {
        return subscribe(callback, to: previousListeners, command: MPRemoteCommandCenter.shared().previousTrackCommand)
    }

    func onRemoteSeek(callback: @escaping (_ position: Double) -> Void) throws -> (() -> Void) {
        return subscribe(callback, to: seekListeners, command: MPRemoteCommandCenter.shared().changePlaybackPositionCommand)
    }

    // MARK: - Artwork Loading

    private func loadArtwork(from source: String, completion: @escaping (MPMediaItemArtwork?) -> Void) {
        if source.hasPrefix("http://") || source.hasPrefix("https://") {
            guard let url = URL(string: source) else {
                completion(nil)
                return
            }
            URLSession.shared.dataTask(with: url) { data, _, error in
                guard let data = data, error == nil, let image = UIImage(data: data) else {
                    completion(nil)
                    return
                }
                let artwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
                DispatchQueue.main.async {
                    completion(artwork)
                }
            }.resume()
        } else {
            guard let image = UIImage(contentsOfFile: source) else {
                completion(nil)
                return
            }
            let artwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
            completion(artwork)
        }
    }
}
