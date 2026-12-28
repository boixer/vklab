import Foundation
import AVFoundation
import MediaPlayer
import Combine

@MainActor
final class PlayerManager: ObservableObject {
    static let shared = PlayerManager()

    @Published var tracks: [VKTrack] = []
    @Published var playlists: [VKPlaylist] = []
    @Published var waveTracks: [VKTrack] = []
    @Published var queue: [VKTrack] = []
    @Published var queueIndex: Int = -1
    @Published var currentTrack: VKTrack?
    @Published var isPlaying: Bool = false
    @Published var currentTime: TimeInterval = 0
    @Published var duration: TimeInterval = 0
    @Published var isShuffle: Bool = false
    @Published var repeatMode: Int = 0 // 0 off, 1 all, 2 one
    @Published var lyricsProvider: LyricsProvider = .auto
    @Published var lyricLines: [LyricLine] = []
    @Published var plainLyrics: String?
    @Published var lyricsSource: String?
    @Published var geniusURL: URL?
    @Published var activeLyricIndex: Int = -1
    @Published var profile: VKUserProfile?
    @Published var isAuthorized: Bool = false
    @Published var authChallenge: AuthChallenge?
    @Published var statusMessage: String?
    @Published var errorMessage: String?

    private var player: AVPlayer?
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var tokenStorageKey = "vkmusiclab.token"
    private var presetStorageKey = "vkmusiclab.preset"

    init() {
        configureAudioSession()
        setupRemoteCommands()
        restoreSession()
    }

    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, options: [])
        try? session.setActive(true)
    }

    private func setupRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.resume() }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pause() }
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
    }

    func restoreSession() {
        guard let token = UserDefaults.standard.string(forKey: tokenStorageKey), !token.isEmpty else {
            isAuthorized = false
            return
        }
        let presetRaw = UserDefaults.standard.string(forKey: presetStorageKey) ?? VKClientPreset.vkAndroid.rawValue
        let preset = VKClientPreset(rawValue: presetRaw) ?? .vkAndroid
        Task {
            await VKService.shared.configure(token: token, userAgent: preset.userAgent)
            isAuthorized = true
            await refreshAll()
        }
    }

    func login(preset: VKClientPreset, login: String, password: String, code: String? = nil, captchaSid: String? = nil, captchaKey: String? = nil) async {
        errorMessage = nil
        authChallenge = nil
        do {
            let token = try await VKService.shared.login(
                preset: preset,
                login: login,
                password: password,
                code: code,
                captchaSid: captchaSid,
                captchaKey: captchaKey
            )
            UserDefaults.standard.set(token, forKey: tokenStorageKey)
            UserDefaults.standard.set(preset.rawValue, forKey: presetStorageKey)
            isAuthorized = true
            await refreshAll()
        } catch let err as VKServiceError {
            if case .challenge(let ch) = err {
                authChallenge = ch
            }
            errorMessage = err.localizedDescription
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func saveManualToken(_ raw: String) async {
        errorMessage = nil
        guard let token = VKService.extractToken(from: raw) else {
            errorMessage = VKServiceError.invalidTokenFormat.localizedDescription
            return
        }
        let preset = VKClientPreset.vkAndroid
        await VKService.shared.configure(token: token, userAgent: preset.userAgent)
        do {
            let prof = try await VKService.shared.fetchProfile()
            UserDefaults.standard.set(token, forKey: tokenStorageKey)
            UserDefaults.standard.set(preset.rawValue, forHTTPHeaderField: presetStorageKey)
            profile = prof
            isAuthorized = true
            await refreshAll()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func logout() {
        UserDefaults.standard.removeObject(forKey: tokenStorageKey)
        player?.pause()
        player = nil
        currentTrack = nil
        profile = nil
        tracks = []
        playlists = []
        waveTracks = []
        isAuthorized = false
    }

    func refreshAll() async {
        do {
            profile = try await VKService.shared.fetchProfile()
            tracks = try await VKService.shared.fetchLibrary()
            playlists = (try? await VKService.shared.fetchPlaylists()) ?? []
            if waveTracks.isEmpty {
                await loadWave()
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func loadWave() async {
        let pool = tracks.filter { !$0.url.isEmpty }.prefix(5).map(\.id)
        guard !pool.isEmpty else { return }
        waveTracks = (try? await VKService.shared.fetchRecommendations(seeds: Array(pool))) ?? []
    }

    func search(query: String) async -> [VKTrack] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        return (try? await VKService.shared.searchAudio(query: q)) ?? []
    }

    func loadPlaylistTracks(_ playlist: VKPlaylist) async -> [VKTrack] {
        (try? await VKService.shared.fetchPlaylistTracks(playlist: playlist)) ?? []
    }

    func addToVKLibrary(_ track: VKTrack) async {
        do {
            try await VKService.shared.addToLibrary(track: track)
            statusMessage = "Добавлено в VK: \(track.title)"
            tracks = try await VKService.shared.fetchLibrary()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func removeFromVKLibrary(_ track: VKTrack) async {
        do {
            try await VKService.shared.removeFromLibrary(track: track)
            statusMessage = "Удалено из VK: \(track.title)"
            tracks = try await VKService.shared.fetchLibrary()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func play(track: VKTrack, in list: [VKTrack]? = nil) {
        if let list, !list.isEmpty {
            queue = list
        } else if !queue.contains(where: { $0.id == track.id }) {
            queue.append(track)
        }
        queueIndex = queue.firstIndex(where: { $0.id == track.id }) ?? 0
        currentTrack = track
        errorMessage = nil
        updateNowPlayingInfo()

        Task {
            var streamURL = track.url
            if streamURL.isEmpty {
                streamURL = (try? await VKService.shared.refreshAudioURL(track: track)) ?? ""
            }
            guard let url = URL(string: streamURL), !streamURL.isEmpty else {
                errorMessage = "Недоступный поток для \(track.title)"
                return
            }
            startPlayer(url: url)
            await loadLyrics(for: track)
        }
    }

    private func startPlayer(url: URL) {
        if let observer = timeObserver {
            player?.removeTimeObserver(observer)
            timeObserver = nil
        }
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            endObserver = nil
        }

        let item = AVPlayerItem(url: url)
        let p = AVPlayer(playerItem: item)
        self.player = p

        timeObserver = p.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.2, preferredTimescale: 600), queue: .main) { [weak self] time in
            Task { @MainActor in
                guard let self else { return }
                let sec = time.seconds.isFinite ? max(0, time.seconds) : 0
                self.currentTime = sec
                if let dur = self.player?.currentItem?.duration.seconds, dur.isFinite, dur > 0 {
                    self.duration = dur
                }
                self.syncLyrics(time: sec)
            }
        }

        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.handleTrackEnded()
            }
        }

        p.play()
        isPlaying = true
        updateNowPlayingInfo()
    }

    func togglePlayPause() {
        isPlaying ? pause() : resume()
    }

    func pause() {
        player?.pause()
        isPlaying = false
        updateNowPlayingInfo()
    }

    func resume() {
        if player == nil, let t = currentTrack {
            play(track: t)
            return
        }
        player?.play()
        isPlaying = true
        updateNowPlayingInfo()
    }

    func seek(to seconds: TimeInterval) {
        player?.seek(to: CMTime(seconds: max(0, seconds), preferredTimescale: 600))
        currentTime = seconds
    }

    private func handleTrackEnded() {
        if repeatMode == 2, let t = currentTrack {
            play(track: t)
        } else {
            next(auto: true)
        }
    }

    func next(auto: Bool = false) {
        guard !queue.isEmpty else { return }
        let idx: Int
        if isShuffle {
            idx = Int.random(in: 0..<queue.count)
        } else {
            let candidate = queueIndex + 1
            if candidate >= queue.count {
                if repeatMode == 1 || !auto {
                    idx = 0
                } else {
                    isPlaying = false
                    return
                }
            } else {
                idx = candidate
            }
        }
        play(track: queue[idx], in: queue)
    }

    func previous() {
        guard !queue.isEmpty else { return }
        if currentTime > 3, let t = currentTrack {
            play(track: t, in: queue)
            return
        }
        let idx = (queueIndex - 1 + queue.count) % queue.count
        play(track: queue[idx], in: queue)
    }

    func setLyricsProvider(_ provider: LyricsProvider) {
        lyricsProvider = provider
        if let t = currentTrack {
            Task { await loadLyrics(for: t) }
        }
    }

    func loadLyrics(for track: VKTrack) async {
        let res = await LyricsService.shared.fetchLyrics(artist: track.artist, title: track.title, provider: lyricsProvider)
        lyricsSource = res.source
        geniusURL = res.geniusURL.flatMap(URL.init(string:))
        plainLyrics = res.plain
        if let synced = res.synced {
            lyricLines = LyricsService.parseLRC(synced)
        } else {
            lyricLines = []
        }
        activeLyricIndex = -1
        syncLyrics(time: currentTime)
    }

    private func syncLyrics(time: TimeInterval) {
        guard !lyricLines.isEmpty else { return }
        var found = -1
        for i in lyricLines.indices {
            let start = lyricLines[i].time
            let end = i + 1 < lyricLines.count ? lyricLines[i + 1].time : .infinity
            if time >= start && time < end {
                found = i
                break
            }
        }
        if found != -1 && found != activeLyricIndex {
            activeLyricIndex = found
        }
    }

    private func updateNowPlayingInfo() {
        guard let t = currentTrack else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: t.title,
            MPMediaItemPropertyArtist: t.artist,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0
        ]
        if t.duration > 0 {
            info[MPMediaItemPropertyPlaybackDuration] = t.duration
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}
