import Foundation
import AVFoundation
import UIKit

/// Giữ kết nối lắng nghe cuộc gọi đến ở chế độ chạy nền trên iPhone (ESign / KSign / Sideloadly)
/// bằng luồng âm thanh tĩnh tuyệt đối (.playback + .mixWithOthers — không làm dừng nhạc/YouTube/Game),
/// giúp iPhone đổ chuông và hiện thông báo ngay cả khi đã thoát ra màn hình chính hoặc khoá máy!
final class BackgroundCallKeepAliveEngine: ObservableObject {
    static let shared = BackgroundCallKeepAliveEngine()

    private static let prefKey = "superapp_bg_call_keepalive"

    @Published var isEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: Self.prefKey)
            if isEnabled {
                startIfAllowed()
            } else {
                stopSilentLoop()
            }
        }
    }

    @Published var isRunning: Bool = false

    private var silentPlayer: AVAudioPlayer?
    private var isPausedForCall: Bool = false
    private var isSignedIn: Bool = false
    private var bgTaskID: UIBackgroundTaskIdentifier = .invalid

    private lazy var silentWavData: Data = makeSilentWav(seconds: 2.0)

    private init() {
        if UserDefaults.standard.object(forKey: Self.prefKey) == nil {
            self.isEnabled = true
            UserDefaults.standard.set(true, forKey: Self.prefKey)
        } else {
            self.isEnabled = UserDefaults.standard.bool(forKey: Self.prefKey)
        }
        registerLifecycleObservers()
    }

    func syncWithAuthState(signedIn: Bool) {
        DispatchQueue.main.async {
            self.isSignedIn = signedIn
            if signedIn && self.isEnabled && !self.isPausedForCall {
                self.startIfAllowed()
            } else if !signedIn {
                self.stopSilentLoop()
            }
        }
    }

    func pauseForActiveCall() {
        DispatchQueue.main.async {
            self.isPausedForCall = true
            self.stopSilentLoop()
        }
    }

    func resumeAfterCall() {
        DispatchQueue.main.async {
            self.isPausedForCall = false
            self.startIfAllowed()
        }
    }

    func startIfAllowed() {
        DispatchQueue.main.async {
            guard self.isEnabled, self.isSignedIn, !self.isPausedForCall else { return }
            if let existing = self.silentPlayer, existing.isPlaying {
                self.isRunning = true
                return
            }
            AudioSessionManager.shared.configureForBackgroundKeepAlive()
            do {
                let player = try AVAudioPlayer(data: self.silentWavData, fileTypeHint: AVFileType.wav.rawValue)
                player.numberOfLoops = -1
                player.volume = 0.001
                player.prepareToPlay()
                if player.play() {
                    self.silentPlayer = player
                    self.isRunning = true
                }
            } catch {
                self.isRunning = false
            }
        }
    }

    private func stopSilentLoop() {
        silentPlayer?.stop()
        silentPlayer = nil
        isRunning = false
    }

    private func registerLifecycleObservers() {
        let nc = NotificationCenter.default
        nc.addObserver(
            forName: UIApplication.willResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self, self.isEnabled, self.isSignedIn, !self.isPausedForCall else { return }
            self.startIfAllowed()
        }

        nc.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self, self.isSignedIn else { return }
            if self.isEnabled && !self.isPausedForCall {
                self.startIfAllowed()
            }
            self.beginShortBackgroundTask()
        }

        nc.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.endShortBackgroundTask()
            if let self, self.isEnabled, self.isSignedIn, !self.isPausedForCall {
                self.startIfAllowed()
            }
        }

        nc.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let self,
                  let typeVal = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: typeVal) else { return }
            if type == .ended && self.isEnabled && self.isSignedIn && !self.isPausedForCall {
                self.startIfAllowed()
            }
        }
    }

    private func beginShortBackgroundTask() {
        endShortBackgroundTask()
        bgTaskID = UIApplication.shared.beginBackgroundTask(withName: "SuperAppCallListener") { [weak self] in
            self?.endShortBackgroundTask()
        }
    }

    private func endShortBackgroundTask() {
        if bgTaskID != .invalid {
            UIApplication.shared.endBackgroundTask(bgTaskID)
            bgTaskID = .invalid
        }
    }

    /// Tạo gói PCM WAV tĩnh 100% (toàn mẫu 0, dung lượng siêu nhẹ) trong RAM.
    private func makeSilentWav(seconds: Double) -> Data {
        let sr: UInt32 = 8000
        let sampleCount = Int(Double(sr) * seconds)
        let dataSize = UInt32(sampleCount * 2)
        let chunkSize = UInt32(36 + dataSize)
        var d = Data()
        d.append(contentsOf: "RIFF".utf8)
        appendU32(&d, chunkSize)
        d.append(contentsOf: "WAVE".utf8)
        d.append(contentsOf: "fmt ".utf8)
        appendU32(&d, 16)
        appendU16(&d, 1)
        appendU16(&d, 1)
        appendU32(&d, sr)
        appendU32(&d, sr * 2)
        appendU16(&d, 2)
        appendU16(&d, 16)
        d.append(contentsOf: "data".utf8)
        appendU32(&d, dataSize)
        d.append(Data(count: Int(dataSize)))
        return d
    }

    private func appendU32(_ data: inout Data, _ value: UInt32) {
        var v = value.littleEndian
        withUnsafeBytes(of: &v) { data.append(contentsOf: $0) }
    }

    private func appendU16(_ data: inout Data, _ value: UInt16) {
        var v = value.littleEndian
        withUnsafeBytes(of: &v) { data.append(contentsOf: $0) }
    }
}
