import SwiftUI
import AVFoundation
import UIKit

/// Trình phát video toàn màn hình chuẩn TikTok (AVPlayerLayer `.resizeAspectFill`, tràn kín 100% 4 cạnh không viền đen).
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

/// Trình cuộn dọc chuẩn iOS (UIPageViewController .vertical) —
/// KHÔNG dùng mẹo xoay TabView 90° nên tràn viền 100% không lệch trái/phải,
/// và chỉ giữ đúng 1 AVPlayer hoạt động tại 1 thời điểm (chống tràn RAM văng app!).
private final class ReelPageHostController: UIHostingController<AnyView> {
    let videoID: String

    init(videoID: String, rootView: AnyView) {
        self.videoID = videoID
        super.init(rootView: rootView)
        view.backgroundColor = .black
    }

    @MainActor required dynamic init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

private struct VerticalTikTokPager: UIViewControllerRepresentable {
    let videos: [TikTokVideo]
    let isFeedActive: Bool
    let isPausedBySheet: Bool
    @Binding var activeVideoID: String
    let onVideoBecameActive: (String) -> Void
    let onOpenComments: (TikTokVideo) -> Void
    let onShare: (TikTokVideo) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeUIViewController(context: Context) -> UIPageViewController {
        let pvc = UIPageViewController(transitionStyle: .scroll, navigationOrientation: .vertical, options: nil)
        pvc.view.backgroundColor = .black
        pvc.dataSource = context.coordinator
        pvc.delegate = context.coordinator

        // Tắt tự động đẩy inset của UIScrollView bên trong -> video tràn khít 100% 4 cạnh không lệch 1 pixel!
        for subview in pvc.view.subviews {
            if let scrollView = subview as? UIScrollView {
                scrollView.contentInsetAdjustmentBehavior = .never
                scrollView.showsVerticalScrollIndicator = false
                scrollView.showsHorizontalScrollIndicator = false
            }
        }

        if let first = videos.first {
            let page = context.coordinator.makePage(for: first)
            pvc.setViewControllers([page], direction: .forward, animated: false)
            DispatchQueue.main.async {
                if self.activeVideoID != first.id {
                    self.activeVideoID = first.id
                }
                self.onVideoBecameActive(first.id)
            }
        }
        return pvc
    }

    func updateUIViewController(_ pvc: UIPageViewController, context: Context) {
        context.coordinator.parent = self
        guard !videos.isEmpty else { return }

        let currentHost = pvc.viewControllers?.first as? ReelPageHostController
        let currentID = currentHost?.videoID ?? ""

        // 1. Reset nếu chưa có trang nào hoặc video hiện tại không còn trong danh sách (tìm kiếm / làm mới)
        if currentHost == nil || !videos.contains(where: { $0.id == currentID }) {
            let target = videos.first(where: { $0.id == activeVideoID }) ?? videos[0]
            let page = context.coordinator.makePage(for: target)
            pvc.setViewControllers([page], direction: .forward, animated: false)
            DispatchQueue.main.async {
                self.activeVideoID = target.id
                self.onVideoBecameActive(target.id)
            }
        } else if !activeVideoID.isEmpty && activeVideoID != currentID,
                  let jumpTarget = videos.first(where: { $0.id == activeVideoID }) {
            // 2. Nhảy trực tiếp khi dán link TikTok HD mới vào đầu danh sách
            let page = context.coordinator.makePage(for: jumpTarget)
            pvc.setViewControllers([page], direction: .reverse, animated: false)
        } else if let host = currentHost,
                  let updatedVideo = videos.first(where: { $0.id == host.videoID }) {
            // 3. Cập nhật trạng thái tab/sheet mà không giật khung hình
            host.rootView = context.coordinator.makeCardView(for: updatedVideo)
        }
    }

    final class Coordinator: NSObject, UIPageViewControllerDataSource, UIPageViewControllerDelegate {
        var parent: VerticalTikTokPager

        init(_ parent: VerticalTikTokPager) {
            self.parent = parent
        }

        func makeCardView(for video: TikTokVideo) -> AnyView {
            AnyView(
                TikTokReelCard(
                    video: video,
                    isFeedActive: parent.isFeedActive,
                    isPausedBySheet: parent.isPausedBySheet,
                    activeVideoID: parent.activeVideoID,
                    onOpenComments: { [weak self] in self?.parent.onOpenComments(video) },
                    onShare: { [weak self] in self?.parent.onShare(video) }
                )
            )
        }

        func makePage(for video: TikTokVideo) -> ReelPageHostController {
            ReelPageHostController(videoID: video.id, rootView: makeCardView(for: video))
        }

        func pageViewController(_ pageViewController: UIPageViewController, viewControllerBefore viewController: UIViewController) -> UIViewController? {
            guard let host = viewController as? ReelPageHostController,
                  let idx = parent.videos.firstIndex(where: { $0.id == host.videoID }),
                  idx > 0 else { return nil }
            return makePage(for: parent.videos[idx - 1])
        }

        func pageViewController(_ pageViewController: UIPageViewController, viewControllerAfter viewController: UIViewController) -> UIViewController? {
            guard let host = viewController as? ReelPageHostController,
                  let idx = parent.videos.firstIndex(where: { $0.id == host.videoID }),
                  idx + 1 < parent.videos.count else { return nil }
            return makePage(for: parent.videos[idx + 1])
        }

        func pageViewController(
            _ pageViewController: UIPageViewController,
            didFinishAnimating finished: Bool,
            previousViewControllers: [UIViewController],
            transitionCompleted completed: Bool
        ) {
            guard completed, let currentHost = pageViewController.viewControllers?.first as? ReelPageHostController else { return }
            let newID = currentHost.videoID
            DispatchQueue.main.async {
                self.parent.activeVideoID = newID
                self.parent.onVideoBecameActive(newID)
            }
        }
    }
}

/// Bộ điều khiển AVPlayer siêu tiết kiệm RAM — tự giải phóng hoàn toàn bộ giải mã GPU khi vuốt qua video khác.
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
        item.preferredForwardBufferDuration = 3.0 // Giới hạn RAM đệm video chỉ 3 giây -> không bao giờ tràn RAM!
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
        player?.replaceCurrentItem(with: nil)
        player = nil
        loadedURLString = ""
    }

    deinit {
        cleanup()
    }
}

/// Tab Video đấu trực tiếp nguồn TikTok (Sliding Window 20 -> +20 -> Xoá 20 cũ, giữ tối đa 50 video & <= 50MB đĩa).
struct ShortVideoFeedView: View {
    let isTabActive: Bool
    @ObservedObject private var bridge = CoreBridge.shared
    @ObservedObject private var session = AppSessionStore.shared

    @State private var activeVideoID: String = ""
    @State private var showSearchSheet = false
    @State private var searchQuery = ""
    @State private var pasteLinkText = ""
    @State private var resolveError = ""
    @State private var activeCommentsVideo: TikTokVideo?
    @State private var activeShareVideo: TikTokVideo?

    private var currentPositionText: String {
        guard !session.tiktokVideos.isEmpty else { return "0/0" }
        let idx = session.tiktokVideos.firstIndex(where: { $0.id == activeVideoID }) ?? 0
        return "\(idx + 1)/\(session.tiktokVideos.count)"
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()

            if session.tiktokVideos.isEmpty {
                VStack(spacing: 14) {
                    ProgressView().tint(.white)
                    Text("Đang tải 20 video TikTok VN đầu tiên...")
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
                // Native UIPageViewController cuộn dọc tràn 100% 4 cạnh (dừng sát mép Tab Bar)
                VerticalTikTokPager(
                    videos: session.tiktokVideos,
                    isFeedActive: isTabActive && !bridge.isInCall,
                    isPausedBySheet: activeCommentsVideo != nil || activeShareVideo != nil || showSearchSheet,
                    activeVideoID: $activeVideoID,
                    onVideoBecameActive: { vidID in
                        session.handleTikTokViewed(videoID: vidID)
                    },
                    onOpenComments: { vid in
                        activeCommentsVideo = vid
                    },
                    onShare: { vid in
                        activeShareVideo = vid
                    }
                )
                .ignoresSafeArea(.container, edges: .top)
            }

            // Thanh điều khiển gọn phía trên (nằm chuẩn trong Safe Area dưới tai thỏ / Dynamic Island)
            HStack(spacing: 7) {
                HStack(spacing: 5) {
                    Image(systemName: "music.note.tv.fill")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(.pink)
                    Text("\(session.tiktokSourceLabel) · \(currentPositionText)")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.black.opacity(0.58))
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
                .background(Color.black.opacity(0.58))
                .cornerRadius(14)

                Button {
                    showSearchSheet = true
                } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(.white)
                        .frame(width: 32, height: 32)
                        .background(Color.black.opacity(0.58))
                        .clipShape(Circle())
                }

                Button {
                    Task {
                        activeVideoID = ""
                        await session.loadTikTokFeed()
                    }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(.white)
                        .frame(width: 32, height: 32)
                        .background(Color.black.opacity(0.58))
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
                            activeVideoID = ""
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
                                        activeVideoID = ""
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
                                    let resolved = try await session.resolveTikTokURL(raw)
                                    activeVideoID = resolved.id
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
                            activeVideoID = ""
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
    let isFeedActive: Bool
    let isPausedBySheet: Bool
    let activeVideoID: String
    let onOpenComments: () -> Void
    let onShare: () -> Void

    @ObservedObject private var bridge = CoreBridge.shared
    @StateObject private var controller = ReelPlayerController()
    @State private var liked = false
    @State private var bookmarked = false
    @State private var showDoubleTapHeart = false

    private var shouldOwnPlayer: Bool {
        isFeedActive && (activeVideoID.isEmpty || activeVideoID == video.id)
    }

    private var shouldPlay: Bool {
        shouldOwnPlayer && !isPausedBySheet
    }

    private var isCached: Bool {
        bridge.prefetchedVideoIDs.contains(video.id) || controller.isPlayingLocalCache
    }

    var body: some View {
        ZStack {
            // 1. Video & ảnh bìa tràn kín 100% 4 cạnh màn hình (clip chuẩn GeometryReader không bao giờ đẩy tràn chữ)
            GeometryReader { geo in
                ZStack {
                    Color.black

                    if let player = controller.player {
                        FullScreenAVPlayerView(player: player)
                            .frame(width: geo.size.width, height: geo.size.height)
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
                        if let url = URL(string: video.coverUrl), !video.coverUrl.isEmpty {
                            AsyncImage(url: url) { phase in
                                if case .success(let image) = phase {
                                    image
                                        .resizable()
                                        .scaledToFill()
                                        .frame(width: geo.size.width, height: geo.size.height)
                                        .clipped()
                                }
                            }
                        }
                        if shouldOwnPlayer {
                            ProgressView().tint(.white)
                        }
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
                .clipped()
            }
            .ignoresSafeArea()

            if controller.isPausedByUser {
                Image(systemName: "play.fill")
                    .font(.system(size: 56))
                    .foregroundColor(.white.opacity(0.84))
                    .shadow(radius: 10)
                    .allowsHitTesting(false)
            }

            if showDoubleTapHeart {
                Image(systemName: "heart.fill")
                    .font(.system(size: 92))
                    .foregroundColor(.red)
                    .shadow(color: .black.opacity(0.45), radius: 12)
                    .scaleEffect(showDoubleTapHeart ? 1.1 : 0.4)
                    .allowsHitTesting(false)
            }

            // 2. Lớp phủ mờ nhẹ chân & đỉnh giúp chữ rõ nét
            VStack(spacing: 0) {
                LinearGradient(
                    gradient: Gradient(colors: [Color.black.opacity(0.45), .clear]),
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 115)

                Spacer()

                LinearGradient(
                    gradient: Gradient(colors: [.clear, Color.black.opacity(0.48), Color.black.opacity(0.86)]),
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 265)
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)

            // 3. Nội dung tác giả + Cột nút bên phải ghim chuẩn sát đáy, padding cân đối 16pt hai bên
            VStack(spacing: 0) {
                Spacer()

                HStack(alignment: .bottom, spacing: 12) {
                    VStack(alignment: .leading, spacing: 7) {
                        Text(isCached ? "RUST CACHE · 0MS" : "TIKTOK LIVE")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(isCached ? Color.green.opacity(0.9) : Color.pink.opacity(0.9))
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
                                    .foregroundColor(.white.opacity(0.84))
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
                        .foregroundColor(.white.opacity(0.86))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    VStack(spacing: 16) {
                        reelActionButton(
                            icon: "heart.fill",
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
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
            }
        }
        .onAppear {
            if shouldOwnPlayer {
                controller.load(video: video)
                controller.setActive(shouldPlay)
            }
        }
        .onChange(of: shouldOwnPlayer) { owns in
            if owns {
                controller.load(video: video)
                controller.setActive(shouldPlay)
            } else {
                // Rời tab hoặc chuyển video -> huỷ AVPlayer & bộ giải mã GPU ngay lập tức
                controller.cleanup()
            }
        }
        .onChange(of: shouldPlay) { active in
            if active && controller.player == nil {
                controller.load(video: video)
            }
            controller.setActive(active)
        }
        .onDisappear {
            // Giải phóng triệt để AVPlayer & bộ giải mã GPU ngay khi rời khỏi video -> 0% văng app do tràn RAM!
            controller.cleanup()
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
