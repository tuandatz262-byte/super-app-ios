import Foundation
import CallKit
import AVFoundation

/// Tích hợp Apple CallKit thật để cuộc gọi hiện trực tiếp trên hệ thống iPhone
/// (Màn hình khoá, Dynamic Island, thanh xanh cuộc gọi, nút nhận/từ chối chuẩn iOS).
final class CallKitManager: NSObject, CXProviderDelegate {
    static let shared = CallKitManager()

    private let provider: CXProvider
    private let callController = CXCallController()
    private(set) var activeUUID: UUID?

    var onAnswerFromSystem: ((UUID) -> Void)?
    var onEndFromSystem: ((UUID) -> Void)?
    var onMuteChangedFromSystem: ((Bool) -> Void)?
    var onAudioSessionActivated: (() -> Void)?

    private override init() {
        let config = CXProviderConfiguration()
        config.supportsVideo = true
        config.maximumCallsPerCallGroup = 1
        config.maximumCallGroups = 1
        config.supportedHandleTypes = [.generic]
        config.includesCallsInRecents = true

        self.provider = CXProvider(configuration: config)
        super.init()
        self.provider.setDelegate(self, queue: nil)
    }

    /// Khởi tạo cuộc gọi đi trực tiếp trên hệ thống iOS CallKit.
    func startOutgoingCall(targetName: String, hasVideo: Bool) -> UUID {
        let uuid = UUID()
        activeUUID = uuid

        let handle = CXHandle(type: .generic, value: targetName)
        let startAction = CXStartCallAction(call: uuid, handle: handle)
        startAction.isVideo = hasVideo
        startAction.contactIdentifier = targetName

        let transaction = CXTransaction(action: startAction)
        callController.request(transaction) { [weak self] error in
            if let error = error {
                print("CallKit startOutgoingCall error: \(error.localizedDescription)")
            } else {
                self?.provider.reportOutgoingCall(with: uuid, startedConnectingAt: Date())
            }
        }
        return uuid
    }

    func markOutgoingConnected(uuid: UUID) {
        provider.reportOutgoingCall(with: uuid, connectedAt: Date())
    }

    /// Hiện màn hình cuộc gọi đến THẬT của iPhone (chuông + rung + trượt nghe).
    func reportIncomingCall(callerName: String, hasVideo: Bool, completion: ((UUID?) -> Void)? = nil) {
        let uuid = UUID()
        activeUUID = uuid

        let update = CXCallUpdate()
        update.remoteHandle = CXHandle(type: .generic, value: callerName)
        update.localizedCallerName = callerName
        update.hasVideo = hasVideo
        update.supportsHolding = false
        update.supportsGrouping = false
        update.supportsUngrouping = false
        update.supportsDTMF = false

        provider.reportNewIncomingCall(with: uuid, update: update) { error in
            if let error = error {
                print("CallKit reportIncomingCall error: \(error.localizedDescription)")
                completion?(nil)
            } else {
                completion?(uuid)
            }
        }
    }

    func setMuted(_ muted: Bool) {
        guard let uuid = activeUUID else { return }
        let action = CXSetMutedCallAction(call: uuid, muted: muted)
        callController.request(CXTransaction(action: action)) { error in
            if let error = error {
                print("CallKit mute sync error: \(error.localizedDescription)")
            }
        }
    }

    func endActiveCall() {
        guard let uuid = activeUUID else { return }
        activeUUID = nil
        let endAction = CXEndCallAction(call: uuid)
        callController.request(CXTransaction(action: endAction)) { error in
            if let error = error {
                print("CallKit endActiveCall error: \(error.localizedDescription)")
            }
        }
    }

    // MARK: - CXProviderDelegate

    func providerDidReset(_ provider: CXProvider) {
        activeUUID = nil
        SoundEffectEngine.shared.stopLoopingTones()
        AudioSessionManager.shared.deactivate()
    }

    func provider(_ provider: CXProvider, perform action: CXStartCallAction) {
        let update = CXCallUpdate()
        update.remoteHandle = action.handle
        update.localizedCallerName = action.contactIdentifier ?? action.handle.value
        update.hasVideo = action.isVideo
        provider.reportCall(with: action.callUUID, updated: update)
        action.fulfill()
    }

    func provider(_ provider: CXProvider, perform action: CXAnswerCallAction) {
        activeUUID = action.callUUID
        DispatchQueue.main.async {
            self.onAnswerFromSystem?(action.callUUID)
        }
        action.fulfill()
    }

    func provider(_ provider: CXProvider, perform action: CXEndCallAction) {
        if activeUUID == action.callUUID {
            activeUUID = nil
        }
        DispatchQueue.main.async {
            self.onEndFromSystem?(action.callUUID)
        }
        action.fulfill()
    }

    func provider(_ provider: CXProvider, perform action: CXSetMutedCallAction) {
        DispatchQueue.main.async {
            self.onMuteChangedFromSystem?(action.isMuted)
        }
        action.fulfill()
    }

    func provider(_ provider: CXProvider, didActivate audioSession: AVAudioSession) {
        DispatchQueue.main.async {
            self.onAudioSessionActivated?()
        }
    }

    func provider(_ provider: CXProvider, didDeactivate audioSession: AVAudioSession) {
        SoundEffectEngine.shared.stopLoopingTones()
    }
}
