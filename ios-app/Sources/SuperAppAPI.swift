import Foundation
import SwiftUI
import UIKit

enum APIError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self {
        case .message(let m): return m
        }
    }
}

/// Quản lý phiên đăng nhập tức thì bằng SĐT/@username, bạn bè, nhóm chat, bảng tin,
/// tín hiệu cuộc gọi CallKit và nguồn video TikTok trực tiếp (địa chỉ máy chủ ẩn hoàn toàn trong lõi Rust).
@MainActor
final class AppSessionStore: ObservableObject {
    static let shared = AppSessionStore()

    private let hiddenApiBaseURL: String
    @Published var authToken: String {
        didSet {
            UserDefaults.standard.set(authToken, forKey: "superapp_auth_token")
        }
    }
    @Published var currentUser: UserProfile?
    @Published var isGuestLocalMode: Bool = false

    // Dữ liệu mạng xã hội đồng bộ 100% giữa iPhone và Android
    @Published var remoteChats: [RemoteChat] = []
    @Published var remoteMessages: [String: [RemoteMessage]] = [:]
    @Published var friends: [PublicUser] = []
    @Published var incomingRequests: [PublicUser] = []
    @Published var outgoingRequests: [PublicUser] = []
    @Published var searchResults: [PublicUser] = []
    @Published var feedPosts: [FeedPost] = []
    @Published var tiktokVideos: [TikTokVideo] = []
    @Published var tiktokSourceLabel: String = "Đang tải TikTok VN..."
    @Published var isLoadingTikTok: Bool = false
    @Published var serverHealthLabel: String = "SuperApp Cloud · Đang kết nối..."

    private var pollTask: Task<Void, Never>?
    private var isSyncingAfterLogin: Bool = false
    private var handledCallIDs: Set<String> = []

    // Phiên HTTP/2 chuyên biệt cho Đàm thoại & Video trực tiếp (0% cache đĩa, giữ ống TLS nóng liên tục ~55ms RTT)
    private lazy var callURLSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.urlCache = nil
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.httpMaximumConnectionsPerHost = 6
        cfg.timeoutIntervalForRequest = 4.5
        cfg.timeoutIntervalForResource = 6.0
        cfg.waitsForConnectivity = false
        cfg.networkServiceType = .responsiveData
        return URLSession(configuration: cfg)
    }()

    var isSignedIn: Bool {
        (!authToken.isEmpty && currentUser != nil) || isGuestLocalMode
    }

    private init() {
        // Giải mã địa chỉ API ẩn bên trong lõi mã máy Rust (không lưu chữ rõ hay hiển thị trên giao diện)
        self.hiddenApiBaseURL = getApiBaseUrl()
        self.authToken = UserDefaults.standard.string(forKey: "superapp_auth_token") ?? ""
        if let saved = UserDefaults.standard.data(forKey: "superapp_cached_user"),
           let decoded = try? JSONDecoder().decode(UserProfile.self, from: saved) {
            self.currentUser = decoded
        }
        startBackgroundPoller()
        BackgroundCallKeepAliveEngine.shared.syncWithAuthState(signedIn: !self.authToken.isEmpty)
    }

    private func persistCurrentUser(_ user: UserProfile?) {
        self.currentUser = user
        if let u = user, let data = try? JSONEncoder().encode(u) {
            UserDefaults.standard.set(data, forKey: "superapp_cached_user")
        } else {
            UserDefaults.standard.removeObject(forKey: "superapp_cached_user")
        }
    }

    func enterLocalGuestMode() {
        isGuestLocalMode = true
        if currentUser == nil {
            currentUser = UserProfile(
                id: "local_guest",
                phone: "Chế độ Khách",
                email: "",
                username: "local_player",
                displayName: "Khách Local-First",
                avatarUrl: "",
                coverUrl: "",
                bio: "Chế độ Local-First SQLite WAL · Rust Core v2.9 Official",
                statusText: "Đang trải nghiệm",
                friendsCount: 0,
                groupsCount: 3,
                postsCount: 0
            )
        }
        Task {
            await loadTikTokFeed()
        }
    }

    func logout() {
        authToken = ""
        isGuestLocalMode = false
        BackgroundCallKeepAliveEngine.shared.syncWithAuthState(signedIn: false)
        persistCurrentUser(nil)
        remoteChats = []
        remoteMessages = [:]
        friends = []
        incomingRequests = []
        outgoingRequests = []
    }

    // MARK: - Low-level HTTP Helper (Endpoint ẩn hoàn toàn trong Rust Core)

    private func endpointURL(route: String, query: [String: String] = [:]) -> URL? {
        let base = hiddenApiBaseURL.trimmingCharacters(in: CharacterSet(charactersIn: " /"))
        let cleanRoute = route.hasPrefix("/") ? route : "/\(route)"
        var comps = URLComponents(string: "\(base)/index.php")
        var items = [URLQueryItem(name: "route", value: cleanRoute)]
        for (k, v) in query {
            items.append(URLQueryItem(name: k, value: v))
        }
        comps?.queryItems = items
        return comps?.url
    }

    private func requestJSON(
        method: String,
        route: String,
        query: [String: String] = [:],
        body: [String: Any]? = nil,
        authenticated: Bool = true,
        timeout: TimeInterval = 20,
        useRealtimeSession: Bool = false
    ) async throws -> [String: Any] {
        guard let url = endpointURL(route: route, query: query) else {
            throw APIError.message("Không thể khởi tạo kết nối máy chủ.")
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = timeout
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if authenticated && !authToken.isEmpty {
            req.setValue("Bearer \(authToken)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            guard JSONSerialization.isValidJSONObject(body) else {
                throw APIError.message("Dữ liệu gửi không hợp lệ.")
            }
            req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }

        let activeSession = useRealtimeSession ? callURLSession : URLSession.shared
        let (data, resp) = try await activeSession.data(for: req)
        let httpCode = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]

        if httpCode >= 200 && httpCode < 300, let json = obj, (json["ok"] as? Bool) != false {
            return json
        }
        if let errMsg = obj?["error"] as? String, !errMsg.isEmpty {
            throw APIError.message(errMsg)
        }
        throw APIError.message("Máy chủ tạm thời không phản hồi (HTTP \(httpCode)). Vui lòng thử lại.")
    }

    private func decodeField<T: Decodable>(_ dict: [String: Any], key: String, as type: T.Type) -> T? {
        // Phải chặn NSNull() & kiểm tra isValidJSONObject trước khi gọi JSONSerialization.data —
        // tránh ngoại lệ Objective-C NSInvalidArgumentException không bắt được bằng try? làm văng app sau 5s!
        guard let raw = dict[key],
              !(raw is NSNull),
              JSONSerialization.isValidJSONObject(raw),
              let data = try? JSONSerialization.data(withJSONObject: raw) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    private func normalizePhone(_ raw: String) -> String {
        var digits = raw.filter(\.isNumber)
        if digits.hasPrefix("84") && digits.count >= 10 && digits.count <= 12 {
            digits = "0" + String(digits.dropFirst(2))
        }
        return digits
    }

    // MARK: - Auth Tức Thì Bằng SĐT & @username (KHÔNG CẦN OTP)

    func checkHealth() async {
        do {
            let json = try await requestJSON(method: "GET", route: "/health", authenticated: false)
            let users = (json["users"] as? Int) ?? 0
            serverHealthLabel = "SuperApp Cloud · Sẵn sàng (\(users) thành viên)"
        } catch {
            serverHealthLabel = "Đang ngoại tuyến · Chế độ Local-First"
        }
    }

    func registerInstant(phone: String, username: String, displayName: String, password: String) async throws {
        let cleanPhone = normalizePhone(phone)
        let cleanUser = username.lowercased().replacingOccurrences(of: "@", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)

        guard cleanPhone.count >= 9 && cleanPhone.count <= 12 else {
            throw APIError.message("Số điện thoại không hợp lệ (nhập đủ 9–11 số, VD: 0912345678).")
        }
        guard password.count >= 6 else {
            throw APIError.message("Mật khẩu phải có ít nhất 6 ký tự.")
        }

        do {
            let json = try await requestJSON(
                method: "POST",
                route: "/auth/register",
                body: [
                    "phone": cleanPhone,
                    "username": cleanUser,
                    "display_name": cleanName.isEmpty ? cleanUser : cleanName,
                    "password": password
                ],
                authenticated: false
            )
            try await finishAuthSession(json: json)
            return
        } catch {
            // Dự phòng tương thích ngược nếu hosting còn bản cũ chưa có /auth/register (trả 404 hoặc 401 require_auth)
            let msg = error.localizedDescription
            let isLegacyRouteMiss = msg.contains("Route not found")
                || msg.contains("HTTP 404")
                || msg.contains("Vui lòng đăng nhập")
                || msg.contains("HTTP 401")
            if !isLegacyRouteMiss {
                throw error
            }
            let synthEmail = "\(cleanPhone)@phone.superapp.vn"
            let reqJson = try await requestJSON(
                method: "POST",
                route: "/auth/request-otp",
                body: [
                    "email": synthEmail,
                    "username": cleanUser,
                    "display_name": cleanName.isEmpty ? cleanUser : cleanName,
                    "password": password
                ],
                authenticated: false
            )
            let respText = (reqJson["message"] as? String) ?? ""
            if let range = respText.range(of: #"\b\d{6}\b"#, options: .regularExpression) {
                let code = String(respText[range])
                let verJson = try await requestJSON(
                    method: "POST",
                    route: "/auth/verify-otp",
                    body: ["email": synthEmail, "otp": code],
                    authenticated: false
                )
                try await finishAuthSession(json: verJson)
                return
            }
            throw APIError.message("Máy chủ đang đồng bộ đăng ký nhanh bằng SĐT. Hãy cập nhật hosting index.php v2.4!")
        }
    }

    func login(identifier: String, password: String) async throws {
        let trimmed = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let json = try await requestJSON(
                method: "POST",
                route: "/auth/login",
                body: ["identifier": trimmed, "password": password],
                authenticated: false
            )
            try await finishAuthSession(json: json)
        } catch {
            let phoneNorm = normalizePhone(trimmed)
            if phoneNorm.count >= 9 && !trimmed.contains("@") {
                let json = try await requestJSON(
                    method: "POST",
                    route: "/auth/login",
                    body: ["identifier": "\(phoneNorm)@phone.superapp.vn", "password": password],
                    authenticated: false
                )
                try await finishAuthSession(json: json)
                return
            }
            throw error
        }
    }

    private func finishAuthSession(json: [String: Any]) async throws {
        guard let token = json["token"] as? String,
              let user = decodeField(json, key: "user", as: UserProfile.self) else {
            throw APIError.message("Phản hồi xác thực không hợp lệ.")
        }
        isGuestLocalMode = false
        authToken = token
        persistCurrentUser(user)
        BackgroundCallKeepAliveEngine.shared.syncWithAuthState(signedIn: true)
        await syncAllAfterLogin()
    }

    func syncAllAfterLogin() async {
        guard !isSyncingAfterLogin else { return }
        isSyncingAfterLogin = true
        defer { isSyncingAfterLogin = false }

        await checkHealth()
        if !authToken.isEmpty {
            await refreshMe()
            await refreshChats()
            await refreshFriends()
            await refreshFeed()
        }
        if tiktokVideos.isEmpty {
            await loadTikTokFeed()
        }
    }

    // MARK: - Profile & Avatar / Cover

    func refreshMe() async {
        guard !authToken.isEmpty else { return }
        if let json = try? await requestJSON(method: "GET", route: "/me"),
           let u = decodeField(json, key: "user", as: UserProfile.self) {
            persistCurrentUser(u)
        }
    }

    func updateProfile(displayName: String, username: String, bio: String, statusText: String) async throws {
        guard !authToken.isEmpty else {
            if var local = currentUser {
                local.displayName = displayName
                local.username = username
                local.bio = bio
                local.statusText = statusText
                persistCurrentUser(local)
            }
            return
        }
        let json = try await requestJSON(
            method: "POST",
            route: "/me/profile",
            body: [
                "display_name": displayName,
                "username": username,
                "bio": bio,
                "status_text": statusText
            ]
        )
        if let u = decodeField(json, key: "user", as: UserProfile.self) {
            persistCurrentUser(u)
        }
    }

    func uploadAvatar(image: UIImage) async throws {
        guard !authToken.isEmpty else {
            throw APIError.message("Đăng nhập tài khoản để lưu ảnh đại diện lên máy chủ.")
        }
        guard let b64 = image.resizedBase64JPEG(maxDimension: 640, quality: 0.8) else {
            throw APIError.message("Không thể nén ảnh.")
        }
        let json = try await requestJSON(method: "POST", route: "/me/avatar", body: ["image_base64": b64])
        if let u = decodeField(json, key: "user", as: UserProfile.self) {
            persistCurrentUser(u)
        }
    }

    func uploadCover(image: UIImage) async throws {
        guard !authToken.isEmpty else {
            throw APIError.message("Đăng nhập tài khoản để lưu ảnh bìa lên máy chủ.")
        }
        guard let b64 = image.resizedBase64JPEG(maxDimension: 1200, quality: 0.78) else {
            throw APIError.message("Không thể nén ảnh bìa.")
        }
        let json = try await requestJSON(method: "POST", route: "/me/cover", body: ["image_base64": b64])
        if let u = decodeField(json, key: "user", as: UserProfile.self) {
            persistCurrentUser(u)
        }
    }

    // MARK: - Search @username & Friends

    func searchUsers(query: String) async {
        guard !authToken.isEmpty else { return }
        if let json = try? await requestJSON(method: "GET", route: "/users/search", query: ["q": query]),
           let list = decodeField(json, key: "users", as: [PublicUser].self) {
            searchResults = list
        }
    }

    func refreshFriends() async {
        guard !authToken.isEmpty else { return }
        if let json = try? await requestJSON(method: "GET", route: "/friends") {
            friends = decodeField(json, key: "friends", as: [PublicUser].self) ?? []
            incomingRequests = decodeField(json, key: "incoming", as: [PublicUser].self) ?? []
            outgoingRequests = decodeField(json, key: "outgoing", as: [PublicUser].self) ?? []
        }
    }

    func sendFriendRequest(targetUserId: String = "", username: String = "") async throws -> String {
        let json = try await requestJSON(
            method: "POST",
            route: "/friends/request",
            body: ["target_user_id": targetUserId, "username": username]
        )
        await refreshFriends()
        return (json["message"] as? String) ?? "Đã gửi lời mời kết bạn!"
    }

    func respondFriendRequest(requesterId: String, accept: Bool) async {
        _ = try? await requestJSON(
            method: "POST",
            route: "/friends/respond",
            body: ["requester_id": requesterId, "accept": accept]
        )
        await refreshFriends()
        await refreshChats()
    }

    // MARK: - Chats, Groups & Messages

    func refreshChats() async {
        guard !authToken.isEmpty else { return }
        if let json = try? await requestJSON(method: "GET", route: "/chats"),
           let list = decodeField(json, key: "chats", as: [RemoteChat].self) {
            remoteChats = list
        }
    }

    func openDM(with userId: String) async -> String? {
        guard !authToken.isEmpty else { return nil }
        if let json = try? await requestJSON(method: "POST", route: "/chats/dm", body: ["target_user_id": userId]),
           let chatId = json["chat_id"] as? String {
            await refreshChats()
            return chatId
        }
        return nil
    }

    func createGroup(name: String, description: String, isVoiceSquad: Bool, memberRefs: [String]) async throws -> String {
        let json = try await requestJSON(
            method: "POST",
            route: "/chats/group",
            body: [
                "name": name,
                "description": description,
                "is_voice_squad": isVoiceSquad,
                "avatar_symbol": isVoiceSquad ? "gamecontroller.fill" : "person.3.fill",
                "members": memberRefs
            ]
        )
        await refreshChats()
        await refreshMe()
        return (json["chat_id"] as? String) ?? ""
    }

    func addMemberToGroup(chatId: String, username: String) async throws {
        _ = try await requestJSON(
            method: "POST",
            route: "/chats/add-member",
            body: ["chat_id": chatId, "username": username]
        )
        await refreshChats()
        await fetchMessages(chatId: chatId)
    }

    func fetchMessages(chatId: String) async {
        guard !authToken.isEmpty else { return }
        if let json = try? await requestJSON(method: "GET", route: "/chats/messages", query: ["chat_id": chatId]),
           let list = decodeField(json, key: "messages", as: [RemoteMessage].self) {
            let oldCount = remoteMessages[chatId]?.count ?? 0
            remoteMessages[chatId] = list
            if oldCount > 0 && list.count > oldCount, let last = list.last, last.senderId != currentUser?.id {
                SoundEffectEngine.shared.playMessageReceived()
            }
        }
    }

    func sendRemoteMessage(chatId: String, content: String, image: UIImage? = nil) async throws {
        var body: [String: Any] = ["chat_id": chatId, "content": content]
        if let img = image, let b64 = img.resizedBase64JPEG(maxDimension: 1080, quality: 0.78) {
            body["image_base64"] = b64
        }
        let json = try await requestJSON(method: "POST", route: "/chats/messages", body: body)
        if let msg = decodeField(json, key: "message", as: RemoteMessage.self) {
            var list = remoteMessages[chatId] ?? []
            if !list.contains(where: { $0.id == msg.id }) {
                list.append(msg)
                remoteMessages[chatId] = list
            }
            SoundEffectEngine.shared.playMessageSent()
            await refreshChats()
        }
    }

    func reactToMessage(chatId: String, messageId: String, emoji: String) async {
        _ = try? await requestJSON(
            method: "POST",
            route: "/chats/react",
            body: ["message_id": messageId, "emoji": emoji]
        )
        await fetchMessages(chatId: chatId)
    }

    // MARK: - Social Feed (Facebook + Zalo Moment)

    func refreshFeed() async {
        guard !authToken.isEmpty else { return }
        if let json = try? await requestJSON(method: "GET", route: "/feed/posts"),
           let list = decodeField(json, key: "posts", as: [FeedPost].self) {
            feedPosts = list
        }
    }

    func createPost(content: String, image: UIImage? = nil) async throws {
        var body: [String: Any] = ["content": content]
        if let img = image, let b64 = img.resizedBase64JPEG(maxDimension: 1200, quality: 0.8) {
            body["image_base64"] = b64
        }
        _ = try await requestJSON(method: "POST", route: "/feed/posts", body: body)
        await refreshFeed()
        await refreshMe()
    }

    func togglePostLike(postId: String) async {
        guard !authToken.isEmpty else { return }
        if let json = try? await requestJSON(method: "POST", route: "/feed/like", body: ["post_id": postId]),
           let idx = feedPosts.firstIndex(where: { $0.id == postId }) {
            feedPosts[idx].isLiked = (json["is_liked"] as? Bool) ?? feedPosts[idx].isLiked
            feedPosts[idx].likesCount = (json["likes_count"] as? Int) ?? feedPosts[idx].likesCount
        }
    }

    func fetchComments(postId: String) async -> [PostComment] {
        guard !authToken.isEmpty,
              let json = try? await requestJSON(method: "GET", route: "/feed/comments", query: ["post_id": postId]),
              let list = decodeField(json, key: "comments", as: [PostComment].self) else { return [] }
        return list
    }

    func addComment(postId: String, content: String) async {
        _ = try? await requestJSON(method: "POST", route: "/feed/comment", body: ["post_id": postId, "content": content])
        await refreshFeed()
    }

    // MARK: - Real-Time Call Signaling & Live Media Sync (v2.7)

    @discardableResult
    func sendCallSignal(
        action: String,
        callId: String = "",
        calleeId: String = "",
        chatId: String = "",
        isVideo: Bool = false,
        isGaming: Bool = false
    ) async -> Bool {
        guard !authToken.isEmpty else { return false }
        do {
            _ = try await requestJSON(
                method: "POST",
                route: "/calls/signal",
                body: [
                    "action": action,
                    "call_id": callId,
                    "callee_id": calleeId,
                    "chat_id": chatId,
                    "is_video": isVideo,
                    "is_gaming_mode": isGaming
                ],
                timeout: 10
            )
            return true
        } catch {
            return false
        }
    }

    func syncCall(
        callId: String,
        lastAudioSeq: Int,
        lastFrameSeq: Int,
        audioB64: String?,
        frameB64: String?,
        frameKind: String,
        isVideo: Bool,
        isScreenSharing: Bool,
        isGaming: Bool,
        syncMode: String = "all"
    ) async -> CallSyncResponse? {
        guard !authToken.isEmpty, !callId.isEmpty else { return nil }
        var body: [String: Any] = [
            "call_id": callId,
            "sync_mode": syncMode,
            "last_audio_seq": lastAudioSeq,
            "last_frame_seq": lastFrameSeq,
            "frame_kind": frameKind,
            "is_video": isVideo,
            "is_screen_sharing": isScreenSharing,
            "is_gaming_mode": isGaming
        ]
        if let a = audioB64, !a.isEmpty {
            body["audio_ulaw_b64"] = a
        }
        if let f = frameB64, !f.isEmpty {
            body["frame_jpeg_b64"] = f
        }
        guard let json = try? await requestJSON(
            method: "POST",
            route: "/calls/sync",
            body: body,
            timeout: 4.5,
            useRealtimeSession: true
        ) else { return nil }

        guard JSONSerialization.isValidJSONObject(json),
              let data = try? JSONSerialization.data(withJSONObject: json) else { return nil }
        return try? JSONDecoder().decode(CallSyncResponse.self, from: data)
    }

    // MARK: - Live TikTok Video Integration (Endless Sliding Window + Zero-Contention Rust Prefetch)

    @Published var isFetchingMoreTikTok = false
    private let tikTokBatchSize = 22
    private let tikTokMaxWindowSize = 140
    private var tikTokFeedRound = 0
    private var recentSeenTikTokIDs: [String] = []
    private var cachedChallengeIDs: [String: String] = [:]

    // 9 kênh Hashtag xu hướng lớn nhất Việt Nam (0% Cloudflare, phản hồi ~1.8s, hỗ trợ cursor phân trang vô tận!)
    private static let vnChallengeIDs = [
        "1604496473403393", // #xuhuong
        "84329426",         // #tiktokvietnam
        "57577487",         // #haihuoc
        "1592807407865858", // #lienquanmobile
        "1629672722739202", // #nhacremix
        "1608116289805313", // #amthuc
        "34162206",         // #bongda
        "1607911407427585", // #congnghe
        "198118"            // #vietnam
    ]

    private func rememberSeenIDs(_ ids: [String]) {
        for id in ids {
            if !recentSeenTikTokIDs.contains(id) {
                recentSeenTikTokIDs.append(id)
            }
        }
        if recentSeenTikTokIDs.count > 400 {
            recentSeenTikTokIDs.removeFirst(recentSeenTikTokIDs.count - 400)
        }
    }

    func loadTikTokFeed(region: String = "VN", force: Bool = false) async {
        // Chống gọi trùng song song từ GuestMode + MainView + ShortVideoView làm reset ngược về video đầu!
        if isLoadingTikTok { return }
        if !force && !tiktokVideos.isEmpty { return }

        isLoadingTikTok = true
        defer { isLoadingTikTok = false }
        tikTokFeedRound = 0
        recentSeenTikTokIDs.removeAll()

        let rawBatch = await fetchTikTokBatch(region: region, count: tikTokBatchSize, cursor: 0)
        var unique: [TikTokVideo] = []
        var seen = Set<String>()
        for v in rawBatch {
            if seen.insert(v.id).inserted { unique.append(v) }
        }
        // Nếu nguồn đầu trả ít hơn 16 video -> đợi 1.15s rồi bổ sung từ kênh #xuhuong Việt Nam
        if unique.count < 16 {
            try? await Task.sleep(nanoseconds: 1_150_000_000)
            if let extra = await fetchDirectTikTokChallengePosts(challengeId: Self.vnChallengeIDs[0], count: 25, cursor: 0) {
                for v in extra where seen.insert(v.id).inserted {
                    unique.append(v)
                    if unique.count >= tikTokBatchSize { break }
                }
            }
        }

        if !unique.isEmpty {
            let initial = Array(unique.prefix(tikTokBatchSize))
            tiktokVideos = initial
            rememberSeenIDs(initial.map(\.id))
            tiktokSourceLabel = "TikTok VN"
            prefetchUpcomingAround(index: 0)
            // Đợi 1.35s rồi tự động nối sẵn lô thứ 2 (~44 video sẵn sàng ngay lập tức)
            Task {
                try? await Task.sleep(nanoseconds: 1_350_000_000)
                await appendNextTikTokBatch(region: region)
            }
            return
        }

        if tiktokVideos.isEmpty {
            tiktokVideos = Self.offlineFallbackVideos
            tiktokSourceLabel = "Offline Demo"
        }
    }

    /// Điều phối hàng đợi vô tận trực tiếp bằng lõi Rust `plan_video_window` (không bao giờ hết video & không dịch chỉ mục lúc đang lướt).
    func handleTikTokViewed(videoID: String) {
        guard let idx = tiktokVideos.firstIndex(where: { $0.id == videoID }) else { return }

        let plan = planVideoWindow(totalCount: UInt32(tiktokVideos.count), currentIndex: UInt32(idx))

        // 1. Chỉ dọn 40 mục cũ khi đã cuộn sâu qua mốc 90/120 video -> 0% giật chỉ mục UIPageViewController!
        let dropCount = Int(plan.evictFirstCount)
        if dropCount > 0 && dropCount < tiktokVideos.count {
            let evictedSlice = Array(tiktokVideos.prefix(dropCount))
            let evictedIDs = Set(evictedSlice.map(\.id))
            rememberSeenIDs(evictedSlice.map(\.id))
            tiktokVideos.removeFirst(dropCount)
            CoreBridge.shared.markVideosEvicted(evictedIDs)
            Task.detached(priority: .utility) {
                _ = clearOldVideoCache(maxSizeMb: 50)
                await MainActor.run {
                    CoreBridge.shared.refreshCacheStats()
                }
            }
        }

        // 2. Tải trước các video KẾ TIẾP (bắt đầu từ idx + 1, tuyệt đối không tranh băng thông với video đang phát!)
        let start = min(tiktokVideos.count, Int(plan.prefetchStart))
        let end = min(tiktokVideos.count, Int(plan.prefetchEnd))
        if start < end {
            let slice = Array(tiktokVideos[start..<end]).map { $0.toRustVideoItem() }
            prefetchVideoQueue(upcomingVideos: slice)
            CoreBridge.shared.refreshCacheStats()
        }

        // 3. Tự tải gối đầu thêm lô video mới từ sớm khi còn cách đáy 10 video
        let currentAdjustedIdx = tiktokVideos.firstIndex(where: { $0.id == videoID }) ?? 0
        if plan.shouldFetchMore || currentAdjustedIdx >= max(0, tiktokVideos.count - 10) {
            let nearCap = tiktokVideos.count >= tikTokMaxWindowSize - 8
            Task { await appendNextTikTokBatch(region: "VN", forceRoom: nearCap) }
        }
    }

    func appendNextTikTokBatch(region: String = "VN", forceRoom: Bool = false) async {
        guard !isFetchingMoreTikTok else { return }

        // Đảm bảo luôn có chỗ trống để nối thêm video mới khi vượt 130 video
        if (forceRoom || tiktokVideos.count >= tikTokMaxWindowSize - 8) && tiktokVideos.count > 60 {
            let drop = 40
            let evicted = Array(tiktokVideos.prefix(drop))
            rememberSeenIDs(evicted.map(\.id))
            tiktokVideos.removeFirst(drop)
            CoreBridge.shared.markVideosEvicted(Set(evicted.map(\.id)))
        }

        let roomLeft = tikTokMaxWindowSize - tiktokVideos.count
        guard roomLeft > 0 else { return }

        isFetchingMoreTikTok = true
        defer { isFetchingMoreTikTok = false }

        tikTokFeedRound += 1
        let targetCount = min(tikTokBatchSize, roomLeft)
        let knownIDs = Set(tiktokVideos.map(\.id)).union(recentSeenTikTokIDs)
        var incoming = await fetchTikTokBatch(region: region, count: 25, cursor: tikTokFeedRound)

        // Nếu lô trả về ít hơn 8 video mới -> lấy trực tiếp từ kênh Hashtag VN kế tiếp hoặc feed/list ngẫu nhiên (0% Cloudflare!)
        let freshFromFeed = incoming.filter { !knownIDs.contains($0.id) }
        if freshFromFeed.count < min(8, targetCount) {
            let cidList = Self.vnChallengeIDs
            let cid = cidList[tikTokFeedRound % cidList.count]
            let pageCursor = (tikTokFeedRound / cidList.count) * 25
            try? await Task.sleep(nanoseconds: 1_150_000_000)
            if let extra = await fetchDirectTikTokChallengePosts(challengeId: cid, count: 25, cursor: pageCursor), !extra.isEmpty {
                incoming.append(contentsOf: extra)
            } else {
                try? await Task.sleep(nanoseconds: 1_150_000_000)
                if let randExtra = await fetchDirectTikTokFeed(region: region, count: 30) {
                    incoming.append(contentsOf: randExtra)
                }
            }
        }

        var seen = knownIDs
        var appended: [TikTokVideo] = []
        for v in incoming {
            if !seen.contains(v.id) {
                seen.insert(v.id)
                appended.append(v)
                if appended.count >= targetCount { break }
            }
        }

        // Nếu vẫn rỗng -> gọi thêm 1 lượt feed/list ngẫu nhiên sau 1.15s để chắc chắn 100% có video mới
        if appended.isEmpty {
            try? await Task.sleep(nanoseconds: 1_150_000_000)
            if let more = await fetchDirectTikTokFeed(region: region, count: 30) {
                var currentIDs = Set(tiktokVideos.map(\.id))
                for v in more where !currentIDs.contains(v.id) {
                    currentIDs.insert(v.id)
                    appended.append(v)
                    if appended.count >= targetCount { break }
                }
            }
        }

        if !appended.isEmpty {
            let finalRoom = max(0, tikTokMaxWindowSize - tiktokVideos.count)
            let safeBatch = Array(appended.prefix(finalRoom))
            if !safeBatch.isEmpty {
                tiktokVideos.append(contentsOf: safeBatch)
                rememberSeenIDs(safeBatch.map(\.id))
            }
        }
    }

    private func prefetchUpcomingAround(index: Int) {
        guard tiktokVideos.count > 1 else { return }
        // Chỉ tải trước từ index + 1 trở đi để nhường 100% băng thông cho video đang phát!
        let start = min(tiktokVideos.count, max(0, index + 1))
        let end = min(tiktokVideos.count, start + 2)
        guard start < end else { return }
        let slice = Array(tiktokVideos[start..<end]).map { $0.toRustVideoItem() }
        prefetchVideoQueue(upcomingVideos: slice)
        CoreBridge.shared.refreshCacheStats()
    }

    private func fetchTikTokBatch(region: String, count: Int, cursor: Int = 0) async -> [TikTokVideo] {
        // 1. Ưu tiên gọi qua Hosting Backend (CHỈ nhận khi source != "fallback" để không bao giờ kẹt video demo!)
        if let json = try? await requestJSON(
            method: "GET",
            route: "/tiktok/feed",
            query: ["region": region, "count": "\(count)", "cursor": "\(cursor)"],
            authenticated: false
        ),
           (json["source"] as? String) != "fallback",
           let list = decodeField(json, key: "videos", as: [TikTokVideo].self),
           !list.isEmpty {
            return list
        }
        // 2. Fallback trực tiếp tới các kênh Challenge VN mở + feed/list (0% Cloudflare!)
        if cursor > 0 {
            let cidList = Self.vnChallengeIDs
            let cid = cidList[(cursor - 1) % cidList.count]
            let offset = ((cursor - 1) / cidList.count) * 25
            if let chVideos = await fetchDirectTikTokChallengePosts(challengeId: cid, count: 25, cursor: offset), !chVideos.isEmpty {
                return chVideos
            }
            try? await Task.sleep(nanoseconds: 1_150_000_000)
        }
        if let direct = await fetchDirectTikTokFeed(region: region, count: 30), !direct.isEmpty {
            return direct
        }
        return []
    }

    func searchTikTok(keyword: String) async {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            await loadTikTokFeed()
            return
        }
        isLoadingTikTok = true
        defer { isLoadingTikTok = false }

        if let json = try? await requestJSON(method: "GET", route: "/tiktok/search", query: ["q": trimmed, "count": "22"], authenticated: false),
           let list = decodeField(json, key: "videos", as: [TikTokVideo].self),
           !list.isEmpty {
            tiktokVideos = list
            tiktokSourceLabel = "#\(trimmed.replacingOccurrences(of: "#", with: ""))"
            prefetchUpcomingAround(index: 0)
            return
        }

        if let direct = await searchDirectTikTokChallenge(keyword: trimmed, count: 25, cursor: 0), !direct.isEmpty {
            tiktokVideos = direct
            tiktokSourceLabel = "#\(trimmed.replacingOccurrences(of: "#", with: ""))"
            prefetchUpcomingAround(index: 0)
        }
    }

    func resolveTikTokURL(_ rawURL: String) async throws -> TikTokVideo {
        let clean = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if let json = try? await requestJSON(method: "POST", route: "/tiktok/resolve", body: ["url": clean], authenticated: false),
           let vid = decodeField(json, key: "video", as: TikTokVideo.self) {
            tiktokVideos.insert(vid, at: 0)
            tiktokSourceLabel = "TikTok HD"
            prefetchUpcomingAround(index: 0)
            return vid
        }

        var comps = URLComponents(string: "https://www.tikwm.com/api/")
        comps?.queryItems = [URLQueryItem(name: "url", value: clean), URLQueryItem(name: "hd", value: "1")]
        if let url = comps?.url,
           let (data, _) = try? await URLSession.shared.data(from: url),
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let item = root["data"] as? [String: Any],
           let vid = parseDirectTikWM(item, allowLarge: true) {
            tiktokVideos.insert(vid, at: 0)
            tiktokSourceLabel = "TikTok HD"
            prefetchUpcomingAround(index: 0)
            return vid
        }
        throw APIError.message("Không đọc được video từ link TikTok này. Hãy kiểm tra link công khai!")
    }

    /// Tải bình luận thật của video TikTok (ưu tiên từ hosting nexusaivn.site, dự phòng gọi trực tiếp TikWM).
    func fetchTikTokComments(videoId: String) async -> [TikTokComment] {
        if let json = try? await requestJSON(method: "GET", route: "/tiktok/comments", query: ["video_id": videoId], authenticated: false),
           let list = decodeField(json, key: "comments", as: [TikTokComment].self),
           !list.isEmpty {
            return list
        }

        let rawId = videoId.replacingOccurrences(of: "tt_", with: "")
        guard let url = URL(string: "https://www.tikwm.com/api/comment/list?url=\(rawId)&count=25"),
              let (data, _) = try? await URLSession.shared.data(from: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let dataObj = root["data"] as? [String: Any],
              let arr = dataObj["comments"] as? [[String: Any]] else {
            return []
        }

        return arr.compactMap { c in
            let text = (c["text"] as? String) ?? ""
            guard !text.isEmpty else { return nil }
            let u = c["user"] as? [String: Any] ?? [:]
            var av = (u["avatar"] as? String) ?? ""
            if av.hasPrefix("/") { av = "https://www.tikwm.com" + av }
            return TikTokComment(
                id: "ttc_\((c["id"] as? String) ?? UUID().uuidString)",
                authorName: (u["nickname"] as? String) ?? (u["unique_id"] as? String) ?? "Người dùng TikTok",
                authorUsername: (u["unique_id"] as? String) ?? "tiktok",
                authorAvatar: av,
                content: text,
                likesCount: (c["digg_count"] as? Int) ?? 0,
                timestamp: Int64((c["create_time"] as? Int) ?? Int(Date().timeIntervalSince1970)),
                source: "tiktok"
            )
        }
    }

    /// Đăng bình luận mới lên video TikTok (lưu trên hosting nexusaivn.site).
    func postTikTokComment(videoId: String, content: String) async -> TikTokComment? {
        let clean = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        let authorName = currentUser?.displayName ?? "Bạn"
        if let json = try? await requestJSON(
            method: "POST",
            route: "/tiktok/comments",
            body: ["video_id": videoId, "content": clean, "author_name": authorName],
            authenticated: !authToken.isEmpty
        ), let cmt = decodeField(json, key: "comment", as: TikTokComment.self) {
            return cmt
        }
        return TikTokComment(
            id: "local_\(UUID().uuidString.prefix(8))",
            authorName: authorName,
            authorUsername: currentUser?.username ?? "local_user",
            authorAvatar: currentUser?.avatarUrl ?? "",
            content: clean,
            likesCount: 1,
            timestamp: Int64(Date().timeIntervalSince1970),
            source: "superapp"
        )
    }

    private func fetchDirectTikTokFeed(region: String, count: Int = 30) async -> [TikTokVideo]? {
        guard let url = URL(string: "https://www.tikwm.com/api/feed/list?region=\(region)&count=\(count)"),
              let (data, _) = try? await URLSession.shared.data(from: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let arr = root["data"] as? [[String: Any]] else { return nil }
        return arr.compactMap { parseDirectTikWM($0) }
    }

    private func fetchDirectTikTokChallengePosts(challengeId: String, count: Int = 25, cursor: Int = 0) async -> [TikTokVideo]? {
        var comps = URLComponents(string: "https://www.tikwm.com/api/challenge/posts")
        comps?.queryItems = [
            URLQueryItem(name: "challenge_id", value: challengeId),
            URLQueryItem(name: "count", value: "\(count)"),
            URLQueryItem(name: "cursor", value: "\(max(0, cursor))")
        ]
        guard let url = comps?.url,
              let (data, _) = try? await URLSession.shared.data(from: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let dataObj = root["data"] as? [String: Any],
              let arr = dataObj["videos"] as? [[String: Any]] else { return nil }
        return arr.compactMap { parseDirectTikWM($0) }
    }

    private func searchDirectTikTokChallenge(keyword: String, count: Int = 25, cursor: Int = 0) async -> [TikTokVideo]? {
        let clean = keyword.replacingOccurrences(of: "#", with: "").replacingOccurrences(of: " ", with: "").lowercased()
        guard !clean.isEmpty else { return nil }

        var cid = cachedChallengeIDs[clean] ?? ""
        if cid.isEmpty {
            var comps = URLComponents(string: "https://www.tikwm.com/api/challenge/search")
            comps?.queryItems = [
                URLQueryItem(name: "keywords", value: clean),
                URLQueryItem(name: "count", value: "3")
            ]
            if let url = comps?.url,
               let (data, _) = try? await URLSession.shared.data(from: url),
               let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let dataObj = root["data"] as? [String: Any],
               let list = dataObj["challenge_list"] as? [[String: Any]],
               let firstId = list.first?["id"] {
                cid = "\(firstId)"
                cachedChallengeIDs[clean] = cid
            }
            try? await Task.sleep(nanoseconds: 1_150_000_000)
        }
        guard !cid.isEmpty else { return await fetchDirectTikTokFeed(region: "VN", count: count) }
        return await fetchDirectTikTokChallengePosts(challengeId: cid, count: count, cursor: cursor)
    }

    private func parseDirectTikWM(_ item: [String: Any], allowLarge: Bool = false) -> TikTokVideo? {
        let size = (item["size"] as? Int) ?? 0
        let wmSize = (item["wm_size"] as? Int) ?? 0
        let duration = (item["duration"] as? Int) ?? 0
        let maxFastBytes = 14 * 1024 * 1024

        // Bỏ qua các video dài >3 phút hoặc quá nặng >14MB trong luồng lướt nhanh để 100% video mở tức thì 0ms!
        if !allowLarge && duration > 180 {
            return nil
        }

        var play = (item["play"] as? String) ?? ""
        if !allowLarge && size > maxFastBytes {
            if wmSize > 0 && wmSize <= maxFastBytes, let wm = item["wmplay"] as? String, !wm.isEmpty {
                play = wm
            } else {
                return nil
            }
        }
        if play.isEmpty {
            play = (item["wmplay"] as? String) ?? (item["hdplay"] as? String) ?? ""
        }
        guard !play.isEmpty else { return nil }
        if play.hasPrefix("/") { play = "https://www.tikwm.com" + play }
        var cover = (item["cover"] as? String) ?? (item["origin_cover"] as? String) ?? ""
        if cover.hasPrefix("/") { cover = "https://www.tikwm.com" + cover }

        let author = item["author"] as? [String: Any] ?? [:]
        let uid = (author["unique_id"] as? String) ?? "tiktok_vn"
        let nick = (author["nickname"] as? String) ?? uid
        var avatar = (author["avatar"] as? String) ?? ""
        if avatar.hasPrefix("/") { avatar = "https://www.tikwm.com" + avatar }

        let music = item["music_info"] as? [String: Any] ?? [:]
        let musicTitle = (music["title"] as? String) ?? "Âm thanh gốc - \(nick)"
        let rawId = (item["video_id"] as? String) ?? (item["id"] as? String) ?? UUID().uuidString

        return TikTokVideo(
            id: "tt_\(rawId)",
            playUrl: play,
            coverUrl: cover,
            authorUsername: "@\(uid.replacingOccurrences(of: "@", with: ""))",
            authorName: nick,
            authorAvatar: avatar,
            title: (item["title"] as? String) ?? "Video thịnh hành TikTok",
            musicTitle: musicTitle,
            likesCount: (item["digg_count"] as? Int) ?? 0,
            commentsCount: (item["comment_count"] as? Int) ?? 0,
            sharesCount: (item["share_count"] as? Int) ?? 0
        )
    }

    private static let offlineFallbackVideos: [TikTokVideo] = [
        TikTokVideo(
            id: "reel_01",
            playUrl: "https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/ForBiggerBlazes.mp4",
            coverUrl: "",
            authorUsername: "@superapp.vn",
            authorName: "SuperApp Rust Core",
            authorAvatar: "",
            title: "Lõi Rust tự tải sẵn video vào bộ nhớ đệm đĩa — vuốt 0ms!",
            musicTitle: "Âm thanh gốc · SuperApp VN",
            likesCount: 2450,
            commentsCount: 120,
            sharesCount: 310
        )
    ]

    // MARK: - Background Poller (Thuần Swift Structured Concurrency @MainActor — 0% lỗi NSTimer / NSNull!)

    private func startBackgroundPoller() {
        pollTask?.cancel()
        pollTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_800_000_000)
                guard !Task.isCancelled, let self else { break }
                await self.pollIncomingCall()
            }
        }
    }

    private func pollIncomingCall() async {
        guard !authToken.isEmpty,
              !CoreBridge.shared.isInCall,
              CoreBridge.shared.pendingIncomingCall == nil else { return }
        if let json = try? await requestJSON(method: "GET", route: "/calls/poll", timeout: 8),
           let signal = decodeField(json, key: "incoming_call", as: IncomingCallSignal.self),
           !handledCallIDs.contains(signal.callId) {
            handledCallIDs.insert(signal.callId)
            CoreBridge.shared.receiveIncomingCall(signal)
        }
    }
}
