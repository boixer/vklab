import Foundation

struct VKUserProfile: Codable, Equatable {
    let id: Int
    let firstName: String
    let lastName: String
    let screenName: String?
    let photoURL: String?

    var fullName: String {
        let name = "\(firstName) \(lastName)".trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? "id\(id)" : name
    }

    enum CodingKeys: String, CodingKey {
        case id
        case firstName = "first_name"
        case lastName = "last_name"
        case screenName = "screen_name"
        case photoURL = "photo_200"
    }
}

struct VKTrack: Identifiable, Codable, Equatable {
    let id: String
    let ownerId: Int
    let audioId: Int
    let artist: String
    let title: String
    let duration: Int
    var url: String
    let accessKey: String
    let thumb: String
    let albumId: Int?
    let albumTitle: String
    let date: Int
    var unavailable: Bool = false

    var isHLS: Bool {
        url.lowercased().contains(".m3u8")
    }
}

struct VKPlaylist: Identifiable, Codable, Equatable {
    let id: String
    let ownerId: Int
    let playlistId: Int
    let title: String
    let count: Int
    let thumb: String
    let accessKey: String
    let isAlbum: Bool
}

struct LyricLine: Identifiable, Equatable {
    let id = UUID()
    let time: TimeInterval
    let text: String
}

enum LyricsProvider: String, CaseIterable, Identifiable {
    case auto
    case lrclib
    case lrcRed = "lrc_red"
    case netease
    case genius

    var id: String { rawValue }

    var title: String {
        switch self {
        case .auto: return "Авто"
        case .lrclib: return "LrcLib"
        case .lrcRed: return "lrc.red"
        case .netease: return "NetEase Cloud Music"
        case .genius: return "Genius"
        }
    }

    var subtitle: String {
        switch self {
        case .auto: return "Лучший синхронизированный текст"
        case .lrclib: return "Синхронизированные LRC из базы сообщества"
        case .lrcRed: return "База LRC с таймингами"
        case .netease: return "Синхронизация для зарубежных и азиатских треков"
        case .genius: return "Ссылка на текст от пользователей"
        }
    }
}

struct LyricsResult: Equatable {
    let synced: String?
    let plain: String?
    let source: String?
    let geniusURL: String?
}

enum VKClientPreset: String, CaseIterable, Identifiable {
    case vkAndroid = "vk"
    case kateMobile = "kate"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .vkAndroid: return "VK Android"
        case .kateMobile: return "Kate Mobile"
        }
    }

    var clientId: String {
        switch self {
        case .vkAndroid: return "2274003"
        case .kateMobile: return "2685278"
        }
    }

    var clientSecret: String {
        switch self {
        case .vkAndroid: return "hHbZxrka2uZ6jB1inYsH"
        case .kateMobile: return "lxhD8OD7dMsqtXIm5IUY"
        }
    }

    var userAgent: String {
        switch self {
        case .vkAndroid:
            return "VKAndroidApp/4.13.1-1206 (Android 4.4.3; SDK 19; armeabi; ; ru)"
        case .kateMobile:
            return "KateMobileAndroid/56 lite-460 (Android 4.4.2; SDK 19; x86; unknown Android SDK built for x86; en)"
        }
    }
}

struct AuthChallenge: Equatable {
    let message: String
    let need2FA: Bool
    let needFlashCall: Bool
    let validationType: String?
    let captchaSid: String?
    let captchaImg: String?
}
