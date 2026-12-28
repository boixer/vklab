import Foundation

actor LyricsService {
    static let shared = LyricsService()

    func fetchLyrics(artist: String, title: String, provider: LyricsProvider) async -> LyricsResult {
        let geniusURL = provider == .auto || provider == .genius ? await fetchGeniusURL(artist: artist, title: title) : nil

        let order: [LyricsProvider] = provider == .auto ? [.lrclib, .lrcRed, .netease] : [provider]
        for p in order {
            switch p {
            case .lrclib:
                if let res = await fetchLRCLib(artist: artist, title: title) {
                    return LyricsResult(synced: res.synced, plain: res.plain, source: "LrcLib", geniusURL: geniusURL)
                }
            case .lrcRed:
                if let synced = await fetchLrcRed(artist: artist, title: title) {
                    return LyricsResult(synced: synced, plain: nil, source: "lrc.red", geniusURL: geniusURL)
                }
            case .netease:
                if let res = await fetchNetEase(artist: artist, title: title) {
                    return LyricsResult(synced: res.synced, plain: res.plain, source: "NetEase Cloud Music", geniusURL: geniusURL)
                }
            case .genius:
                return LyricsResult(synced: nil, plain: nil, source: "Genius", geniusURL: geniusURL)
            case .auto:
                break
            }
        }
        return LyricsResult(synced: nil, plain: nil, source: nil, geniusURL: geniusURL)
    }

    static func parseLRC(_ raw: String) -> [LyricLine] {
        var out: [LyricLine] = []
        let pattern = #"\[(\d+):(\d+(?:\.\d+)?)\]"#
        let regex = try? NSRegularExpression(pattern: pattern)

        for line in raw.components(separatedBy: .newlines) {
            let ns = line as NSString
            let matches = regex?.matches(in: line, range: NSRange(location: 0, length: ns.length)) ?? []
            guard !matches.isEmpty else { continue }
            var times: [TimeInterval] = []
            for m in matches {
                let minStr = ns.substring(with: m.range(at: 1))
                let secStr = ns.substring(with: m.range(at: 2))
                if let mins = Double(minStr), let secs = Double(secStr) {
                    times.append(mins * 60 + secs)
                }
            }
            let text = (regex?.stringByReplacingMatches(in: line, range: NSRange(location: 0, length: ns.length), withTemplate: "") ?? line)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            for t in times {
                out.append(LyricLine(time: t, text: text))
            }
        }
        return out.sorted { $0.time < $1.time }
    }

    private func fetchLRCLib(artist: String, title: String) async -> (synced: String?, plain: String?)? {
        var comps = URLComponents(string: "https://lrclib.net/api/get")!
        comps.queryItems = [
            URLQueryItem(name: "artist_name", value: artist),
            URLQueryItem(name: "track_name", value: title)
        ]
        var req = URLRequest(url: comps.url!)
        req.setValue("VKMusicLab-iOS/1.0", forHTTPHeaderField: "User-Agent")
        if let (data, resp) = try? await URLSession.shared.data(for: req),
           (resp as? HTTPURLResponse)?.statusCode == 200,
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let synced = obj["syncedLyrics"] as? String
            let plain = obj["plainLyrics"] as? String
            if synced != nil || plain != nil { return (synced, plain) }
        }
        return nil
    }

    private func fetchLrcRed(artist: String, title: String) async -> String? {
        var comps = URLComponents(string: "https://lrc.red/api/search")!
        comps.queryItems = [URLQueryItem(name: "q", value: "\(artist) \(title)")]
        guard let (data, _) = try? await URLSession.shared.data(from: comps.url!) else { return nil }
        if let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
            for it in arr {
                if let lrc = (it["lyrics"] as? String) ?? (it["syncedLyrics"] as? String), lrc.contains("[") {
                    return lrc
                }
            }
        }
        return nil
    }

    private func fetchNetEase(artist: String, title: String) async -> (synced: String?, plain: String?)? {
        var comps = URLComponents(string: "https://music.163.com/api/search/get/web")!
        comps.queryItems = [
            URLQueryItem(name: "s", value: "\(artist) \(title)"),
            URLQueryItem(name: "type", value: "1"),
            URLQueryItem(name: "limit", value: "1")
        ]
        var req = URLRequest(url: comps.url!)
        req.setValue("https://music.163.com/", forHTTPHeaderField: "Referer")
        guard let (data, _) = try? await URLSession.shared.data(for: req),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let result = root["result"] as? [String: Any],
              let songs = result["songs"] as? [[String: Any]],
              let songId = songs.first?["id"] else { return nil }

        var lrcComps = URLComponents(string: "https://music.163.com/api/song/lyric")!
        lrcComps.queryItems = [
            URLQueryItem(name: "id", value: "\(songId)"),
            URLQueryItem(name: "lv", value: "1")
        ]
        var lrcReq = URLRequest(url: lrcComps.url!)
        lrcReq.setValue("https://music.163.com/", forHTTPHeaderField: "Referer")
        guard let (lData, _) = try? await URLSession.shared.data(for: lrcReq),
              let lRoot = try? JSONSerialization.jsonObject(with: lData) as? [String: Any],
              let lrcObj = lRoot["lrc"] as? [String: Any],
              let lyric = lrcObj["lyric"] as? String, !lyric.isEmpty else { return nil }
        return (lyric.contains("[") ? lyric : nil, lyric)
    }

    private func fetchGeniusURL(artist: String, title: String) async -> URL? {
        var comps = URLComponents(string: "https://genius.com/api/search/multi")!
        comps.queryItems = [URLQueryItem(name: "q", value: "\(artist) \(title)")]
        guard let (data, _) = try? await URLSession.shared.data(from: comps.url!),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let resp = root["response"] as? [String: Any],
              let sections = resp["sections"] as? [[String: Any]] else { return nil }
        for sec in sections where (sec["type"] as? String) == "song" {
            if let hits = sec["hits"] as? [[String: Any]],
               let res = hits.first?["result"] as? [String: Any],
               let rawURL = res["url"] as? String {
                return URL(string: rawURL)
            }
        }
        return nil
    }
}
