import Foundation

enum VKServiceError: LocalizedError {
    case missingToken
    case invalidTokenFormat
    case apiError(code: Int, message: String)
    case network(String)
    case challenge(AuthChallenge)

    var errorDescription: String? {
        switch self {
        case .missingToken:
            return "Не задан access_token"
        case .invalidTokenFormat:
            return "Не удалось извлечь access_token"
        case .apiError(let code, let message):
            return "VK API \(code): \(message)"
        case .network(let msg):
            return msg
        case .challenge(let ch):
            return ch.message
        }
    }
}

actor VKService {
    static let shared = VKService()

    private var token: String?
    private var userAgent: String = VKClientPreset.vkAndroid.userAgent

    private let session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 25
        cfg.timeoutIntervalForResource = 60
        return URLSession(configuration: cfg)
    }()

    func configure(token: String?, userAgent: String?) {
        self.token = token?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let userAgent, !userAgent.isEmpty {
            self.userAgent = userAgent
        }
    }

    static func extractToken(from raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.contains("access_token="),
           let comps = URLComponents(string: trimmed) {
            let items = (comps.queryItems ?? []) + (URLComponents(string: "https://x.local?" + (comps.fragment ?? ""))?.queryItems ?? [])
            if let t = items.first(where: { $0.name == "access_token" })?.value, !t.isEmpty {
                return t
            }
        }
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-.")
        if trimmed.count >= 20, trimmed.unicodeScalars.allSatisfy({ allowed.contains($0) }) {
            return trimmed
        }
        return nil
    }

    func login(
        preset: VKClientPreset,
        login: String,
        password: String,
        code: String? = nil,
        captchaSid: String? = nil,
        captchaKey: String? = nil
    ) async throws -> String {
        var comps = URLComponents(string: "https://oauth.vk.com/token")!
        var query: [URLQueryItem] = [
            URLQueryItem(name: "grant_type", value: "password"),
            URLQueryItem(name: "client_id", value: preset.clientId),
            URLQueryItem(name: "client_secret", value: preset.clientSecret),
            URLQueryItem(name: "username", value: login.trimmingCharacters(in: .whitespacesAndNewlines)),
            URLQueryItem(name: "password", value: password),
            URLQueryItem(name: "scope", value: "audio,offline"),
            URLQueryItem(name: "2fa_supported", value: "1"),
            URLQueryItem(name: "force_sms", value: "1"),
            URLQueryItem(name: "v", value: "5.131")
        ]
        if let code, !code.trimmingCharacters(in: .whitespaces).isEmpty {
            query.append(URLQueryItem(name: "code", value: code.trimmingCharacters(in: .whitespaces)))
        }
        if let captchaSid, !captchaSid.isEmpty, let captchaKey, !captchaKey.isEmpty {
            query.append(URLQueryItem(name: "captcha_sid", value: captchaSid))
            query.append(URLQueryItem(name: "captcha_key", value: captchaKey))
        }
        comps.queryItems = query

        var req = URLRequest(url: comps.url!)
        req.httpMethod = "POST"
        req.setValue(preset.userAgent, forHTTPHeaderField: "User-Agent")

        let (data, _) = try await session.data(for: req)
        let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]

        if let accessToken = json["access_token"] as? String, !accessToken.isEmpty {
            self.token = accessToken
            self.userAgent = preset.userAgent
            return accessToken
        }

        let err = json["error"] as? String ?? ""
        let desc = json["error_description"] as? String ?? ""

        if err == "need_validation" {
            let vtype = json["validation_type"] as? String ?? "sms"
            if let sid = json["validation_sid"] {
                var vr = URLRequest(url: URL(string: "https://api.vk.com/method/auth.validatePhone")!)
                vr.httpMethod = "POST"
                vr.setValue(preset.userAgent, forHTTPHeaderField: "User-Agent")
                vr.httpBody = "sid=\(sid)&v=5.131".data(using: .utf8)
                _ = try? await session.data(for: vr)
            }
            throw VKServiceError.challenge(AuthChallenge(
                message: desc.isEmpty ? "Нужно подтверждение входа" : desc,
                need2FA: true,
                needFlashCall: vtype.contains("call"),
                validationType: vtype,
                captchaSid: nil,
                captchaImg: nil
            ))
        }

        if err == "need_captcha" {
            let sid = String(describing: json["captcha_sid"] ?? "")
            let img = (json["captcha_img"] as? String) ?? (json["redirect_uri"] as? String)
            throw VKServiceError.challenge(AuthChallenge(
                message: "Введи символы с капчи",
                need2FA: false,
                needFlashCall: false,
                validationType: nil,
                captchaSid: sid,
                captchaImg: img
            ))
        }

        if err == "invalid_request" {
            let vtype = json["validation_type"] as? String ?? ""
            throw VKServiceError.challenge(AuthChallenge(
                message: desc.isEmpty ? "Неверный код" : desc,
                need2FA: true,
                needFlashCall: vtype.contains("call"),
                validationType: vtype,
                captchaSid: nil,
                captchaImg: nil
            ))
        }

        if err == "invalid_client" {
            throw VKServiceError.network("Неверный логин или пароль")
        }

        throw VKServiceError.network(err.isEmpty ? "Ответ VK: \(json)" : "\(err): \(desc)")
    }

    private func callMethod(_ method: String, params: [String: String] = [:]) async throws -> Any {
        guard let token, !token.isEmpty else { throw VKServiceError.missingToken }
        var req = URLRequest(url: URL(string: "https://api.vk.com/method/\(method)")!)
        req.httpMethod = "POST"
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")

        var bodyParams = params
        bodyParams["access_token"] = token
        bodyParams["v"] = "5.131"
        let encoded = bodyParams.map { key, val in
            "\(encodeForm(key))=\(encodeForm(val))"
        }.joined(separator: "&")
        req.httpBody = encoded.data(using: .utf8)

        let (data, _) = try await session.data(for: req)
        let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        if let err = root["error"] as? [String: Any] {
            let code = err["error_code"] as? Int ?? -1
            let msg = err["error_msg"] as? String ?? "Unknown error"
            throw VKServiceError.apiError(code: code, message: msg)
        }
        return root["response"] ?? [:]
    }

    private func encodeForm(_ s: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "+&=")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    func fetchProfile() async throws -> VKUserProfile {
        let resp = try await callMethod("users.get", params: ["fields": "photo_200,photo_100,screen_name"])
        guard let arr = resp as? [[String: Any]], let u = arr.first else {
            throw VKServiceError.network("Пустой ответ users.get")
        }
        let photo = (u["photo_200"] as? String) ?? (u["photo_100"] as? String)
        return VKUserProfile(
            id: u["id"] as? Int ?? 0,
            firstName: u["first_name"] as? String ?? "",
            lastName: u["last_name"] as? String ?? "",
            screenName: u["screen_name"] as? String,
            photoURL: photo
        )
    }

    func fetchLibrary() async throws -> [VKTrack] {
        var all: [VKTrack] = []
        var offset = 0
        while offset <= 6000 {
            let resp = try await callMethod("audio.get", params: ["count": "200", "offset": "\(offset)"])
            let dict = resp as? [String: Any] ?? [:]
            let items = dict["items"] as? [[String: Any]] ?? []
            all.append(contentsOf: items.compactMap(Self.parseTrack))
            if items.count < 100 { break }
            offset += items.count
        }
        return all
    }

    func refreshAudioURL(track: VKTrack) async throws -> String {
        let ref = track.accessKey.isEmpty ? track.id : "\(track.id)_\(track.accessKey)"
        let resp = try await callMethod("audio.getById", params: ["audios": ref])
        let items: [[String: Any]]
        if let arr = resp as? [[String: Any]] {
            items = arr
        } else if let dict = resp as? [String: Any] {
            items = dict["items"] as? [[String: Any]] ?? []
        } else {
            items = []
        }
        guard let first = items.first, let parsed = Self.parseTrack(first), !parsed.url.isEmpty else {
            throw VKServiceError.network("VK не вернул ссылку на поток")
        }
        return parsed.url
    }

    func searchAudio(query: String, offset: Int = 0) async throws -> [VKTrack] {
        let resp = try await callMethod("audio.search", params: ["q": query, "count": "50", "offset": "\(offset)", "sort": "2"])
        let dict = resp as? [String: Any] ?? [:]
        let items = dict["items"] as? [[String: Any]] ?? []
        return items.compactMap(Self.parseTrack)
    }

    func fetchRecommendations(seeds: [String], offset: Int = 0) async throws -> [VKTrack] {
        let resp = try await callMethod("audio.getRecommendations", params: [
            "target_audios": seeds.joined(separator: ","),
            "count": "50",
            "offset": "\(offset)"
        ])
        let dict = resp as? [String: Any] ?? [:]
        let items = dict["items"] as? [[String: Any]] ?? []
        return items.compactMap(Self.parseTrack)
    }

    func fetchPlaylists() async throws -> [VKPlaylist] {
        let resp = try await callMethod("audio.getPlaylists", params: ["count": "100", "offset": "0"])
        let dict = resp as? [String: Any] ?? [:]
        let items = dict["items"] as? [[String: Any]] ?? []
        return items.compactMap { p in
            guard let ownerId = p["owner_id"] as? Int else { return nil }
            let plId = (p["id"] as? Int) ?? (p["playlist_id"] as? Int) ?? 0
            let title = p["title"] as? String ?? "Без названия"
            let count = p["count"] as? Int ?? 0
            let key = p["access_key"] as? String ?? ""
            var thumb = ""
            if let photo = p["photo"] as? [String: Any] {
                thumb = (photo["photo_300"] as? String) ?? (photo["photo_600"] as? String) ?? ""
            }
            let isAlbum = (p["type"] as? Int) == 2 || title.lowercased().contains("альбом")
            return VKPlaylist(
                id: "\(ownerId)_\(plId)",
                ownerId: ownerId,
                playlistId: plId,
                title: title,
                count: count,
                thumb: thumb,
                accessKey: key,
                isAlbum: isAlbum
            )
        }
    }

    func fetchPlaylistTracks(playlist: VKPlaylist) async throws -> [VKTrack] {
        var params: [String: String] = ["count": "200", "owner_id": "\(playlist.ownerId)"]
        if playlist.isAlbum {
            params["album_id"] = "\(playlist.playlistId)"
        } else {
            params["playlist_id"] = "\(playlist.playlistId)"
        }
        if !playlist.accessKey.isEmpty {
            params["access_key"] = playlist.accessKey
        }
        let resp = try await callMethod("audio.get", params: params)
        let dict = resp as? [String: Any] ?? [:]
        let items = dict["items"] as? [[String: Any]] ?? []
        return items.compactMap(Self.parseTrack)
    }

    func addToLibrary(track: VKTrack) async throws {
        var params: [String: String] = [
            "owner_id": "\(track.ownerId)",
            "audio_id": "\(track.audioId)"
        ]
        if !track.accessKey.isEmpty {
            params["access_key"] = track.accessKey
        }
        _ = try await callMethod("audio.add", params: params)
    }

    func removeFromLibrary(track: VKTrack) async throws {
        _ = try await callMethod("audio.delete", params: [
            "owner_id": "\(track.ownerId)",
            "audio_id": "\(track.audioId)"
        ])
    }

    static func parseTrack(_ item: [String: Any]) -> VKTrack? {
        guard let ownerId = item["owner_id"] as? Int, let audioId = item["id"] as? Int else {
            return nil
        }
        let album = item["album"] as? [String: Any]
        let thumbDict = album?["thumb"] as? [String: Any]
        let thumb = (thumbDict?["photo_300"] as? String) ?? ""
        return VKTrack(
            id: "\(ownerId)_\(audioId)",
            ownerId: ownerId,
            audioId: audioId,
            artist: item["artist"] as? String ?? "",
            title: item["title"] as? String ?? "",
            duration: item["duration"] as? Int ?? 0,
            url: item["url"] as? String ?? "",
            accessKey: item["access_key"] as? String ?? "",
            thumb: thumb,
            albumId: album?["id"] as? Int,
            albumTitle: album?["title"] as? String ?? "",
            date: item["date"] as? Int ?? 0
        )
    }
}
