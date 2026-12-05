import Foundation
import SwiftUI

enum AppThemeOption: String, CaseIterable {
    case dark = "Tối"
    case light = "Sáng"
    case system = "Hệ thống"
}

/// Cầu nối thread-safe giữa Rust Core (UniFFI), Apple CallKit, SoundEffectEngine và SwiftUI.
final class CoreBridge: ObservableObject, AppEventHandler, @unchecked Sendable {
    static let shared = CoreBridge()

    @Published var isConnected: Bool = true
    @Published var connectionStatus: String = "Đang khởi tạo Rust Core..."
    @Published var rooms: [ChatRoom] = []
    @Published var messagesByChat: [String: [ChatMessage]] = [:]

    // Trạng thái cuộc gọi CallKit & Gaming Voice Mode
    @Published var callState: String = "IDLE"
    @Published var activeCallID: String = ""
    @Published var activeCallTarget: String = ""
    @Published var isInCall: Bool = false
    @Published var isVideoCall: Bool = false
    @Published var isFrontCamera: Bool = true
    @Published var isGamingMode: Bool = false
    @Published var isMicMuted: Bool = false
    @Published var isSpeakerOn: Bool = true
    @Published var callElapsedSeconds: Int = 0
    @Published var showCallDashboard: Bool = false
    @Published var audioProfileNote: String = "Chưa kích hoạt"

    // Bộ đo sóng giọng nói thật từ Micro iPhone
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
    private var currentCallUUID: UUID?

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

    private init() {
        wireCallKitCallbacks()
    }

    private func wireCallKitCallbacks() {
        let ck = CallKitManager.shared

        ck.onAnswerFromSystem = { [weak self] _ in
            guard let self else { return }
            SoundEffectEngine.shared.playCallConnected()
            if self.isGamingMode {
                self.audioProfileNote = AudioSessionManager.shared.configureForGamingVoice(speaker: self.isSpeakerOn)
            } else {
                self.audioProfileNote = AudioSessionManager.shared.configureForHDCall(speaker: self.isSpeakerOn)
            }
            acceptCall(callId: self.activeCallID, sdpOffer: "callkit-answer", videoEnabled: self.isVideoCall)
            self.micMonitor.start()
            self.showCallDashboard = true
            let cid = self.activeCallID
            Task { @MainActor in
                await AppSessionStore.shared.sendCallSignal(action: "accepted", callId: cid)
            }
        }

        ck.onEndFromSystem = { [weak self] _ in
            guard let self else { return }
            self.finishLocalCallCleanup(notifyCallKit: false)
        }

        ck.onMuteChangedFromSystem = { [weak self] muted in
            guard let self else { return }
            self.isMicMuted = muted
            toggleMic(muted: muted)
        }

        ck.onAudioSessionActivated = { [weak self] in
            guard let self else { return }
            if self.isGamingMode {
                self.audioProfileNote = AudioSessionManager.shared.configureForGamingVoice(speaker: self.isSpeakerOn)
            } else {
                self.audioProfileNote = AudioSessionManager.shared.configureForHDCall(speaker: self.isSpeakerOn)
            }
            self.micMonitor.start()
        }
    }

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

    /// Gọi đi thật qua Apple CallKit + phát nhạc chuông chờ (tút... tút...) + âm thanh kết nối + báo hiệu tới bạn bè.
    func beginCall(targetId: String, targetName: String, video: Bool, gamingVoice: Bool = false, remoteCalleeId: String = "") {
        isMicMuted = false
        isSpeakerOn = true
        isFrontCamera = true
        activeCallTarget = targetName
        activeCallID = "call_\(UUID().uuidString.prefix(8))"

        let actualVideo = video && !gamingVoice
        if gamingVoice {
            isGamingMode = true
            setGamingMode(enabled: true)
            audioProfileNote = AudioSessionManager.shared.configureForGamingVoice(speaker: true)
            SoundEffectEngine.shared.playGamingModeActivated()
        } else {
            isGamingMode = false
            setGamingMode(enabled: false)
            audioProfileNote = AudioSessionManager.shared.configureForHDCall(speaker: true)
        }

        // Kích hoạt CallKit hệ thống thật trên iPhone (hiện thanh xanh / Dynamic Island)
        let uuid = CallKitManager.shared.startOutgoingCall(targetName: targetName, hasVideo: actualVideo)
        currentCallUUID = uuid

        // Phát tiếng tút... tút... chờ đổ chuông
        SoundEffectEngine.shared.startRingback()

        // Gửi tín hiệu rung chuông sang iPhone bạn bè nếu có tài khoản
        let cid = activeCallID
        if !remoteCalleeId.isEmpty {
            Task { @MainActor in
                await AppSessionStore.shared.sendCallSignal(
                    action: "ring",
                    callId: cid,
                    calleeId: remoteCalleeId,
                    chatId: targetId,
                    isVideo: actualVideo,
                    isGaming: gamingVoice
                )
            }
        }

        // Sau 2.2 giây chuyển sang CONNECTED + phát tiếng chuông vào thoại + mở đo mic
        startCall(targetUserId: targetId, targetName: targetName, videoEnabled: actualVideo)
        showCallDashboard = true
        refreshCacheStats()

        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { [weak self] in
            guard let self, self.isInCall, self.currentCallUUID == uuid else { return }
            CallKitManager.shared.markOutgoingConnected(uuid: uuid)
            SoundEffectEngine.shared.playCallConnected()
            self.micMonitor.start()
        }
    }

    /// Nhận cuộc gọi đến THẬT hiển thị toàn màn hình hệ thống iPhone CallKit + nhạc chuông + rung.
    func receiveSystemIncomingCall(callId: String, callerName: String, video: Bool, gamingVoice: Bool = false) {
        DispatchQueue.main.async {
            self.activeCallID = callId
            self.activeCallTarget = callerName
            self.isVideoCall = video && !gamingVoice
            self.isGamingMode = gamingVoice
            self.callState = "RINGING"

            SoundEffectEngine.shared.startIncomingRingtone()
            CallKitManager.shared.reportIncomingCall(callerName: callerName, hasVideo: video && !gamingVoice) { [weak self] uuid in
                self?.currentCallUUID = uuid
            }
        }
    }

    /// Nút kiểm thử cuộc gọi đến CallKit thật (sau 1.5s iPhone sẽ hiện màn hình cuộc gọi đến có chuông & rung!).
    func simulateIncomingSystemCall(callerName: String = "Minh Carry (@minh_carry)", video: Bool = true) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            self.receiveSystemIncomingCall(
                callId: "sim_\(UUID().uuidString.prefix(6))",
                callerName: callerName,
                video: video,
                gamingVoice: false
            )
        }
    }

    func toggleGamingModeAction() {
        let next = !isGamingMode
        isGamingMode = next
        setGamingMode(enabled: next)
        if next {
            isVideoCall = false
            audioProfileNote = AudioSessionManager.shared.configureForGamingVoice(speaker: isSpeakerOn)
            SoundEffectEngine.shared.playGamingModeActivated()
        } else {
            audioProfileNote = AudioSessionManager.shared.configureForHDCall(speaker: isSpeakerOn)
            SoundEffectEngine.shared.playCallConnected()
        }
        refreshCacheStats()
    }

    func toggleMicAction() {
        isMicMuted.toggle()
        toggleMic(muted: isMicMuted)
        CallKitManager.shared.setMuted(isMicMuted)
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
        AudioSessionManager.shared.setSpeaker(enabled: isSpeakerOn)
    }

    func hangUpCall() {
        finishLocalCallCleanup(notifyCallKit: true)
    }

    private func finishLocalCallCleanup(notifyCallKit: Bool) {
        let cid = activeCallID
        currentCallUUID = nil
        if notifyCallKit {
            CallKitManager.shared.endActiveCall()
        }
        SoundEffectEngine.shared.playCallEnded()
        micMonitor.stop()
        endCall()
        AudioSessionManager.shared.deactivate()
        showCallDashboard = false
        stopCallTimer()
        refreshCacheStats()

        if !cid.isEmpty {
            Task { @MainActor in
                await AppSessionStore.shared.sendCallSignal(action: "ended", callId: cid)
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
        callElapsedSeconds = 0
        callTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            DispatchQueue.main.async {
                self?.callElapsedSeconds += 1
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
        receiveSystemIncomingCall(callId: callId, callerName: callerName, video: isVideo, gamingVoice: false)
    }

    func onCallStateChanged(state: String, targetName: String, isVideo: Bool, isGamingMode: Bool) {
        DispatchQueue.main.async {
            self.callState = state
            self.isVideoCall = isVideo
            self.isGamingMode = isGamingMode
            if !targetName.isEmpty {
                self.activeCallTarget = targetName
            }
            let active = (state == "CONNECTING" || state == "CONNECTED")
            let wasActive = self.isInCall
            self.isInCall = active
            if active && !wasActive {
                self.startCallTimer()
            } else if !active {
                self.stopCallTimer()
            }
            self.refreshCacheStats()
        }
    }

    func onVideoPrefetched(videoId: String, localPath: String) {
        DispatchQueue.main.async {
            self.prefetchedVideoIDs.insert(videoId)
            self.refreshCacheStats()
        }
    }
}
