import SwiftUI
import AVKit

/// Bộ điều khiển AVPlayer tách riêng theo vòng đời từng video — tránh rò rỉ RAM và không reset khi re-render.
final class ReelPlayerController: ObservableObject {
    @Published var player: AVPlayer?
    @Published var isMuted: Bool = false
    @Published var isPlayingLocalCache: Bool = false
    private var endObserver: NSObjectProtocol?
    private var loadedURLString: String = ""

    func load(video: VideoItem) {
        let resolvedPath = getCachedVideoPath(videoId: video.id, remoteUrl: video.url)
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

struct ShortVideoFeedView: View {
    let isTabActive: Bool
    @ObservedObject private var bridge = CoreBridge.shared
    @State private var currentIndex: Int = 0

    private let feedVideos: [VideoItem] = [
        VideoItem(
            id: "reel_01",
            url: "https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/ForBiggerBlazes.mp4",
            author: "@tuandat.rust",
            description: "Lõi Rust pre-fetch 3MB đầu tiên vào bộ nhớ đệm đĩa — vuốt là chạy ngay 0ms!",
            likesCount: 1284
        ),
        VideoItem(
            id: "reel_02",
            url: "https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/ForBiggerEscapes.mp4",
            author: "@gaming_voice",
            description: "Khi bật Gaming Voice Mode, Rust tự động dừng tải video nền để giữ Ping game ổn định tuyệt đối.",
            likesCount: 942
        ),
        VideoItem(
            id: "reel_03",
            url: "https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/ForBiggerFun.mp4",
            author: "@swiftui_ios",
            description: "Kết hợp SwiftUI native + Rust UniFFI đóng gói tự động thành file .IPA qua GitHub Actions.",
            likesCount: 2150
        )
    ]

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()

            // Lướt dọc toàn màn hình mượt mà tương thích hoàn hảo iOS 15+
            GeometryReader { geo in
                TabView(selection: $currentIndex) {
                    ForEach(Array(feedVideos.enumerated()), id: \.element.id) { idx, video in
                        VideoReelCard(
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

            // Thanh trạng thái bộ đệm Rust phía trên
            HStack {
                Label("Video Ngắn", systemImage: "play.fill")
                    .font(.subheadline.bold())
                    .foregroundColor(.white)
                Spacer()
                HStack(spacing: 6) {
                    Circle()
                        .fill(bridge.prefetchPaused ? Color.orange : Color.green)
                        .frame(width: 7, height: 7)
                    Text(bridge.prefetchPaused ? "Tạm dừng tải (Call/Game)" : "Rust Cache: \(bridge.formattedCacheMB)")
                        .font(.caption2.monospacedDigit())
                        .foregroundColor(.white)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.black.opacity(0.55))
                .cornerRadius(14)
            }
            .padding(.horizontal, 16)
            .padding(.top, bridge.isInCall ? 76 : 14)
        }
        .onAppear {
            prefetchVideoQueue(upcomingVideos: feedVideos)
            bridge.refreshCacheStats()
        }
    }
}

private struct VideoReelCard: View {
    let video: VideoItem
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

            // Lớp tối nhẹ đáy màn hình giúp đọc chữ rõ trên mọi khung hình
            LinearGradient(
                gradient: Gradient(colors: [.clear, .clear, Color.black.opacity(0.75)]),
                startPoint: .top,
                endPoint: .bottom
            )
            .allowsHitTesting(false)

            HStack(alignment: .bottom, spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Text(isCached || controller.isPlayingLocalCache ? "RUST CACHE · 0MS" : "STREAMING")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background((isCached || controller.isPlayingLocalCache) ? Color.green.opacity(0.85) : Color.white.opacity(0.22))
                            .foregroundColor(.white)
                            .cornerRadius(6)
                    }

                    Text(video.author)
                        .font(.headline.bold())
                        .foregroundColor(.white)

                    Text(video.description)
                        .font(.subheadline)
                        .foregroundColor(.white.opacity(0.92))
                        .lineLimit(3)
                }

                Spacer()

                // Cột nút tương tác bên phải kiểu TikTok
                VStack(spacing: 20) {
                    Button {
                        liked.toggle()
                    } label: {
                        VStack(spacing: 4) {
                            Image(systemName: liked ? "heart.fill" : "heart")
                                .font(.system(size: 26))
                                .foregroundColor(liked ? .red : .white)
                            Text("\(Int(video.likesCount) + (liked ? 1 : 0))")
                                .font(.caption2.bold())
                                .foregroundColor(.white)
                        }
                    }

                    Button {
                        bookmarked.toggle()
                    } label: {
                        VStack(spacing: 4) {
                            Image(systemName: bookmarked ? "bookmark.fill" : "bookmark")
                                .font(.system(size: 24))
                                .foregroundColor(bookmarked ? .yellow : .white)
                            Text("Lưu")
                                .font(.caption2)
                                .foregroundColor(.white)
                        }
                    }

                    Button {
                        controller.toggleMute()
                    } label: {
                        VStack(spacing: 4) {
                            Image(systemName: controller.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                                .font(.system(size: 22))
                                .foregroundColor(.white)
                            Text(controller.isMuted ? "Tắt tiếng" : "Âm thanh")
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
