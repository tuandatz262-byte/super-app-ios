import SwiftUI
import AVFoundation
import UIKit

/// Trình phát video toàn màn hình chuẩn TikTok (AVPlayerLayer `.resizeAspectFill`, không viền đen, không thanh điều khiển Apple che chữ).
private struct FullScreenAVPlayerView: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> PlayerLayerUIView {
        let view = PlayerLayerUIView()
        view.backgroundColor = .black
        view.playerLayer.videoGravity = .resizeAspectFill
        view.playerLayer.player = player
        return view
    }

    func updateUIView(_ uiView: PlayerLayerUIView, context: Context) {
        if uiView.playerLayer.player !== player {
            uiView.playerLayer.player = player
        }
        uiView.playerLayer.videoGravity = .resizeAspectFill
    }

    final class PlayerLayerUIView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }
}

/// Share Sheet chuẩn iOS khi bấm nút Chia sẻ video TikTok.
private struct ActivityShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

/// Bộ điều khiển AVPlayer tách riêng theo vòng đời từng video TikTok — tự dùng Rust Disk Cache 0ms nếu có.
final class ReelPlayerController: ObservableObject {
    @Published var player: AVPlayer?
    @Published var isMuted: Bool = false
    @Published var isPausedByUser: Bool = false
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
        if active && !isPausedByUser {
            player?.play()
        } else {
            player?.pause()
        }
    }

    func togglePlayPause() {
        isPausedByUser.toggle()
        if isPausedByUser {
            player?.pause()
        } else {
            player?.play()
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

/// Tab Video đấu trực tiếp nguồn TikTok (For You VN, Tìm kiếm, Dán link HD, Bình luận thật + Rust Disk Cache 0ms).
struct ShortVideoFeedView: View {
    let isTabActive: Bool
    @ObservedObject private var bridge = CoreBridge.shared
    @ObservedObject private var session = AppSessionStore.shared

    @State private var currentIndex: Int = 0
    @State private var showSearchSheet = false
    @State private var searchQuery = ""
    @State private var pasteLinkText = ""
    @State private var resolveError = ""
    @State private var activeCommentsVideo: TikTokVideo?
    @State private var activeShareVideo: TikTokVideo?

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
                // Chỉ bỏ safe-area cạnh trên để video tràn viền phía trên nhưng dừng gọn gàng đúng mép thanh 5 Tab phía dưới!
                GeometryReader { geo in
                    TabView(selection: $currentIndex) {
                        ForEach(Array(session.tiktokVideos.enumerated()), id: \.element.id) { idx, video in
                            TikTokReelCard(
                                video: video,
                                isActive: isTabActive && currentIndex == idx && !bridge.isInCall && activeCommentsVideo == nil,
                                isCached: bridge.prefetchedVideoIDs.contains(video.id),
                                onOpenComments: {
                                    activeCommentsVideo = video
                                },
                                onShare: {
                                    activeShareVideo = video
                                }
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
                .ignoresSafeArea(.container, edges: .top)
            }

            // Thanh trạng thái gọn gàng nằm đúng vùng an toàn phía dưới tai thỏ / Dynamic Island
            HStack(spacing: 8) {
                HStack(spacing: 5) {
                    Image(systemName: "music.note.tv.fill")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(.pink)
                    Text(session.tiktokSourceLabel)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.black.opacity(0.55))
                .cornerRadius(14)

                Spacer(minLength: 4)

                HStack(spacing: 5) {
                    Circle()
                        .fill(bridge.prefetchPaused ? Color.orange : Color.green)
                        .frame(width: 7, height: 7)
                    Text(bridge.prefetchPaused ? "Tạm dừng" : bridge.formattedCacheMB)
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundColor(.white)
                        .fixedSize()
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(Color.black.opacity(0.55))
                .cornerRadius(14)

                Button {
                    showSearchSheet = true
                } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(.white)
                        .frame(width: 32, height: 32)
                        .background(Color.black.opacity(0.55))
                        .clipShape(Circle())
                }

                Button {
                    Task {
                        currentIndex = 0
                        await session.loadTikTokFeed()
                    }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(.white)
                        .frame(width: 32, height: 32)
                        .background(Color.black.opacity(0.55))
                        .clipShape(Circle())
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, bridge.isInCall ? 70 : 6)
        }
        .onAppear {
            if session.tiktokVideos.isEmpty {
                Task { await session.loadTikTokFeed() }
            }
            bridge.refreshCacheStats()
        }
        .sheet(item: $activeCommentsVideo) { vid in
            TikTokCommentsSheet(video: vid)
        }
        .sheet(item: $activeShareVideo) { vid in
            ActivityShareSheet(items: ["\(vid.title) — \(vid.authorUsername)\n\(vid.playUrl)"])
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

                    Section(header: Text("Dán link video TikTok phát HD không logo")) {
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
    let onOpenComments: () -> Void
    let onShare: () -> Void

    @StateObject private var controller = ReelPlayerController()
    @State private var liked = false
    @State private var bookmarked = false
    @State private var showDoubleTapHeart = false

    var body: some View {
        ZStack {
            // 1. Video toàn màn hình không viền đen
            if let player = controller.player {
                FullScreenAVPlayerView(player: player)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) {
                        liked = true
                        SoundEffectEngine.shared.playMessageSent()
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) {
                            showDoubleTapHeart = true
                        }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) {
                            withAnimation(.easeOut(duration: 0.25)) {
                                showDoubleTapHeart = false
                            }
                        }
                    }
                    .onTapGesture(count: 1) {
                        controller.togglePlayPause()
                    }
            } else {
                Color.black
                    .overlay(ProgressView().tint(.white))
            }

            // Biểu tượng Pause ở giữa khi người dùng chạm tạm dừng
            if controller.isPausedByUser {
                Image(systemName: "play.fill")
                    .font(.system(size: 56))
                    .foregroundColor(.white.opacity(0.82))
                    .shadow(radius: 10)
                    .allowsHitTesting(false)
            }

            // Hiệu ứng tim khi chạm đúp kiểu TikTok
            if showDoubleTapHeart {
                Image(systemName: "heart.fill")
                    .font(.system(size: 92))
                    .foregroundColor(.red)
                    .shadow(color: .black.opacity(0.45), radius: 12)
                    .scaleEffect(showDoubleTapHeart ? 1.1 : 0.4)
                    .allowsHitTesting(false)
            }

            // 2. Lớp phủ mờ nhẹ chân màn hình để chữ luôn sắc nét, không che mặt giữa khung hình
            VStack(spacing: 0) {
                LinearGradient(
                    gradient: Gradient(colors: [Color.black.opacity(0.45), .clear]),
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 110)

                Spacer()

                LinearGradient(
                    gradient: Gradient(colors: [.clear, Color.black.opacity(0.45), Color.black.opacity(0.84)]),
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 260)
            }
            .allowsHitTesting(false)

            // 3. Khung thông tin tác giả + Cột nút bên phải ghim chuẩn sát đáy màn hình kiểu TikTok
            VStack(spacing: 0) {
                Spacer()

                HStack(alignment: .bottom, spacing: 10) {
                    // Cột trái: Badge + Tác giả + Caption + Nhạc nền
                    VStack(alignment: .leading, spacing: 7) {
                        Text(isCached || controller.isPlayingLocalCache ? "RUST CACHE · 0MS" : "TIKTOK LIVE")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background((isCached || controller.isPlayingLocalCache) ? Color.green.opacity(0.9) : Color.pink.opacity(0.9))
                            .foregroundColor(.white)
                            .cornerRadius(6)

                        HStack(spacing: 8) {
                            UserAvatarView(url: video.authorAvatar, name: video.authorName, symbol: nil, size: 36)
                                .overlay(Circle().stroke(Color.white.opacity(0.85), lineWidth: 1.2))
                            VStack(alignment: .leading, spacing: 1) {
                                Text(video.authorName)
                                    .font(.system(size: 15, weight: .bold))
                                    .foregroundColor(.white)
                                    .lineLimit(1)
                                Text(video.authorUsername)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundColor(.white.opacity(0.82))
                                    .lineLimit(1)
                            }
                        }

                        if !video.title.isEmpty {
                            Text(video.title)
                                .font(.system(size: 14))
                                .lineSpacing(2)
                                .foregroundColor(.white.opacity(0.96))
                                .lineLimit(3)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        HStack(spacing: 6) {
                            Image(systemName: "music.note")
                                .font(.system(size: 12, weight: .bold))
                            Text(video.musicTitle)
                                .font(.system(size: 12))
                                .lineLimit(1)
                        }
                        .foregroundColor(.white.opacity(0.85))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    // Cột phải: Tim, Bình luận (MỞ ĐƯỢC!), Lưu, Chia sẻ, Tắt/Bật loa
                    VStack(spacing: 16) {
                        reelActionButton(
                            icon: liked ? "heart.fill" : "heart.fill",
                            color: liked ? .red : .white,
                            label: formatCompactNumber(video.likesCount + (liked ? 1 : 0))
                        ) {
                            liked.toggle()
                            if liked { SoundEffectEngine.shared.playMessageSent() }
                        }

                        reelActionButton(
                            icon: "ellipsis.bubble.fill",
                            color: .white,
                            label: formatCompactNumber(video.commentsCount)
                        ) {
                            onOpenComments()
                        }

                        reelActionButton(
                            icon: "bookmark.fill",
                            color: bookmarked ? .yellow : .white,
                            label: formatCompactNumber(video.sharesCount)
                        ) {
                            bookmarked.toggle()
                        }

                        reelActionButton(
                            icon: "arrowshape.turn.up.right.fill",
                            color: .white,
                            label: "Chia sẻ"
                        ) {
                            onShare()
                        }

                        reelActionButton(
                            icon: controller.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                            color: controller.isMuted ? .orange : .white,
                            label: controller.isMuted ? "Tắt" : "Loa"
                        ) {
                            controller.toggleMute()
                        }
                    }
                    .frame(width: 56)
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 16)
            }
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

    private func reelActionButton(icon: String, color: Color, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundColor(color)
                    .shadow(color: .black.opacity(0.6), radius: 4, x: 0, y: 2)
                Text(label)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .shadow(color: .black.opacity(0.7), radius: 3, x: 0, y: 1)
            }
            .frame(width: 54)
        }
        .buttonStyle(.plain)
    }
}

/// Khung Bình luận TikTok thật (tải bình luận từ TikTok + cho phép viết bình luận mới lưu trực tiếp lên hosting).
private struct TikTokCommentsSheet: View {
    let video: TikTokVideo
    @ObservedObject private var session = AppSessionStore.shared
    @Environment(\.presentationMode) private var presentationMode

    @State private var comments: [TikTokComment] = []
    @State private var isLoading = true
    @State private var draft = ""
    @State private var isPosting = false

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                if isLoading {
                    VStack(spacing: 10) {
                        ProgressView()
                        Text("Đang tải bình luận TikTok...")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if comments.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "bubble.left.and.bubble.right")
                            .font(.system(size: 38))
                            .foregroundColor(.secondary)
                        Text("Chưa có bình luận nào — hãy là người bình luận đầu tiên!")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 28)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List {
                        ForEach(comments) { c in
                            HStack(alignment: .top, spacing: 10) {
                                UserAvatarView(url: c.authorAvatar, name: c.authorName, symbol: nil, size: 34)
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 6) {
                                        Text(c.authorName)
                                            .font(.subheadline.bold())
                                            .lineLimit(1)
                                        if c.source == "superapp" {
                                            Text("SuperApp")
                                                .font(.system(size: 9, weight: .bold))
                                                .padding(.horizontal, 5)
                                                .padding(.vertical, 2)
                                                .background(Color.orange.opacity(0.2))
                                                .foregroundColor(.orange)
                                                .cornerRadius(4)
                                        }
                                        Spacer()
                                        Text(formatRelativeTime(c.timestamp))
                                            .font(.caption2)
                                            .foregroundColor(.secondary)
                                    }

                                    Text(c.content)
                                        .font(.subheadline)
                                        .fixedSize(horizontal: false, vertical: true)

                                    HStack(spacing: 12) {
                                        Text("@\(c.authorUsername)")
                                            .font(.caption2)
                                            .foregroundColor(.secondary)
                                        HStack(spacing: 3) {
                                            Image(systemName: "heart")
                                            Text(formatCompactNumber(c.likesCount))
                                        }
                                        .font(.caption2)
                                        .foregroundColor(.secondary)
                                    }
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                    .listStyle(.plain)
                }

                Divider()

                // Thanh nhập bình luận mới
                HStack(spacing: 10) {
                    TextField("Thêm bình luận cho video này...", text: $draft)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(Color(.secondarySystemBackground))
                        .cornerRadius(20)

                    Button {
                        submitComment()
                    } label: {
                        if isPosting {
                            ProgressView()
                        } else {
                            Image(systemName: "arrow.up.circle.fill")
                                .font(.system(size: 32))
                                .foregroundColor(draft.trimmingCharacters(in: .whitespaces).isEmpty ? .gray : .orange)
                        }
                    }
                    .disabled(isPosting || draft.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Color(.systemBackground))
            }
            .navigationTitle("Bình luận (\(formatCompactNumber(max(video.commentsCount, comments.count))))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Đóng") { presentationMode.wrappedValue.dismiss() }
                }
            }
            .onAppear {
                Task {
                    isLoading = true
                    comments = await session.fetchTikTokComments(videoId: video.id)
                    isLoading = false
                }
            }
        }
    }

    private func submitComment() {
        let clean = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        draft = ""
        isPosting = true
        Task {
            if let created = await session.postTikTokComment(videoId: video.id, content: clean) {
                comments.insert(created, at: 0)
                SoundEffectEngine.shared.playMessageSent()
            }
            isPosting = false
        }
    }
}
