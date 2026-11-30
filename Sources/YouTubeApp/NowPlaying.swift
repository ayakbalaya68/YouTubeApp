import AppKit
import MediaPlayer

/// Publishes the playing video to the system "Now Playing" (Control Center, media keys, and
/// AirPlay targets such as a HomePod). The web page reports its state via the injected
/// `nowPlayingScript`; remote commands (play / pause / next / previous) are sent back to it.
final class NowPlayingManager {
    private let center = MPNowPlayingInfoCenter.default()
    /// Called with "play", "pause", "toggle", "next" or "previous".
    var onCommand: ((String) -> Void)?

    init() {
        let cc = MPRemoteCommandCenter.shared()
        cc.playCommand.addTarget { [weak self] _ in self?.onCommand?("play"); return .success }
        cc.pauseCommand.addTarget { [weak self] _ in self?.onCommand?("pause"); return .success }
        cc.togglePlayPauseCommand.addTarget { [weak self] _ in self?.onCommand?("toggle"); return .success }
        cc.nextTrackCommand.addTarget { [weak self] _ in self?.onCommand?("next"); return .success }
        cc.previousTrackCommand.addTarget { [weak self] _ in self?.onCommand?("previous"); return .success }
    }

    func update(title: String, artist: String, playing: Bool, time: Double, duration: Double) {
        var info = center.nowPlayingInfo ?? [String: Any]()
        info[MPMediaItemPropertyTitle] = title
        info[MPMediaItemPropertyArtist] = artist
        info[MPNowPlayingInfoPropertyMediaType] = MPNowPlayingInfoMediaType.video.rawValue
        if duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = duration }
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = max(0, time)
        info[MPNowPlayingInfoPropertyPlaybackRate] = playing ? 1.0 : 0.0
        center.nowPlayingInfo = info
        center.playbackState = playing ? .playing : .paused
    }

    func clear() {
        center.nowPlayingInfo = nil
        center.playbackState = .stopped
    }
}
