import Foundation
import SwiftUI

enum AppThemeOption: String, CaseIterable {
    case dark = "Tối"
    case light = "Sáng"
    case system = "Hệ thống"
}

/// Cầu nối thread-safe giữa Rust Core (UniFFI) và giao diện SwiftUI.
final class CoreBridge: ObservableObject, AppEventHandler, @unchecked Sendable {
    static let shared = CoreBridge()

    @Published var isConnected: Bool = true
    @Published var connectionStatus: String = "Đang khởi tạo Rust Core..."
    @Published var rooms: [ChatRoom] = []
    @Published var messagesByChat: [String: [ChatMessage]] = [:]

    // Trạng thái cuộc gọi & Gaming Voice Mode
    @Published var callState: String = "IDLE"
    @Published var activeCallTarget: String = ""
    @Published var isInCall: Bool = false
    @Published var isVideoCall: Bool = false
    @Published var isGamingMode: Bool = false
    @Published var isMicMuted: Bool = false
    @Published var isSpeakerOn: Bool = true
    @Published var callElapsedSeconds: Int = 0
    @Published var showCallDashboard: Bool = false
    @Published var audioProfileNote: String = "Chưa kích hoạt"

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
        let loadedRooms = getChatRooms()
        let stats = getVideoCacheStats()
        DispatchQueue.main.async {
            self.rooms = loadedRooms
            for room in loadedRooms where self.messagesByChat[room.id] == nil {
                self.messagesByChat[room.id] = getLocalMessages(chatId: room.id, limit: 150)
            }
            self.cacheFileCount = stats.fileCount
            self.cacheTotalBytes = stats.totalBytes
            self.prefetchPaused = stats.prefetchPaused
        }
    }

    func loadMessages(for chatId: String) {
        let loaded = getLocalMessages(chatId: chatId, limit: 200)
        DispatchQueue.main.async {
            self.messagesByChat[chatId] = loaded
        }
    }

    func sendMessage(chatId: String, content: String) {
        sendTextMessage(chatId: chatId, content: content)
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

    func beginCall(targetId: String, targetName: String, video: Bool, gamingVoice: Bool = false) {
        isMicMuted = false
        isSpeakerOn = true
        if gamingVoice {
            isGamingMode = true
            setGamingMode(enabled: true)
            audioProfileNote = AudioSessionManager.shared.configureForGamingVoice(speaker: true)
        } else {
            isGamingMode = false
            setGamingMode(enabled: false)
            audioProfileNote = AudioSessionManager.shared.configureForHDCall(speaker: true)
        }
        startCall(targetUserId: targetId, targetName: targetName, videoEnabled: video && !gamingVoice)
        showCallDashboard = true
        refreshCacheStats()
    }

    func toggleGamingModeAction() {
        let next = !isGamingMode
        isGamingMode = next
        setGamingMode(enabled: next)
        if next {
            isVideoCall = false
            audioProfileNote = AudioSessionManager.shared.configureForGamingVoice(speaker: isSpeakerOn)
        } else {
            audioProfileNote = AudioSessionManager.shared.configureForHDCall(speaker: isSpeakerOn)
        }
        refreshCacheStats()
    }

    func toggleMicAction() {
        isMicMuted.toggle()
        toggleMic(muted: isMicMuted)
    }

    func toggleCameraAction() {
        guard !isGamingMode else { return }
        isVideoCall.toggle()
        toggleCamera(enabled: isVideoCall)
    }

    func toggleSpeakerAction() {
        isSpeakerOn.toggle()
        AudioSessionManager.shared.setSpeaker(enabled: isSpeakerOn)
    }

    func hangUpCall() {
        endCall()
        AudioSessionManager.shared.deactivate()
        showCallDashboard = false
        stopCallTimer()
        refreshCacheStats()
    }

    func refreshCacheStats() {
        let stats = getVideoCacheStats()
        DispatchQueue.main.async {
            self.cacheFileCount = stats.fileCount
            self.cacheTotalBytes = stats.totalBytes
            self.prefetchPaused = stats.prefetchPaused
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
            }
            self.rooms = getChatRooms()
        }
    }

    func onIncomingCall(callId: String, callerName: String, sdpOffer: String, isVideo: Bool) {
        DispatchQueue.main.async {
            self.activeCallTarget = callerName
            self.isVideoCall = isVideo
            self.isInCall = true
            self.callState = "INCOMING"
            self.showCallDashboard = true
        }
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
