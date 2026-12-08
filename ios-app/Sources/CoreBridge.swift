import Foundation
import SwiftUI
import UserNotifications

enum AppThemeOption: String, CaseIterable {
    case dark = "Tối"
    case light = "Sáng"
    case system = "Hệ thống"
}

/// Cầu nối thread-safe giữa Rust Core (UniFFI), RealTimeCallMediaEngine (Thoại Wideband 16kHz + ReplayKit Share MH),
/// BackgroundCallKeepAliveEngine (nhận cuộc gọi khi thoát app), SoundEffectEngine và SwiftUI.
final class CoreBridge: ObservableObject, AppEventHandler, @unchecked Sendable {
    static let shared = CoreBridge()

    @Published var isConnected: Bool = true
    @Published var connectionStatus: String = "Đang khởi tạo Rust Core..."
    @Published var rooms: [ChatRoom] = []
    @Published var messagesByChat: [String: [ChatMessage]] = [:]

    // Trạng thái cuộc gọi Thời Gian Thực (KHÔNG gọi ảo — chỉ kết nối khi người nhận thực sự bấm Chấp nhận)
    @Published var callState: String = "IDLE"
    @Published var activeCallID: String = ""
    @Published var activeCallTarget: String = ""
    @Published var activeCallAvatar: String = ""
    @Published var isInCall: Bool = false
    @Published var isCallConnected: Bool = false
    @Published var isVideoCall: Bool = false
    @Published var isFrontCamera: Bool = true
    @Published var isGamingMode: Bool = false
    @Published var isMicMuted: Bool = false
    @Published var isSpeakerOn: Bool = true
    @Published var callElapsedSeconds: Int = 0
    @Published var showCallDashboard: Bool = false
    @Published var audioProfileNote: String = "Chưa kích hoạt"

    // Cuộc gọi đến thật (hiện toàn màn hình + thông báo banner/khoá màn hình iOS)
    @Published var pendingIncomingCall: IncomingCallSignal? = nil
    @Published var callStatusBanner: String = ""
    @Published var peerVideoActive: Bool = false
    @Published var peerScreenSharing: Bool = false

    let micMonitor = MicLevelMonitor()

    // Trạng thái Video Pre-fetcher & Disk Cache
    @Published var prefetchedVideoIDs: Set<String> = []
    @Published var cacheFileCount: UInt32 = 0
    @Published var cacheTotalBytes: UInt64 = 0
    @Published var prefetchPaused: Bool = false

    // Cài đặt giao diện & WebSocket
    @Published var themeOption: AppThemeOption = .dark
    @Published var wsEndpoint: String = ""
    @Published var wsAuthToken: String = ""

    private var didBootstrap = false
    private var callTimer: Timer?
    private var ringWaitTask: Task<Void, Never>?
    private var audioSyncTask: Task<Void, Never>?
    private var videoSyncTask: Task<Void, Never>?
    private var incomingWatchTask: Task<Void, Never>?
    private var bannerClearTask: Task<Void, Never>?
    private var lastRemoteAudioSeq: Int = 0
    private var lastRemoteFrameSeq: Int = 0
    private var isLocalSimulationCall: Bool = false

    var preferredScheme: ColorScheme? {
        switch themeOption {
        case .dark: return .dark
        case .light: return .light
        case .system: return nil
        }
    }

    var formattedCallDuration: String {
        let m = callElapsedSeconds / 60
        let s = callElapsedSeconds % 60
        return String(format: "%02d:%02d", m, s)
    }

    var formattedCacheMB: String {
        let mb = Double(cacheTotalBytes) / (1024.0 * 1024.0)
        return String(format: "%.2f MB", mb)
    }

    private init() {}

    func bootstrap() {
        guard !didBootstrap else { return }
        didBootstrap = true

        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dbPath = docs.appendingPathComponent("superapp_wal.sqlite").path
        let cacheDir = docs.appendingPathComponent("video_cache").path

        initCore(dbPath: dbPath, cacheDir: cacheDir, handler: self)
        reloadRoomsAndCache()
    }

    func reloadRoomsAndCache() {
        let stats = getVideoCacheStats()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let loadedRooms = getChatRooms()
            var preloaded: [String: [ChatMessage]] = [:]
            for room in loadedRooms {
                preloaded[room.id] = getLocalMessages(chatId: room.id, limit: 150)
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.rooms = loadedRooms
                for (rid, msgs) in preloaded where self.messagesByChat[rid] == nil {
                    self.messagesByChat[rid] = msgs
                }
                self.cacheFileCount = stats.fileCount
                self.cacheTotalBytes = stats.totalBytes
                self.prefetchPaused = stats.prefetchPaused
            }
        }
    }

    func loadMessages(for chatId: String) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let loaded = getLocalMessages(chatId: chatId, limit: 200)
            DispatchQueue.main.async {
                self?.messagesByChat[chatId] = loaded
            }
        }
    }

    func sendMessage(chatId: String, content: String) {
        sendTextMessage(chatId: chatId, content: content)
        SoundEffectEngine.shared.playMessageSent()
    }

    func clearChat(chatId: String) {
        clearChatMessages(chatId: chatId)
        DispatchQueue.main.async {
            self.messagesByChat[chatId] = []
            self.rooms = getChatRooms()
        }
    }

    func connectWebSocket() {
        connectChatServer(wsUrl: wsEndpoint, authToken: wsAuthToken)
    }

    func showCallNotice(_ message: String) {
        DispatchQueue.main.async {
            self.callStatusBanner = message
            self.bannerClearTask?.cancel()
            self.bannerClearTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 3_600_000_000)
                guard !Task.isCancelled, let self else { return }
                if self.callStatusBanner == message {
                    self.callStatusBanner = ""
                }
            }
        }
    }

    private func cancelAllSyncTasks() {
        ringWaitTask?.cancel()
        ringWaitTask = nil
        audioSyncTask?.cancel()
        audioSyncTask = nil
        videoSyncTask?.cancel()
        videoSyncTask = nil
        incomingWatchTask?.cancel()
        incomingWatchTask = nil
    }

    // MARK: - Real-Time Outgoing Call (100% Thật — Chờ Người Nhận Bắt Máy Mới Kết Nối)

    func beginCall(
        targetId: String,
        targetName: String,
        video: Bool,
        gamingVoice: Bool = false,
        remoteCalleeId: String = ""
    ) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let token = AppSessionStore.shared.authToken
            guard !token.isEmpty else {
                self.showCallNotice("Đăng nhập tài khoản để gọi thật với bạn bè trên iPhone & Android!")
                return
            }
            guard !remoteCalleeId.isEmpty || !targetId.isEmpty else {
                self.showCallNotice("Không xác định được người nhận cuộc gọi.")
                return
            }
            guard !self.isInCall else {
                self.showCallDashboard = true
                return
            }

            self.cancelAllSyncTasks()
            RealTimeCallMediaEngine.shared.stopAll()
            BackgroundCallKeepAliveEngine.shared.pauseForActiveCall()

            let actualVideo = video && !gamingVoice
            let cid = "call_\(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12))"

            self.isLocalSimulationCall = false
            self.isMicMuted = false
            self.isSpeakerOn = true
            self.isFrontCamera = true
            self.activeCallID = cid
            self.activeCallTarget = targetName
            self.activeCallAvatar = ""
            self.isVideoCall = actualVideo
            self.isGamingMode = gamingVoice
            self.isInCall = true
            self.isCallConnected = false
            self.callState = "Đang đổ chuông..."
            self.callElapsedSeconds = 0
            self.peerVideoActive = false
            self.peerScreenSharing = false
            self.lastRemoteAudioSeq = 0
            self.lastRemoteFrameSeq = 0
            self.showCallDashboard = true

            startCall(targetUserId: targetId, targetName: targetName, videoEnabled: actualVideo)
            setGamingMode(enabled: gamingVoice)
            if gamingVoice {
                self.audioProfileNote = AudioSessionManager.shared.configureForGamingVoice(speaker: true)
                SoundEffectEngine.shared.playGamingModeActivated()
            } else {
                self.audioProfileNote = AudioSessionManager.shared.configureForHDCall(speaker: true)
            }
            SoundEffectEngine.shared.startRingback()
            self.refreshCacheStats()

            let sent = await AppSessionStore.shared.sendCallSignal(
                action: "ring",
                callId: cid,
                calleeId: remoteCalleeId,
                chatId: targetId,
                isVideo: actualVideo,
                isGaming: gamingVoice
            )
            guard sent else {
                self.showCallNotice("Không thể kết nối máy chủ cuộc gọi. Kiểm tra mạng!")
                self.finishLocalCallCleanup(sendEndedSignal: false)
                return
            }

            self.startRingingWaitLoop(callId: cid)
        }
    }

    // MARK: - Real-Time Incoming Call (Màn Hình Cuộc Gọi Đến + Thông Báo Banner/Khoá Máy + Chuông Rung)

    func receiveIncomingCall(_ signal: IncomingCallSignal) {
        DispatchQueue.main.async {
            guard !self.isInCall, self.pendingIncomingCall == nil else { return }

            BackgroundCallKeepAliveEngine.shared.pauseForActiveCall()

            self.pendingIncomingCall = signal
            self.activeCallID = signal.callId
            self.activeCallTarget = signal.chatName.isEmpty
                ? signal.callerName
                : "\(signal.callerName) · \(signal.chatName)"
            self.activeCallAvatar = signal.callerAvatar
            self.isVideoCall = signal.isVideo && !signal.isGamingMode
            self.isGamingMode = signal.isGamingMode
            self.callState = "Cuộc gọi đến..."

            // Phát chuông lớn + rung kể cả khi iPhone đang khoá màn hình hoặc đang mở ứng dụng khác
            AudioSessionManager.shared.configureForIncomingRingtone()
            SoundEffectEngine.shared.startIncomingRingtone()

            // Đẩy Thông Báo Banner / Khoá Màn Hình iOS (timeSensitive + nút Chấp nhận / Từ chối)
            self.postIncomingCallNotification(signal)

            if !signal.callId.hasPrefix("sim_") {
                self.incomingWatchTask?.cancel()
                self.incomingWatchTask = Task { @MainActor [weak self] in
                    while !Task.isCancelled {
                        try? await Task.sleep(nanoseconds: 1_200_000_000)
                        guard !Task.isCancelled, let self else { break }
                        guard self.pendingIncomingCall?.callId == signal.callId else { break }
                        if let resp = await AppSessionStore.shared.syncCall(
                            callId: signal.callId,
                            lastAudioSeq: 0,
                            lastFrameSeq: 0,
                            audioB64: nil,
                            frameB64: nil,
                            frameKind: "none",
                            isVideo: signal.isVideo,
                            isScreenSharing: false,
                            isGaming: signal.isGamingMode,
                            syncMode: "audio"
                        ), resp.status != "ringing" {
                            SoundEffectEngine.shared.stopLoopingTones()
                            self.clearIncomingCallNotification(callId: signal.callId)
                            self.pendingIncomingCall = nil
                            self.callState = "IDLE"
                            self.showCallNotice("Cuộc gọi nhỡ từ \(signal.callerName)")
                            BackgroundCallKeepAliveEngine.shared.resumeAfterCall()
                            break
                        }
                    }
                }
            }
        }
    }

    func acceptPendingIncomingCall() {
        Task { @MainActor [weak self] in
            guard let self, let sig = self.pendingIncomingCall else { return }
            self.incomingWatchTask?.cancel()
            self.incomingWatchTask = nil
            self.pendingIncomingCall = nil
            SoundEffectEngine.shared.stopLoopingTones()
            self.clearIncomingCallNotification(callId: sig.callId)
            BackgroundCallKeepAliveEngine.shared.pauseForActiveCall()

            let actualVideo = sig.isVideo && !sig.isGamingMode
            self.activeCallID = sig.callId
            self.activeCallTarget = sig.chatName.isEmpty
                ? sig.callerName
                : "\(sig.callerName) · \(sig.chatName)"
            self.activeCallAvatar = sig.callerAvatar
            self.isVideoCall = actualVideo
            self.isGamingMode = sig.isGamingMode
            self.isMicMuted = false
            self.isSpeakerOn = true
            self.isFrontCamera = true
            self.isInCall = true
            self.isCallConnected = false
            self.callElapsedSeconds = 0
            self.peerVideoActive = false
            self.peerScreenSharing = false
            self.lastRemoteAudioSeq = 0
            self.lastRemoteFrameSeq = 0
            self.showCallDashboard = true

            if sig.callId.hasPrefix("sim_") {
                self.isLocalSimulationCall = true
                self.enterRealConnectedState(answeredAt: Int(Date().timeIntervalSince1970))
                self.callState = "Kiểm thử cục bộ"
                return
            }

            self.isLocalSimulationCall = false
            let accepted = await AppSessionStore.shared.sendCallSignal(
                action: "accepted",
                callId: sig.callId,
                isVideo: actualVideo,
                isGaming: sig.isGamingMode
            )
            guard accepted else {
                self.showCallNotice("Người gọi đã huỷ cuộc gọi trước đó.")
                self.finishLocalCallCleanup(sendEndedSignal: false)
                return
            }

            self.enterRealConnectedState(answeredAt: Int(Date().timeIntervalSince1970))
            self.startConnectedMediaPipelines(callId: sig.callId)
        }
    }

    func declinePendingIncomingCall() {
        Task { @MainActor [weak self] in
            guard let self, let sig = self.pendingIncomingCall else { return }
            self.incomingWatchTask?.cancel()
            self.incomingWatchTask = nil
            self.pendingIncomingCall = nil
            self.callState = "IDLE"
            SoundEffectEngine.shared.playCallEnded()
            self.clearIncomingCallNotification(callId: sig.callId)
            BackgroundCallKeepAliveEngine.shared.resumeAfterCall()

            if !sig.callId.hasPrefix("sim_") {
                _ = await AppSessionStore.shared.sendCallSignal(action: "declined", callId: sig.callId)
            }
        }
    }

    func simulateIncomingSystemCall(callerName: String = "Minh Carry", video: Bool = true) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            let demo = IncomingCallSignal(
                callId: "sim_\(UUID().uuidString.prefix(6))",
                callerId: "demo_caller",
                callerName: callerName,
                callerUsername: "minh_carry",
                callerAvatar: "",
                chatName: "",
                isVideo: video,
                isGamingMode: false
            )
            self.receiveIncomingCall(demo)
        }
    }

    private func postIncomingCallNotification(_ signal: IncomingCallSignal) {
        let content = UNMutableNotificationContent()
        content.title = "📞 Cuộc gọi đến: \(signal.callerName)"
        if signal.isGamingMode {
            content.body = "Gaming Voice Squad · Chạm để Chấp nhận hoặc Từ chối"
        } else if signal.isVideo {
            content.body = "Cuộc gọi Video HD · Chạm để Chấp nhận hoặc Từ chối"
        } else {
            content.body = "Cuộc gọi Thoại · Chạm để Chấp nhận hoặc Từ chối"
        }
        content.sound = .default
        content.categoryIdentifier = AppNotificationDelegate.callCategoryId
        if #available(iOS 15.0, *) {
            content.interruptionLevel = .timeSensitive
        }

        let req = UNNotificationRequest(
            identifier: "incoming_\(signal.callId)",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(req, withCompletionHandler: nil)
    }

    private func clearIncomingCallNotification(callId: String) {
        let id = "incoming_\(callId)"
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [id])
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [id])
    }

    // MARK: - Real-Time Sync Pipelines (Ringing Wait -> Split 135ms Audio Pipe + 320ms Video/Screen Pipe)

    @MainActor
    private func enterRealConnectedState(answeredAt: Int) {
        guard !isCallConnected else { return }
        isCallConnected = true
        callState = "Đã kết nối"
        let nowSec = Int(Date().timeIntervalSince1970)
        callElapsedSeconds = answeredAt > 0 ? max(0, nowSec - answeredAt) : 0

        // Dừng ngay chuông chờ trước khi bật AVAudioEngine để không xung đột phần cứng âm thanh!
        SoundEffectEngine.shared.stopLoopingTones()
        acceptCall(callId: activeCallID, sdpOffer: "realtime-v28-wb16k", videoEnabled: isVideoCall)
        RealTimeCallMediaEngine.shared.startAudio(gamingMode: isGamingMode, speaker: isSpeakerOn)
        RealTimeCallMediaEngine.shared.setMicMuted(isMicMuted)
        audioProfileNote = isGamingMode
            ? "Gaming Voice 16kHz + AGC"
            : "Wideband Voice 16kHz · To rõ 2 chiều"
        startCallTimer()
        refreshCacheStats()
    }

    @MainActor
    private func startRingingWaitLoop(callId: String) {
        ringWaitTask?.cancel()
        ringWaitTask = Task { @MainActor [weak self] in
            let ringStart = Date()
            while !Task.isCancelled {
                guard let self, self.isInCall, !self.isCallConnected, self.activeCallID == callId else { break }

                if Date().timeIntervalSince(ringStart) >= 45 {
                    _ = await AppSessionStore.shared.sendCallSignal(action: "missed", callId: callId)
                    self.showCallNotice("Không có phản hồi sau 45 giây.")
                    self.finishLocalCallCleanup(sendEndedSignal: false)
                    return
                }

                if let resp = await AppSessionStore.shared.syncCall(
                    callId: callId,
                    lastAudioSeq: 0,
                    lastFrameSeq: 0,
                    audioB64: nil,
                    frameB64: nil,
                    frameKind: "none",
                    isVideo: self.isVideoCall,
                    isScreenSharing: false,
                    isGaming: self.isGamingMode,
                    syncMode: "audio"
                ) {
                    switch resp.status {
                    case "accepted":
                        self.enterRealConnectedState(answeredAt: resp.answeredAt)
                        self.startConnectedMediaPipelines(callId: callId)
                        return
                    case "declined":
                        self.showCallNotice("Người nhận đã từ chối cuộc gọi.")
                        self.finishLocalCallCleanup(sendEndedSignal: false)
                        return
                    case "missed":
                        self.showCallNotice("Người nhận không bắt máy.")
                        self.finishLocalCallCleanup(sendEndedSignal: false)
                        return
                    case "ended":
                        self.showCallNotice("Cuộc gọi đã kết thúc.")
                        self.finishLocalCallCleanup(sendEndedSignal: false)
                        return
                    default:
                        break
                    }
                }

                try? await Task.sleep(nanoseconds: 750_000_000)
            }
        }
    }

    @MainActor
    private func startConnectedMediaPipelines(callId: String) {
        audioSyncTask?.cancel()
        videoSyncTask?.cancel()

        // 1. LUỒNG THOẠI ƯU TIÊN CAO (Chu kỳ deadline 115ms qua HTTP/2 nóng + Jitter Ring-Buffer -> liền mạch 0% đứt chữ!)
        audioSyncTask = Task(priority: .userInitiated) { @MainActor [weak self] in
            var consecutiveErrors = 0
            while !Task.isCancelled {
                guard let self, self.isInCall, self.isCallConnected, self.activeCallID == callId else { break }
                let cycleStart = CFAbsoluteTimeGetCurrent()

                let outAudio = RealTimeCallMediaEngine.shared.drainOutboundAudio()
                let sharingNow = RealTimeCallMediaEngine.shared.isScreenSharing
                let videoNow = self.isVideoCall && !self.isGamingMode

                if let resp = await AppSessionStore.shared.syncCall(
                    callId: callId,
                    lastAudioSeq: self.lastRemoteAudioSeq,
                    lastFrameSeq: self.lastRemoteFrameSeq,
                    audioB64: outAudio?.base64EncodedString(),
                    frameB64: nil,
                    frameKind: sharingNow ? "screen" : (videoNow ? "camera" : "none"),
                    isVideo: videoNow,
                    isScreenSharing: sharingNow,
                    isGaming: self.isGamingMode,
                    syncMode: "audio"
                ) {
                    consecutiveErrors = 0
                    if resp.status == "ended" || resp.status == "declined" || resp.status == "missed" {
                        self.showCallNotice("Đầu dây bên kia đã kết thúc cuộc gọi.")
                        self.finishLocalCallCleanup(sendEndedSignal: false)
                        return
                    }

                    if resp.answeredAt > 0 && resp.serverTime >= resp.answeredAt {
                        self.callElapsedSeconds = max(self.callElapsedSeconds, resp.serverTime - resp.answeredAt)
                    }
                    self.peerVideoActive = resp.peerVideo
                    self.peerScreenSharing = resp.peerScreenSharing

                    for chunk in resp.audioChunks {
                        if chunk.seq > self.lastRemoteAudioSeq {
                            self.lastRemoteAudioSeq = chunk.seq
                            if let raw = Data(base64Encoded: chunk.dataB64), !raw.isEmpty {
                                RealTimeCallMediaEngine.shared.enqueueRemoteAudio(raw)
                            }
                        }
                    }
                } else {
                    consecutiveErrors += 1
                    if consecutiveErrors >= 45 {
                        self.showCallNotice("Mất kết nối mạng với cuộc gọi.")
                        self.finishLocalCallCleanup(sendEndedSignal: false)
                        return
                    }
                }

                let elapsedMs = (CFAbsoluteTimeGetCurrent() - cycleStart) * 1000.0
                let sleepMs = max(15.0, 115.0 - elapsedMs)
                try? await Task.sleep(nanoseconds: UInt64(sleepMs * 1_000_000.0))
            }
        }

        // 2. LUỒNG HÌNH ẢNH HD 720P / SHARE MÀN HÌNH (230ms khi bật hình; tự nghỉ 650ms khi gọi thoại thuần để nhường 100% băng thông!)
        videoSyncTask = Task(priority: .utility) { @MainActor [weak self] in
            var lastSentKind = "none"
            while !Task.isCancelled {
                guard let self, self.isInCall, self.isCallConnected, self.activeCallID == callId else { break }
                let cycleStart = CFAbsoluteTimeGetCurrent()

                let outFrame = RealTimeCallMediaEngine.shared.drainOutboundFrame()
                let sharingNow = RealTimeCallMediaEngine.shared.isScreenSharing
                let videoNow = self.isVideoCall && !self.isGamingMode
                let localVisual = sharingNow || videoNow || (outFrame != nil)
                let remoteVisual = self.peerVideoActive || self.peerScreenSharing || (RealTimeCallMediaEngine.shared.remoteFrameImage != nil)

                if !localVisual && !remoteVisual && lastSentKind == "none" {
                    try? await Task.sleep(nanoseconds: 650_000_000)
                    continue
                }

                let frameKind: String
                if let f = outFrame {
                    frameKind = f.kind
                } else if sharingNow {
                    frameKind = "screen"
                } else if videoNow {
                    frameKind = "camera"
                } else {
                    frameKind = "none"
                }
                lastSentKind = frameKind

                if let resp = await AppSessionStore.shared.syncCall(
                    callId: callId,
                    lastAudioSeq: self.lastRemoteAudioSeq,
                    lastFrameSeq: self.lastRemoteFrameSeq,
                    audioB64: nil,
                    frameB64: outFrame?.data.base64EncodedString(),
                    frameKind: frameKind,
                    isVideo: videoNow,
                    isScreenSharing: sharingNow,
                    isGaming: self.isGamingMode,
                    syncMode: "video"
                ) {
                    if resp.status == "ended" || resp.status == "declined" || resp.status == "missed" {
                        return
                    }
                    self.peerVideoActive = resp.peerVideo
                    self.peerScreenSharing = resp.peerScreenSharing

                    if let frame = resp.frame, frame.seq > self.lastRemoteFrameSeq {
                        self.lastRemoteFrameSeq = frame.seq
                        if frame.kind == "none" || frame.dataB64.isEmpty {
                            RealTimeCallMediaEngine.shared.updateRemoteFrame(jpegData: nil, kind: "none")
                        } else if let jpeg = Data(base64Encoded: frame.dataB64) {
                            RealTimeCallMediaEngine.shared.updateRemoteFrame(jpegData: jpeg, kind: frame.kind)
                        }
                    } else if !resp.peerVideo && !resp.peerScreenSharing && RealTimeCallMediaEngine.shared.remoteFrameImage != nil {
                        RealTimeCallMediaEngine.shared.updateRemoteFrame(jpegData: nil, kind: "none")
                    }
                }

                let elapsedMs = (CFAbsoluteTimeGetCurrent() - cycleStart) * 1000.0
                let sleepMs = max(35.0, 230.0 - elapsedMs)
                try? await Task.sleep(nanoseconds: UInt64(sleepMs * 1_000_000.0))
            }
        }
    }

    // MARK: - In-Call Controls (Mic, Camera, Speaker, Gaming Mode, Screen Share)

    func toggleGamingModeAction() {
        let next = !isGamingMode
        isGamingMode = next
        setGamingMode(enabled: next)
        if next {
            isVideoCall = false
            if isCallConnected {
                RealTimeCallMediaEngine.shared.startAudio(gamingMode: true, speaker: isSpeakerOn)
                RealTimeCallMediaEngine.shared.setMicMuted(isMicMuted)
            } else {
                audioProfileNote = AudioSessionManager.shared.configureForGamingVoice(speaker: isSpeakerOn)
            }
            SoundEffectEngine.shared.playGamingModeActivated()
        } else {
            if isCallConnected {
                RealTimeCallMediaEngine.shared.startAudio(gamingMode: false, speaker: isSpeakerOn)
                RealTimeCallMediaEngine.shared.setMicMuted(isMicMuted)
            } else {
                audioProfileNote = AudioSessionManager.shared.configureForHDCall(speaker: isSpeakerOn)
            }
            SoundEffectEngine.shared.playCallConnected()
        }
        refreshCacheStats()
    }

    func toggleMicAction() {
        isMicMuted.toggle()
        toggleMic(muted: isMicMuted)
        RealTimeCallMediaEngine.shared.setMicMuted(isMicMuted)
    }

    func toggleCameraAction() {
        guard !isGamingMode else { return }
        isVideoCall.toggle()
        toggleCamera(enabled: isVideoCall)
    }

    func flipCameraAction() {
        isFrontCamera.toggle()
    }

    func toggleSpeakerAction() {
        isSpeakerOn.toggle()
        RealTimeCallMediaEngine.shared.setSpeakerOn(isSpeakerOn)
    }

    func toggleScreenShareAction() {
        guard isCallConnected else {
            showCallNotice("Chờ người nhận bắt máy để bắt đầu chia sẻ màn hình.")
            return
        }
        if RealTimeCallMediaEngine.shared.isScreenSharing {
            RealTimeCallMediaEngine.shared.stopScreenShare()
        } else {
            RealTimeCallMediaEngine.shared.startScreenShare()
        }
    }

    func hangUpCall() {
        finishLocalCallCleanup(sendEndedSignal: !isLocalSimulationCall)
    }

    private func finishLocalCallCleanup(sendEndedSignal: Bool) {
        let cid = activeCallID
        cancelAllSyncTasks()

        RealTimeCallMediaEngine.shared.stopAll()
        micMonitor.stop()
        SoundEffectEngine.shared.playCallEnded()
        endCall()

        DispatchQueue.main.async {
            self.isInCall = false
            self.isCallConnected = false
            self.isLocalSimulationCall = false
            self.callState = "IDLE"
            self.activeCallID = ""
            self.peerVideoActive = false
            self.peerScreenSharing = false
            self.showCallDashboard = false
            self.stopCallTimer()
            self.refreshCacheStats()
            // Khôi phục lại chế độ chạy nền nhận cuộc gọi ngay khi kết thúc cuộc gọi!
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                BackgroundCallKeepAliveEngine.shared.resumeAfterCall()
            }
        }

        if sendEndedSignal && !cid.isEmpty && !cid.hasPrefix("sim_") {
            Task { @MainActor in
                _ = await AppSessionStore.shared.sendCallSignal(action: "ended", callId: cid)
            }
        }
    }

    func refreshCacheStats() {
        let stats = getVideoCacheStats()
        DispatchQueue.main.async {
            self.cacheFileCount = stats.fileCount
            self.cacheTotalBytes = stats.totalBytes
            self.prefetchPaused = stats.prefetchPaused
        }
    }

    func markVideosEvicted(_ ids: Set<String>) {
        guard !ids.isEmpty else { return }
        DispatchQueue.main.async {
            self.prefetchedVideoIDs.subtract(ids)
        }
    }

    func purgeVideoCache() -> UInt64 {
        let freed = clearOldVideoCache(maxSizeMb: 0)
        DispatchQueue.main.async {
            self.prefetchedVideoIDs.removeAll()
        }
        refreshCacheStats()
        return freed
    }

    private func startCallTimer() {
        stopCallTimer()
        callTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, self.isCallConnected else { return }
                self.callElapsedSeconds += 1
            }
        }
    }

    private func stopCallTimer() {
        callTimer?.invalidate()
        callTimer = nil
        callElapsedSeconds = 0
    }

    // MARK: - UniFFI AppEventHandler Callbacks

    func onConnectionStatusChanged(isConnected: Bool, statusLabel: String) {
        DispatchQueue.main.async {
            self.isConnected = isConnected
            self.connectionStatus = statusLabel
        }
    }

    func onNewMessage(message: ChatMessage) {
        DispatchQueue.main.async {
            var list = self.messagesByChat[message.chatId] ?? []
            if !list.contains(where: { $0.id == message.id }) {
                list.append(message)
                self.messagesByChat[message.chatId] = list
                if message.senderId != "me" {
                    SoundEffectEngine.shared.playMessageReceived()
                }
            }
            self.rooms = getChatRooms()
        }
    }

    func onIncomingCall(callId: String, callerName: String, sdpOffer: String, isVideo: Bool) {
        let sig = IncomingCallSignal(
            callId: callId,
            callerId: "",
            callerName: callerName,
            callerUsername: "peer",
            callerAvatar: "",
            chatName: "",
            isVideo: isVideo,
            isGamingMode: false
        )
        receiveIncomingCall(sig)
    }

    func onCallStateChanged(state: String, targetName: String, isVideo: Bool, isGamingMode: Bool) {
        refreshCacheStats()
    }

    func onVideoPrefetched(videoId: String, localPath: String) {
        DispatchQueue.main.async {
            self.prefetchedVideoIDs.insert(videoId)
            self.refreshCacheStats()
        }
    }
}
