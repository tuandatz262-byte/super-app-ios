import SwiftUI
import AVFoundation
import UIKit

/// Trình phát video toàn màn hình chuẩn TikTok 120Hz:
/// - Quan sát `isReadyForDisplay` bằng KVO để mượt hoá chuyển cảnh từ ảnh bìa sang khung hình video đầu tiên (0% chớp đen!).
/// - Nhận chạm đơn / chạm đúp bằng UIKit Gesture không chặn luồng vuốt dọc của `UIPageViewController`.
private struct FullScreenAVPlayerView: UIViewRepresentable {
    let player: AVPlayer
    let onSingleTap: () -> Void
    let onDoubleTap: (CGPoint) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onSingleTap: onSingleTap, onDoubleTap: onDoubleTap)
    }

    func makeUIView(context: Context) -> PlayerLayerUIView {
        let view = PlayerLayerUIView()
        view.backgroundColor = .clear
        view.playerLayer.videoGravity = .resizeAspectFill
        view.attach(player: player)
        context.coordinator.installGestures(on: view)
        return view
    }

    func updateUIView(_ uiView: PlayerLayerUIView, context: Context) {
        context.coordinator.onSingleTap = onSingleTap
        context.coordinator.onDoubleTap = onDoubleTap
        uiView.playerLayer.videoGravity = .resizeAspectFill
        uiView.attach(player: player)
    }

    final class Coordinator: NSObject {
        var onSingleTap: () -> Void
        var onDoubleTap: (CGPoint) -> Void

        init(onSingleTap: @escaping () -> Void, onDoubleTap: @escaping (CGPoint) -> Void) {
            self.onSingleTap = onSingleTap
            self.onDoubleTap = onDoubleTap
        }

        func installGestures(on view: UIView) {
            let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
            doubleTap.numberOfTapsRequired = 2
            doubleTap.cancelsTouchesInView = false
            doubleTap.delaysTouchesBegan = false

            let singleTap = UITapGestureRecognizer(target: self, action: #selector(handleSingleTap(_:)))
            singleTap.numberOfTapsRequired = 1
            singleTap.cancelsTouchesInView = false
            singleTap.delaysTouchesBegan = false
            singleTap.require(toFail: doubleTap)

            view.addGestureRecognizer(doubleTap)
            view.addGestureRecognizer(singleTap)
        }

        @objc private func handleSingleTap(_ gr: UITapGestureRecognizer) {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            onSingleTap()
        }

        @objc private func handleDoubleTap(_ gr: UITapGestureRecognizer) {
            let pt = gr.location(in: gr.view)
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            onDoubleTap(pt)
        }
    }

    final class PlayerLayerUIView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
        private var readyObservation: NSKeyValueObservation?

        func attach(player newPlayer: AVPlayer) {
            guard playerLayer.player !== newPlayer else { return }
            readyObservation?.invalidate()
            alpha = 0
            playerLayer.player = newPlayer

            readyObservation = playerLayer.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self] layer, _ in
                guard layer.isReadyForDisplay else { return }
                DispatchQueue.main.async {
                    guard let self, self.alpha < 1 else { return }
                    UIView.animate(withDuration: 0.14, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
                        self.alpha = 1
                    }
                }
            }
        }

        deinit {
            readyObservation?.invalidate()
        }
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

/// Động cơ phát ĐỘC NHẤT 1 AVPlayer có tiếng + 1 Standby Player nạp sẵn khung hình đầu (tắt tiếng 100%) —
/// Chuyển video 0ms mượt như lụa, 0% lọt âm thanh video cũ, tự động chống khựng mạng từ xa!
@MainActor
final class TikTokSinglePlayerEngine: ObservableObject {
    static let shared = TikTokSinglePlayerEngine()

    @Published private(set) var player: AVPlayer?
    @Published private(set) var activeVideoID: String = ""
    @Published var isMuted: Bool = false
    @Published var isPausedByUser: Bool = false
    @Published private(set) var isPlayingLocalCache: Bool = false

    private var endObserver: NSObjectProtocol?
    private var standbyPlayer: AVPlayer?
    private var standbyVideoID: String = ""
    private var standbyIsLocal: Bool = false

    private init() {}

    func activate(video: TikTokVideo, nextVideo: TikTokVideo? = nil, shouldPlay: Bool) {
        if activeVideoID == video.id, let existing = player {
            existing.isMuted = isMuted
            if shouldPlay && !isPausedByUser {
                existing.play()
            } else {
                existing.pause()
            }
            prewarm(nextVideo: nextVideo)
            return
        }

        // Dừng & giải phóng tuyệt đối video đang phát trước đó (0% lọt âm thanh)
        releaseActivePlayerOnly()
        activeVideoID = video.id
        isPausedByUser = false

        // Nếu video kế tiếp đã được nạp sẵn trong Standby Player -> thăng cấp lên phát ngay lập tức 0ms!
        if standbyVideoID == video.id, let ready = standbyPlayer, let readyItem = ready.currentItem {
            let promotedLocal = standbyIsLocal
            standbyPlayer = nil
            standbyVideoID = ""
            standbyIsLocal = false

            ready.isMuted = isMuted
            attachLoopObserver(to: readyItem, player: ready)
            self.isPlayingLocalCache = promotedLocal
            self.player = ready
            if shouldPlay {
                ready.play()
            }
            prewarm(nextVideo: nextVideo)
            return
        }

        let resolvedPath = getCachedVideoPath(videoId: video.id, remoteUrl: video.playUrl)
        let isLocal = resolvedPath.hasPrefix("/")
        let url: URL? = isLocal ? URL(fileURLWithPath: resolvedPath) : URL(string: resolvedPath)
        guard let targetURL = url else { return }

        let item = AVPlayerItem(url: targetURL)
        // Video cache đĩa Rust phát tức thì 0ms; video mạng từ xa đệm thông minh 5s chống giật khung hình!
        item.preferredForwardBufferDuration = isLocal ? 2.5 : 5.0
        let newPlayer = AVPlayer(playerItem: item)
        newPlayer.isMuted = isMuted
        newPlayer.automaticallyWaitsToMinimizeStalling = !isLocal

        attachLoopObserver(to: item, player: newPlayer)

        self.isPlayingLocalCache = isLocal
        self.player = newPlayer
        if shouldPlay {
            newPlayer.play()
        }
        prewarm(nextVideo: nextVideo)
    }

    private func attachLoopObserver(to item: AVPlayerItem, player targetPlayer: AVPlayer) {
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak targetPlayer] _ in
            targetPlayer?.seek(to: .zero)
            targetPlayer?.play()
        }
    }

    /// Nạp sẵn khung hình đầu của video kế tiếp ở chế độ tắt tiếng & tạm dừng (0% âm thanh, vuốt tới là chạy ngay).
    func prewarm(nextVideo: TikTokVideo?) {
        guard let next = nextVideo, next.id != activeVideoID else {
            releaseStandbyPlayer()
            return
        }
        if standbyVideoID == next.id, standbyPlayer != nil {
            return
        }
        releaseStandbyPlayer()

        let resolvedPath = getCachedVideoPath(videoId: next.id, remoteUrl: next.playUrl)
        let isLocal = resolvedPath.hasPrefix("/")
        guard let nextURL = isLocal ? URL(fileURLWithPath: resolvedPath) : URL(string: resolvedPath) else { return }

        let nextItem = AVPlayerItem(url: nextURL)
        nextItem.preferredForwardBufferDuration = 2.0
        let warmPlayer = AVPlayer(playerItem: nextItem)
        warmPlayer.isMuted = true
        warmPlayer.automaticallyWaitsToMinimizeStalling = !isLocal
        warmPlayer.pause()

        standbyPlayer = warmPlayer
        standbyVideoID = next.id
        standbyIsLocal = isLocal
    }

    func pauseCurrent() {
        player?.pause()
    }

    func resumeIfAllowed(_ allowed: Bool) {
        if allowed && !isPausedByUser {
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

    private func releaseActivePlayerOnly() {
        if let obs = endObserver {
            NotificationCenter.default.removeObserver(obs)
            endObserver = nil
        }
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
        activeVideoID = ""
        isPlayingLocalCache = false
    }

    private func releaseStandbyPlayer() {
        standbyPlayer?.pause()
        standbyPlayer?.replaceCurrentItem(with: nil)
        standbyPlayer = nil
        standbyVideoID = ""
        standbyIsLocal = false
    }

    func stopAndRelease() {
        releaseActivePlayerOnly()
        releaseStandbyPlayer()
    }
}

/// Host UIKit mỏng cho mỗi trang video trong UIPageViewController (.vertical).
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

/// Trình cuộn dọc chuẩn iOS (UIPageViewController .vertical) chống nhảy ngược về video đầu & mở khoá cuộn vô tận:
/// - Không bao giờ tự setViewControllers ngược lại khi đang tải ngầm +20 video hay cập nhật cache Rust.
/// - Khi người dùng chạm đáy mà lô video mới vừa nối thêm xong -> tự làm tươi biên dưới của UIPageViewController để vuốt tiếp mượt mà!
private struct VerticalTikTokPager: UIViewControllerRepresentable {
    let videos: [TikTokVideo]
    let isFeedActive: Bool
    let isPausedBySheet: Bool
    let jumpTargetID: String
    let jumpNonce: Int
    @Binding var activeVideoID: String
    let onVideoBecameActive: (String) -> Void
    let onOpenComments: (TikTokVideo) -> Void
    let onShare: (TikTokVideo) -> Void

    private func nextVideo(after id: String) -> TikTokVideo? {
        guard let idx = videos.firstIndex(where: { $0.id == id }), idx + 1 < videos.count else { return nil }
        return videos[idx + 1]
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeUIViewController(context: Context) -> UIPageViewController {
        let pvc = UIPageViewController(transitionStyle: .scroll, navigationOrientation: .vertical, options: nil)
        pvc.view.backgroundColor = .black
        pvc.dataSource = context.coordinator
        pvc.delegate = context.coordinator

        for subview in pvc.view.subviews {
            if let scrollView = subview as? UIScrollView {
                scrollView.contentInsetAdjustmentBehavior = .never
                scrollView.showsVerticalScrollIndicator = false
                scrollView.showsHorizontalScrollIndicator = false
            }
        }

        if let first = videos.first {
            let page = context.coordinator.makePage(for: first)
            context.coordinator.currentVideoID = first.id
            pvc.setViewControllers([page], direction: .forward, animated: false)
            if isFeedActive && !isPausedBySheet {
                TikTokSinglePlayerEngine.shared.activate(
                    video: first,
                    nextVideo: videos.count > 1 ? videos[1] : nil,
                    shouldPlay: true
                )
            }
            DispatchQueue.main.async {
                self.activeVideoID = first.id
                self.onVideoBecameActive(first.id)
            }
        }
        return pvc
    }

    func updateUIViewController(_ pvc: UIPageViewController, context: Context) {
        context.coordinator.parent = self
        guard !videos.isEmpty else {
            TikTokSinglePlayerEngine.shared.stopAndRelease()
            return
        }

        let currentHost = pvc.viewControllers?.first as? ReelPageHostController
        let currentID = currentHost?.videoID ?? ""

        // 1. Nhảy tường minh khi dán link TikTok HD mới hoặc bấm nút Tải tiếp ở cuối trang
        if jumpNonce != context.coordinator.lastHandledJumpNonce,
           !jumpTargetID.isEmpty,
           let jumpTarget = videos.first(where: { $0.id == jumpTargetID }) {
            context.coordinator.lastHandledJumpNonce = jumpNonce
            context.coordinator.currentVideoID = jumpTarget.id
            context.coordinator.wasAtEndBoundary = false
            let page = context.coordinator.makePage(for: jumpTarget)
            pvc.setViewControllers([page], direction: .forward, animated: false)
            TikTokSinglePlayerEngine.shared.activate(
                video: jumpTarget,
                nextVideo: nextVideo(after: jumpTarget.id),
                shouldPlay: isFeedActive && !isPausedBySheet
            )
            DispatchQueue.main.async {
                self.activeVideoID = jumpTarget.id
                self.onVideoBecameActive(jumpTarget.id)
            }
            return
        }

        // 2. Chỉ đặt lại trang khi chưa có trang nào HOẶC danh sách video vừa bị đổi hẳn (tìm kiếm / bấm tải lại)
        if currentHost == nil || !videos.contains(where: { $0.id == currentID }) {
            let target = videos.first(where: { $0.id == context.coordinator.currentVideoID }) ?? videos[0]
            context.coordinator.currentVideoID = target.id
            context.coordinator.wasAtEndBoundary = false
            let page = context.coordinator.makePage(for: target)
            pvc.setViewControllers([page], direction: .forward, animated: false)
            if isFeedActive && !isPausedBySheet {
                TikTokSinglePlayerEngine.shared.activate(
                    video: target,
                    nextVideo: nextVideo(after: target.id),
                    shouldPlay: true
                )
            } else {
                TikTokSinglePlayerEngine.shared.stopAndRelease()
            }
            DispatchQueue.main.async {
                self.activeVideoID = target.id
                self.onVideoBecameActive(target.id)
            }
            return
        }

        // 2b. Nếu người dùng từng chạm video cuối cùng (khi UIKit đã cache viewControllerAfter = nil),
        // ngay khi lô +20 video mới vừa về -> làm tươi neighbor cache trên chính host hiện tại để vuốt xuống tiếp không khựng!
        if let host = currentHost,
           context.coordinator.wasAtEndBoundary,
           !context.coordinator.isTransitioning,
           let idx = videos.firstIndex(where: { $0.id == host.videoID }),
           idx + 1 < videos.count {
            context.coordinator.wasAtEndBoundary = false
            pvc.setViewControllers([host], direction: .forward, animated: false)
        }

        // 3. Đồng bộ trạng thái phát/tắt & nạp sẵn Standby Player cho video kế tiếp
        if !isFeedActive {
            TikTokSinglePlayerEngine.shared.stopAndRelease()
        } else if isPausedBySheet {
            TikTokSinglePlayerEngine.shared.pauseCurrent()
        } else if let currentVideo = videos.first(where: { $0.id == currentID }) {
            TikTokSinglePlayerEngine.shared.activate(
                video: currentVideo,
                nextVideo: nextVideo(after: currentVideo.id),
                shouldPlay: true
            )
        }
    }

    final class Coordinator: NSObject, UIPageViewControllerDataSource, UIPageViewControllerDelegate {
        var parent: VerticalTikTokPager
        var currentVideoID: String = ""
        var lastHandledJumpNonce: Int = 0
        var wasAtEndBoundary: Bool = false
        var isTransitioning: Bool = false

        init(_ parent: VerticalTikTokPager) {
            self.parent = parent
        }

        func makeCardView(for video: TikTokVideo) -> AnyView {
            AnyView(
                TikTokReelCard(
                    video: video,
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
                  let idx = parent.videos.firstIndex(where: { $0.id == host.videoID }) else { return nil }
            guard idx + 1 < parent.videos.count else {
                wasAtEndBoundary = true
                Task { @MainActor in
                    await AppSessionStore.shared.appendNextTikTokBatch(region: "VN", forceRoom: true)
                }
                return nil
            }
            return makePage(for: parent.videos[idx + 1])
        }

        func pageViewController(
            _ pageViewController: UIPageViewController,
            willTransitionTo pendingViewControllers: [UIViewController]
        ) {
            isTransitioning = true
            // Tắt tiếng video hiện tại ngay khi người dùng vừa bắt đầu kéo tay -> triệt tiêu 100% lọt âm thanh!
            Task { @MainActor in
                TikTokSinglePlayerEngine.shared.pauseCurrent()
            }
        }

        func pageViewController(
            _ pageViewController: UIPageViewController,
            didFinishAnimating finished: Bool,
            previousViewControllers: [UIViewController],
            transitionCompleted completed: Bool
        ) {
            isTransitioning = false
            let shouldPlay = parent.isFeedActive && !parent.isPausedBySheet
            guard completed,
                  let currentHost = pageViewController.viewControllers?.first as? ReelPageHostController,
                  let vid = parent.videos.first(where: { $0.id == currentHost.videoID }) else {
                // Vuốt hụt quay lại video cũ -> phát tiếp video hiện tại
                Task { @MainActor in
                    TikTokSinglePlayerEngine.shared.resumeIfAllowed(shouldPlay)
                }
                return
            }

            currentVideoID = vid.id
            let nextVid = parent.nextVideo(after: vid.id)
            if nextVid == nil {
                wasAtEndBoundary = true
            }
            Task { @MainActor [weak self] in
                TikTokSinglePlayerEngine.shared.activate(video: vid, nextVideo: nextVid, shouldPlay: shouldPlay)
                self?.parent.activeVideoID = vid.id
                self?.parent.onVideoBecameActive(vid.id)
            }
        }
    }
}

/// Tab Video đấu trực tiếp nguồn TikTok (Sliding Window 20 -> +20 -> Xoá 20 cũ, giữ tối đa 50 video & <= 50MB đĩa).
struct ShortVideoFeedView: View {
    let isTabActive: Bool
    @ObservedObject private var bridge = CoreBridge.shared
    @ObservedObject private var session = AppSessionStore.shared

    @State private var activeVideoID: String = ""
    @State private var jumpTargetID: String = ""
    @State private var jumpNonce: Int = 0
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
                        Task { await session.loadTikTokFeed(force: true) }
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
                VerticalTikTokPager(
                    videos: session.tiktokVideos,
                    isFeedActive: isTabActive && !bridge.isInCall,
                    isPausedBySheet: activeCommentsVideo != nil || activeShareVideo != nil || showSearchSheet,
                    jumpTargetID: jumpTargetID,
                    jumpNonce: jumpNonce,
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

                // Pill tải thêm không chặn thao tác (hiện khi đang nối lô mới hoặc khi đang ở video cuối)
                let isAtLast = session.tiktokVideos.last?.id == activeVideoID
                if session.isFetchingMoreTikTok || isAtLast {
                    VStack {
                        Spacer()
                        Button {
                            Task {
                                let oldLastID = session.tiktokVideos.last?.id
                                await session.appendNextTikTokBatch(region: "VN", forceRoom: true)
                                if let oldLastID,
                                   let i = session.tiktokVideos.firstIndex(where: { $0.id == oldLastID }),
                                   i + 1 < session.tiktokVideos.count,
                                   activeVideoID == oldLastID {
                                    jumpTargetID = session.tiktokVideos[i + 1].id
                                    jumpNonce += 1
                                }
                            }
                        } label: {
                            HStack(spacing: 6) {
                                if session.isFetchingMoreTikTok {
                                    ProgressView().tint(.white).scaleEffect(0.7)
                                } else {
                                    Image(systemName: "arrow.down.circle.fill")
                                }
                                Text(session.isFetchingMoreTikTok ? "Đang tải thêm video..." : "Tải tiếp")
                                    .font(.system(size: 12, weight: .bold))
                            }
                            .foregroundColor(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(Color.black.opacity(0.62))
                            .cornerRadius(14)
                        }
                        .disabled(session.isFetchingMoreTikTok)
                        .padding(.bottom, 96)
                    }
                    .frame(maxWidth: .infinity)
                }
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
                        await session.loadTikTokFeed(force: true)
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
        .onDisappear {
            TikTokSinglePlayerEngine.shared.stopAndRelease()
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
                                    jumpTargetID = resolved.id
                                    jumpNonce += 1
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
                            Task { await session.loadTikTokFeed(region: "VN", force: true) }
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
    let onOpenComments: () -> Void
    let onShare: () -> Void

    @ObservedObject private var engine = TikTokSinglePlayerEngine.shared
    @State private var liked = false
    @State private var bookmarked = false
    @State private var showDoubleTapHeart = false
    @State private var heartTapPoint: CGPoint = .zero
    @State private var heartTilt: Double = -8
    @State private var discSpinning = false

    private var isActiveCard: Bool {
        engine.activeVideoID == video.id
    }

    private var isCached: Bool {
        (isActiveCard && engine.isPlayingLocalCache)
            || getCachedVideoPath(videoId: video.id, remoteUrl: video.playUrl).hasPrefix("/")
    }

    var body: some View {
        ZStack {
            // 1. Ảnh bìa giữ cố định làm nền + Video Player phủ mượt lên trên (0% chớp đen khi vuốt!)
            GeometryReader { geo in
                ZStack {
                    Color.black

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

                    if isActiveCard, let player = engine.player {
                        FullScreenAVPlayerView(
                            player: player,
                            onSingleTap: {
                                withAnimation(.spring(response: 0.24, dampingFraction: 0.72)) {
                                    engine.togglePlayPause()
                                }
                            },
                            onDoubleTap: { pt in
                                heartTapPoint = pt
                                heartTilt = Double.random(in: -16...16)
                                withAnimation(.spring(response: 0.28, dampingFraction: 0.55)) {
                                    liked = true
                                    showDoubleTapHeart = true
                                }
                                SoundEffectEngine.shared.playMessageSent()
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.62) {
                                    withAnimation(.easeOut(duration: 0.22)) {
                                        showDoubleTapHeart = false
                                    }
                                }
                            }
                        )
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                    } else if isActiveCard {
                        ProgressView().tint(.white)
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
                .clipped()
            }
            .ignoresSafeArea()

            if isActiveCard && engine.isPausedByUser {
                Image(systemName: "play.fill")
                    .font(.system(size: 58, weight: .bold))
                    .foregroundColor(.white.opacity(0.88))
                    .shadow(color: .black.opacity(0.55), radius: 12)
                    .transition(.scale(scale: 0.7).combined(with: .opacity))
                    .allowsHitTesting(false)
            }

            if showDoubleTapHeart {
                Image(systemName: "heart.fill")
                    .font(.system(size: 96))
                    .foregroundStyle(
                        LinearGradient(
                            colors: [Color(red: 1.0, green: 0.18, blue: 0.38), .orange],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .shadow(color: .black.opacity(0.45), radius: 14)
                    .scaleEffect(showDoubleTapHeart ? 1.12 : 0.35)
                    .rotationEffect(.degrees(heartTilt))
                    .position(
                        x: heartTapPoint.x > 0 ? heartTapPoint.x : UIScreen.main.bounds.width * 0.5,
                        y: heartTapPoint.y > 0 ? heartTapPoint.y : UIScreen.main.bounds.height * 0.45
                    )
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

                    VStack(spacing: 15) {
                        reelActionButton(
                            icon: "heart.fill",
                            color: liked ? Color(red: 1.0, green: 0.18, blue: 0.38) : .white,
                            scale: liked ? 1.14 : 1.0,
                            label: formatCompactNumber(video.likesCount + (liked ? 1 : 0))
                        ) {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            withAnimation(.spring(response: 0.26, dampingFraction: 0.55)) {
                                liked.toggle()
                            }
                            if liked { SoundEffectEngine.shared.playMessageSent() }
                        }

                        reelActionButton(
                            icon: "ellipsis.bubble.fill",
                            color: .white,
                            scale: 1.0,
                            label: formatCompactNumber(video.commentsCount)
                        ) {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            onOpenComments()
                        }

                        reelActionButton(
                            icon: "bookmark.fill",
                            color: bookmarked ? .yellow : .white,
                            scale: bookmarked ? 1.12 : 1.0,
                            label: formatCompactNumber(video.sharesCount)
                        ) {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            withAnimation(.spring(response: 0.26, dampingFraction: 0.58)) {
                                bookmarked.toggle()
                            }
                        }

                        reelActionButton(
                            icon: "arrowshape.turn.up.right.fill",
                            color: .white,
                            scale: 1.0,
                            label: "Chia sẻ"
                        ) {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            onShare()
                        }

                        reelActionButton(
                            icon: engine.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                            color: engine.isMuted ? .orange : .white,
                            scale: 1.0,
                            label: engine.isMuted ? "Tắt" : "Loa"
                        ) {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            engine.toggleMute()
                        }

                        // Đĩa nhạc xoay mượt chuẩn TikTok
                        ZStack {
                            Circle()
                                .fill(
                                    LinearGradient(
                                        colors: [Color(white: 0.12), Color(white: 0.28), Color(white: 0.12)],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                                .frame(width: 38, height: 38)
                                .overlay(Circle().stroke(Color.white.opacity(0.35), lineWidth: 1.2))
                            UserAvatarView(url: video.authorAvatar, name: video.authorName, symbol: "music.note", size: 22)
                        }
                        .rotationEffect(.degrees(discSpinning && isActiveCard && !engine.isPausedByUser ? 360 : 0))
                        .animation(
                            isActiveCard && !engine.isPausedByUser
                                ? .linear(duration: 5.5).repeatForever(autoreverses: false)
                                : .default,
                            value: discSpinning && isActiveCard && !engine.isPausedByUser
                        )
                    }
                    .frame(width: 56)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
            }
        }
        .onAppear {
            discSpinning = true
        }
    }

    private func reelActionButton(icon: String, color: Color, scale: CGFloat, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundColor(color)
                    .scaleEffect(scale)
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
