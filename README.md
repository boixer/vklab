# VK Music Lab (iOS Swift / SwiftUI)

Автономный iOS-клиент VK Music Lab без локального Flask-сервера: авторизация через VK OAuth (`oauth.vk.com`), прямые вызовы VK API (`audio.get`, `audio.search`, `audio.getRecommendations`, `audio.getPlaylists`, `audio.add`, `audio.delete`, `users.get`), синхронизированные LRC-тексты (LrcLib, lrc.red, NetEase, Genius) и фоновое воспроизведение через `AVPlayer` + `MPRemoteCommandCenter`.

## Сборка IPA через GitHub Actions
Workflow `.github/workflows/build-ipa.yml` запускается на `macos-15`, генерирует `VKMusicLab.xcodeproj` через `xcodegen` и собирает не подписанный архив в артефакт `VKMusicLab-ipa` (`build/VKMusicLab-unsigned.ipa`). Перед установкой на iPhone подпиши его сертификатом (Ksign / AltStore / Sideloadly / Xcode).
