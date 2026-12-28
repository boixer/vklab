import SwiftUI

@main
struct VKMusicLabApp: App {
    @StateObject private var player = PlayerManager.shared

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(player)
                .preferredColorScheme(.dark)
        }
    }
}

struct RootView: View {
    @EnvironmentObject var player: PlayerManager

    var body: some View {
        ZStack(alignment: .bottom) {
            if player.isAuthorized {
                TabView {
                    LibraryView()
                        .tabItem { Label("Медиатека", systemImage: "music.note.list") }
                    WaveView()
                        .tabItem { Label("Волна", systemImage: "waveform") }
                    PlaylistsView()
                        .tabItem { Label("Плейлисты", systemImage: "rectangle.stack") }
                    ProfileSettingsView()
                        .tabItem { Label("Профиль", systemImage: "person.crop.circle") }
                }
            } else {
                AuthView()
            }

            if player.isAuthorized, player.currentTrack != nil {
                MiniPlayerBar()
                    .padding(.bottom, 52)
            }
        }
        .overlay(alignment: .top) {
            if let err = player.errorMessage {
                Text(err)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(.red.opacity(0.9), in: Capsule())
                    .padding(.top, 10)
                    .onTapGesture { player.errorMessage = nil }
            }
        }
    }
}

struct AuthView: View {
    @EnvironmentObject var player: PlayerManager
    @State private var preset: VKClientPreset = .vkAndroid
    @State private var login = ""
    @State private var password = ""
    @State private var code = ""
    @State private var captchaKey = ""
    @State private var manualToken = ""
    @State private var loading = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Вход в VK") {
                    Picker("Клиент", selection: $preset) {
                        ForEach(VKClientPreset.allCases) { p in
                            Text(p.title).tag(p)
                        }
                    }
                    TextField("Телефон или email", text: $login)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.emailAddress)
                    SecureField("Пароль", text: $password)

                    if let ch = player.authChallenge {
                        if ch.need2FA {
                            TextField(ch.needFlashCall ? "Последние 4 цифры звонка" : "Код 2FA", text: $code)
                                .keyboardType(.numberPad)
                        }
                        if ch.captchaSid != nil {
                            if let img = ch.captchaImg, let url = URL(string: img) {
                                AsyncImage(url: url) { phase in
                                    if case .success(let image) = phase {
                                        image.resizable().scaledToFit().frame(height: 80)
                                    }
                                }
                            }
                            TextField("Символы с капчи", text: $captchaKey)
                        }
                    }

                    Button(loading ? "Входим…" : "Войти") {
                        Task {
                            loading = true
                            await player.login(
                                preset: preset,
                                login: login,
                                password: password,
                                code: code,
                                captchaSid: player.authChallenge?.captchaSid,
                                captchaKey: captchaKey
                            )
                            loading = false
                        }
                    }
                    .disabled(loading)
                }

                Section("Или access_token вручную") {
                    TextField("vk1.a... или ссылка с access_token", text: $manualToken)
                        .textInputAutocapitalization(.never)
                    Button("Сохранить токен") {
                        Task {
                            loading = true
                            await player.saveManualToken(manualToken)
                            loading = false
                        }
                    }
                }
            }
            .navigationTitle("VK Music Lab")
        }
    }
}

struct LibraryView: View {
    @EnvironmentObject var player: PlayerManager
    @State private var query = ""
    @State private var searchResults: [VKTrack] = []

    var body: some View {
        NavigationStack {
            List(filteredTracks) { track in
                TrackRow(track: track) {
                    player.play(track: track, in: filteredTracks)
                }
            }
            .navigationTitle("Медиатека")
            .searchable(text: $query, prompt: "Поиск по медиатеке и VK")
            .onChange(of: query) { _, val in
                Task { searchResults = await player.search(query: val) }
            }
            .refreshable { await player.refreshAll() }
        }
    }

    private var filteredTracks: [VKTrack] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return player.tracks }
        let local = player.tracks.filter {
            $0.title.lowercased().contains(q) || $0.artist.lowercased().contains(q)
        }
        return searchResults.isEmpty ? local : local + searchResults.filter { r in !local.contains(where: { $0.id == r.id }) }
    }
}

struct WaveView: View {
    @EnvironmentObject var player: PlayerManager

    var body: some View {
        NavigationStack {
            List(player.waveTracks) { track in
                TrackRow(track: track) {
                    player.play(track: track, in: player.waveTracks)
                }
            }
            .navigationTitle("Моя волна")
            .toolbar {
                Button("Обновить") { Task { await player.loadWave() } }
            }
        }
    }
}

struct PlaylistsView: View {
    @EnvironmentObject var player: PlayerManager

    var body: some View {
        NavigationStack {
            List(player.playlists) { pl in
                NavigationLink(pl.title) {
                    PlaylistDetailView(playlist: pl)
                }
            }
            .navigationTitle("Плейлисты и альбомы")
            .refreshable { await player.refreshAll() }
        }
    }
}

struct PlaylistDetailView: View {
    @EnvironmentObject var player: PlayerManager
    let playlist: VKPlaylist
    @State private var tracks: [VKTrack] = []

    var body: some View {
        List(tracks) { track in
            TrackRow(track: track) {
                player.play(track: track, in: tracks)
            }
        }
        .navigationTitle(playlist.title)
        .task { tracks = await player.loadPlaylistTracks(playlist) }
    }
}

struct ProfileSettingsView: View {
    @EnvironmentObject var player: PlayerManager

    var body: some View {
        NavigationStack {
            List {
                if let prof = player.profile {
                    Section("Аккаунт VK") {
                        HStack(spacing: 12) {
                            AsyncImage(url: URL(string: prof.photoURL ?? "")) { img in
                                img.resizable().scaledToFill()
                            } placeholder: {
                                Circle().fill(.gray.opacity(0.3))
                            }
                            .frame(width: 52, height: 52)
                            .clipShape(Circle())

                            VStack(alignment: .leading) {
                                Text(prof.fullName).font(.headline)
                                if let sn = prof.screenName {
                                    Text("@\(sn)").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                Section("Библиотека") {
                    Button("Обновить треки и плейлисты") {
                        Task { await player.refreshAll() }
                    }
                    Button("Выйти из VK", role: .destructive) {
                        player.logout()
                    }
                }
            }
            .navigationTitle("Профиль")
        }
    }
}

struct TrackRow: View {
    @EnvironmentObject var player: PlayerManager
    let track: VKTrack
    let onPlay: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            AsyncImage(url: URL(string: track.thumb)) { img in
                img.resizable().scaledToFill()
            } placeholder: {
                RoundedRectangle(cornerRadius: 8).fill(.white.opacity(0.08))
            }
            .frame(width: 48, height: 48)
            .clipShape(RoundedRectangle(cornerRadius: 8))

            VStack(alignment: .leading, spacing: 2) {
                Text(track.title).font(.body.weight(.semibold)).lineLimit(1)
                Text(track.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Button {
                Task { await player.addToVKLibrary(track) }
            } label: {
                Image(systemName: "plus.circle")
            }
            .buttonStyle(.borderless)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onPlay)
    }
}

struct MiniPlayerBar: View {
    @EnvironmentObject var player: PlayerManager
    @State private var showFull = false

    var body: some View {
        if let track = player.currentTrack {
            HStack(spacing: 12) {
                AsyncImage(url: URL(string: track.thumb)) { img in
                    img.resizable().scaledToFill()
                } placeholder: {
                    RoundedRectangle(cornerRadius: 8).fill(.white.opacity(0.1))
                }
                .frame(width: 44, height: 44)
                .clipShape(RoundedRectangle(cornerRadius: 8))

                VStack(alignment: .leading, spacing: 1) {
                    Text(track.title).font(.subheadline.weight(.bold)).lineLimit(1)
                    Text(track.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Button { player.togglePlayPause() } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.title3)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))
            .padding(.horizontal, 12)
            .onTapGesture { showFull = true }
            .fullScreenCover(isPresented: $showFull) {
                FullPlayerView()
            }
        }
    }
}

struct FullPlayerView: View {
    @EnvironmentObject var player: PlayerManager
    @Environment(\.dismiss) private var dismiss
    @State private var showLyrics = false
    @State private var showSources = false

    var body: some View {
        ZStack {
            if let track = player.currentTrack {
                AsyncImage(url: URL(string: track.thumb)) { img in
                    img.resizable().scaledToFill().blur(radius: 65).scaleEffect(1.25).opacity(0.55)
                } placeholder: {
                    Color.black
                }
                .ignoresSafeArea()

                LinearGradient(colors: [.black.opacity(0.35), .black.opacity(0.9)], startPoint: .top, endPoint: .bottom)
                    .ignoresSafeArea()

                VStack(spacing: 20) {
                    HStack {
                        Button { dismiss() } label: { Image(systemName: "chevron.down").font(.title3) }
                        Spacer()
                        VStack {
                            Text("Сейчас играет").font(.caption).foregroundStyle(.secondary)
                            Text("Моя музыка").font(.subheadline.weight(.bold))
                        }
                        Spacer()
                        Button { showSources = true } label: { Text("Tt").font(.headline) }
                    }

                    if showLyrics {
                        ScrollViewReader { proxy in
                            ScrollView {
                                VStack(alignment: .leading, spacing: 10) {
                                    if player.lyricLines.isEmpty {
                                        Text(player.plainLyrics ?? "Текст не найден")
                                            .foregroundStyle(.secondary)
                                    } else {
                                        ForEach(Array(player.lyricLines.enumerated()), id: \.element.id) { idx, line in
                                            Text(line.text)
                                                .id(idx)
                                                .font(idx == player.activeLyricIndex ? .title3.bold() : .body)
                                                .foregroundStyle(idx == player.activeLyricIndex ? .white : .white.opacity(0.55))
                                                .onTapGesture { player.seek(to: line.time) }
                                        }
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding()
                            }
                            .onChange(of: player.activeLyricIndex) { _, newIdx in
                                if newIdx >= 0 {
                                    withAnimation { proxy.scrollTo(newIdx, anchor: .center) }
                                }
                            }
                        }
                        .frame(maxHeight: 360)
                        .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 20))
                    } else {
                        AsyncImage(url: URL(string: track.thumb)) { img in
                            img.resizable().scaledToFill()
                        } placeholder: {
                            RoundedRectangle(cornerRadius: 22).fill(.white.opacity(0.1))
                        }
                        .frame(width: 310, height: 310)
                        .clipShape(RoundedRectangle(cornerRadius: 22))
                        .shadow(radius: 28)
                    }

                    HStack {
                        VStack(alignment: .leading) {
                            Text(track.title).font(.title2.bold()).lineLimit(1)
                            Text(track.artist).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        Button {
                            Task { await player.addToVKLibrary(track) }
                        } label: {
                            Image(systemName: "plus.circle.fill").font(.title2)
                        }
                    }

                    VStack(spacing: 6) {
                        Slider(
                            value: Binding(
                                get: { player.currentTime },
                                set: { player.seek(to: $0) }
                            ),
                            in: 0...max(1, player.duration)
                        )
                        HStack {
                            Text(formatTime(player.currentTime))
                            Spacer()
                            Text(formatTime(player.duration))
                        }
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    }

                    HStack(spacing: 28) {
                        Button { player.repeatMode = (player.repeatMode + 1) % 3 } label: {
                            Image(systemName: player.repeatMode == 2 ? "repeat.1" : "repeat")
                                .foregroundStyle(player.repeatMode > 0 ? Color.accentColor : .white)
                        }
                        Button { player.previous() } label: { Image(systemName: "backward.fill").font(.title2) }
                        Button { player.togglePlayPause() } label: {
                            Image(systemName: player.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                                .font(.system(size: 66))
                        }
                        Button { player.next() } label: { Image(systemName: "forward.fill").font(.title2) }
                        Button { player.isShuffle.toggle() } label: {
                            Image(systemName: "shuffle")
                                .foregroundStyle(player.isShuffle ? Color.accentColor : .white)
                        }
                    }

                    HStack {
                        Button { showLyrics.toggle() } label: {
                            Label("Текст", systemImage: "text.quote")
                        }
                        Spacer()
                        if let src = player.lyricsSource {
                            Text(src).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .padding()
                .sheet(isPresented: $showSources) {
                    NavigationStack {
                        List(LyricsProvider.allCases) { p in
                            Button {
                                player.setLyricsProvider(p)
                                showSources = false
                            } label: {
                                VStack(alignment: .leading) {
                                    Text(p.title).font(.headline)
                                    Text(p.subtitle).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .navigationTitle("Источник текста")
                    }
                }
            }
        }
    }

    private func formatTime(_ sec: TimeInterval) -> String {
        let s = max(0, Int(sec))
        return String(format: "%02d:%02d", s / 60, s % 60)
    }
}
