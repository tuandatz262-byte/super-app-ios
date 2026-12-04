import SwiftUI
import AVKit

/// Bộ điều khiển AVPlayer tách riêng theo vòng đời từng video TikTok — tự dùng Rust Disk Cache 0ms nếu có.
final class ReelPlayerController: ObservableObject {
    @Published var player: AVPlayer?
    @Published var isMuted: Bool = false
    @Published var isPlayingLocalCache: Bool = false
    private var endObserver: NSObjectProtocol?
    private var loadedURLString: String = ""

    func load(video: TikTokVideo) {
        let resolvedPath = getCachedVideoPath(videoId: video.id, remoteUrl: video.playUrl)
        guard resolvedPath != loadedURLString || player == nil else { return }
        loadedURLString = resolvedPath

        let isLocal = resolvedPath.hasPrefix("/")
        let url: URL? = isLocal ? URL(fileURLWithPath: resolvedPath) : URL(string: resolvedPath)
        guard let targetURL = url else { return }

        cleanup()
        let item = AVPlayerItem(url: targetURL)
        let newPlayer = AVPlayer(playerItem: item)
        newPlayer.isMuted = isMuted
        newPlayer.automaticallyWaitsToMinimizeStalling = false

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak newPlayer] _ in
            newPlayer?.seek(to: .zero)
            newPlayer?.play()
        }

        self.isPlayingLocalCache = isLocal
        self.player = newPlayer
    }

    func setActive(_ active: Bool) {
        if active {
            player?.play()
        } else {
            player?.pause()
        }
    }

    func toggleMute() {
        isMuted.toggle()
        player?.isMuted = isMuted
    }

    func cleanup() {
        if let obs = endObserver {
            NotificationCenter.default.removeObserver(obs)
            endObserver = nil
        }
        player?.pause()
        player = nil
    }

    deinit {
        cleanup()
    }
}

/// Tab Video đấu trực tiếp nguồn TikTok (For You VN, Tìm theo từ khoá/#hashtag, Dán link TikTok HD) + Rust Disk Cache.
struct ShortVideoFeedView: View {
    let isTabActive: Bool
    @ObservedObject private var bridge = CoreBridge.shared
    @ObservedObject private var session = AppSessionStore.shared

    @State private var currentIndex: Int = 0
    @State private var showSearchSheet = false
    @State private var searchQuery = ""
    @State private var pasteLinkText = ""
    @State private var resolveError = ""

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()

            if session.tiktokVideos.isEmpty {
                VStack(spacing: 14) {
                    ProgressView().tint(.white)
                    Text("Đang kết nối nguồn video TikTok VN...")
                        .font(.subheadline)
                        .foregroundColor(.white.opacity(0.85))
                    Button("Tải lại nguồn TikTok") {
                        Task { await session.loadTikTokFeed() }
                    }
                    .font(.caption.bold())
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Color.orange)
                    .foregroundColor(.white)
                    .cornerRadius(10)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                // Lướt dọc toàn màn hình mượt mà tương thích iOS 15+
                GeometryReader { geo in
                    TabView(selection: $currentIndex) {
                        ForEach(Array(session.tiktokVideos.enumerated()), id: \.element.id) { idx, video in
                            TikTokReelCard(
                                video: video,
                                isActive: isTabActive && currentIndex == idx && !bridge.isInCall,
                                isCached: bridge.prefetchedVideoIDs.contains(video.id)
                            )
                            .frame(width: geo.size.width, height: geo.size.height)
                            .rotationEffect(.degrees(-90))
                            .tag(idx)
                        }
                    }
                    .frame(width: geo.size.height, height: geo.size.width)
                    .rotationEffect(.degrees(90), anchor: .topLeading)
                    .offset(x: geo.size.width)
                    .tabViewStyle(.page(indexDisplayMode: .never))
                }
                .ignoresSafeArea()
            }

            // Thanh điều khiển TikTok + trạng thái Rust Cache phía trên
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "music.note.tv.fill")
                        .foregroundColor(.pink)
                    Text(session.tiktokSourceLabel)
                        .font(.caption.bold())
                        .foregroundColor(.white)
                        .lineLimit(1)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.black.opacity(0.6))
                .cornerRadius(14)

                Spacer()

                HStack(spacing: 6) {
                    Circle()
                        .fill(bridge.prefetchPaused ? Color.orange : Color.green)
                        .frame(width: 7, height: 7)
                    Text(bridge.prefetchPaused ? "Tạm dừng" : bridge.formattedCacheMB)
                        .font(.caption2.monospacedDigit())
                        .foregroundColor(.white)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(Color.black.opacity(0.6))
                .cornerRadius(14)

                Button {
                    showSearchSheet = true
                } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(.white)
                        .padding(8)
                        .background(Color.black.opacity(0.6))
                        .clipShape(Circle())
                }

                Button {
                    Task {
                        currentIndex = 0
                        await session.loadTikTokFeed()
                    }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(.white)
                        .padding(8)
                        .background(Color.black.opacity(0.6))
                        .clipShape(Circle())
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, bridge.isInCall ? 78 : 12)
        }
        .onAppear {
            if session.tiktokVideos.isEmpty {
                Task { await session.loadTikTokFeed() }
            }
            bridge.refreshCacheStats()
        }
        .sheet(isPresented: $showSearchSheet) {
            NavigationView {
                Form {
                    Section(header: Text("Tìm video trực tiếp từ TikTok")) {
                        TextField("Nhập từ khoá hoặc #hashtag (VD: liên quân, remix)...", text: $searchQuery)
                        Button {
                            let q = searchQuery
                            showSearchSheet = false
                            currentIndex = 0
                            Task { await session.searchTikTok(keyword: q) }
                        } label: {
                            Label("Tìm kiếm trên TikTok", systemImage: "magnifyingglass")
                                .foregroundColor(.orange)
                        }

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(["gaming", "nhạc remix", "lien quan", "hài hước", "công nghệ"], id: \.self) { tag in
                                    Button("#\(tag)") {
                                        searchQuery = tag
                                        showSearchSheet = false
                                        currentIndex = 0
                                        Task { await session.searchTikTok(keyword: tag) }
                                    }
                                    .font(.caption.bold())
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(Color.orange.opacity(0.16))
                                    .foregroundColor(.orange)
                                    .cornerRadius(10)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }

                    Section(header: Text("Dán link video TikTok để phát HD không logo")) {
                        TextField("https://vt.tiktok.com/... hoặc tiktok.com/...", text: $pasteLinkText)
                            .textInputAutocapitalization(.never)
                            .disableAutocorrection(true)
                            .keyboardType(.URL)
                        Button {
                            resolveError = ""
                            let raw = pasteLinkText
                            Task {
                                do {
                                    _ = try await session.resolveTikTokURL(raw)
                                    currentIndex = 0
                                    pasteLinkText = ""
                                    showSearchSheet = false
                                } catch {
                                    resolveError = error.localizedDescription
                                }
                            }
                        } label: {
                            Label("Phát ngay video từ Link TikTok", systemImage: "play.circle.fill")
                                .foregroundColor(.pink)
                        }
                        if !resolveError.isEmpty {
                            Text(resolveError).font(.caption).foregroundColor(.red)
                        }
                    }

                    Section {
                        Button("Quay lại luồng Đề xuất TikTok Việt Nam") {
                            showSearchSheet = false
                            currentIndex = 0
                            Task { await session.loadTikTokFeed(region: "VN") }
                        }
                    }
                }
                .navigationTitle("Nguồn Video TikTok")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button("Đóng") { showSearchSheet = false }
                    }
                }
            }
        }
    }
}

private struct TikTokReelCard: View {
    let video: TikTokVideo
    let isActive: Bool
    let isCached: Bool

    @StateObject private var controller = ReelPlayerController()
    @State private var liked = false
    @State private var bookmarked = false

    var body: some View {
        ZStack {
            if let player = controller.player {
                VideoPlayer(player: player)
                    .ignoresSafeArea()
            } else {
                Color.black
                    .overlay(ProgressView().tint(.white))
            }

            LinearGradient(
                gradient: Gradient(colors: [.clear, .clear, Color.black.opacity(0.8)]),
                startPoint: .top,
                endPoint: .bottom
            )
            .allowsHitTesting(false)

            HStack(alignment: .bottom, spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Text(isCached || controller.isPlayingLocalCache ? "RUST CACHE · 0MS" : "TIKTOK LIVE")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background((isCached || controller.isPlayingLocalCache) ? Color.green.opacity(0.88) : Color.pink.opacity(0.85))
                            .foregroundColor(.white)
                            .cornerRadius(6)
                    }

                    HStack(spacing: 8) {
                        UserAvatarView(url: video.authorAvatar, name: video.authorName, symbol: nil, size: 34)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(video.authorName)
                                .font(.subheadline.bold())
                                .foregroundColor(.white)
                            Text(video.authorUsername)
                                .font(.caption2)
                                .foregroundColor(.white.opacity(0.8))
                        }
                    }

                    Text(video.title)
                        .font(.subheadline)
                        .foregroundColor(.white.opacity(0.95))
                        .lineLimit(3)

                    HStack(spacing: 6) {
                        Image(systemName: "music.note")
                            .font(.caption)
                        Text(video.musicTitle)
                            .font(.caption2)
                            .lineLimit(1)
                    }
                    .foregroundColor(.white.opacity(0.82))
                }

                Spacer()

                VStack(spacing: 18) {
                    Button {
                        liked.toggle()
                        if liked { SoundEffectEngine.shared.playMessageSent() }
                    } label: {
                        VStack(spacing: 4) {
                            Image(systemName: liked ? "heart.fill" : "heart")
                                .font(.system(size: 27))
                                .foregroundColor(liked ? .red : .white)
                            Text(formatCompactNumber(video.likesCount + (liked ? 1 : 0)))
                                .font(.caption2.bold())
                                .foregroundColor(.white)
                        }
                    }

                    VStack(spacing: 4) {
                        Image(systemName: "bubble.right.fill")
                            .font(.system(size: 23))
                            .foregroundColor(.white)
                        Text(formatCompactNumber(video.commentsCount))
                            .font(.caption2.bold())
                            .foregroundColor(.white)
                    }

                    Button {
                        bookmarked.toggle()
                    } label: {
                        VStack(spacing: 4) {
                            Image(systemName: bookmarked ? "bookmark.fill" : "bookmark")
                                .font(.system(size: 23))
                                .foregroundColor(bookmarked ? .yellow : .white)
                            Text(formatCompactNumber(video.sharesCount))
                                .font(.caption2)
                                .foregroundColor(.white)
                        }
                    }

                    Button {
                        controller.toggleMute()
                    } label: {
                        VStack(spacing: 4) {
                            Image(systemName: controller.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                                .font(.system(size: 21))
                                .foregroundColor(.white)
                            Text(controller.isMuted ? "Tắt" : "Loa")
                                .font(.caption2)
                                .foregroundColor(.white)
                        }
                    }
                }
                .padding(.bottom, 8)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 92)
        }
        .onAppear {
            controller.load(video: video)
            controller.setActive(isActive)
        }
        .onChange(of: isActive) { active in
            controller.setActive(active)
        }
        .onChange(of: isCached) { cached in
            if cached && !controller.isPlayingLocalCache {
                controller.load(video: video)
                controller.setActive(isActive)
            }
        }
        .onDisappear {
            controller.setActive(false)
        }
    }
}
