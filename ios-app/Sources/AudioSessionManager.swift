import AVFoundation

/// Quản lý phần cứng âm thanh iOS (AVAudioSession) tối ưu cho Thoại Wideband 16kHz rõ to,
/// Gaming Voice Mode 0 xung đột và Chế độ giữ kết nối chạy nền nhận cuộc gọi khi thoát app.
final class AudioSessionManager {
    static let shared = AudioSessionManager()
    private init() {}

    @discardableResult
    func configureForGamingVoice(speaker: Bool = true) -> String {
        let session = AVAudioSession.sharedInstance()
        do {
            var opts: AVAudioSession.CategoryOptions = [.mixWithOthers, .allowBluetooth]
            if speaker {
                opts.insert(.defaultToSpeaker)
            }
            try session.setCategory(.playAndRecord, mode: .voiceChat, options: opts)
            try? session.setPreferredSampleRate(48_000)
            try? session.setPreferredIOBufferDuration(0.015)
            try session.setActive(true)
            if session.isInputGainSettable {
                try? session.setInputGain(1.0)
            }
            if speaker {
                try? session.overrideOutputAudioPort(.speaker)
            }
            return "Gaming Voice 16kHz + AGC (mixWithOthers)"
        } catch {
            return "AudioSession cảnh báo: \(error.localizedDescription)"
        }
    }

    @discardableResult
    func configureForHDCall(speaker: Bool = true) -> String {
        let session = AVAudioSession.sharedInstance()
        do {
            var opts: AVAudioSession.CategoryOptions = [.allowBluetooth]
            if speaker {
                opts.insert(.defaultToSpeaker)
            }
            // Dùng .voiceChat thay vì .videoChat để kích hoạt Hardware Voice AGC + lọc vọng mạnh nhất của iOS!
            try session.setCategory(.playAndRecord, mode: .voiceChat, options: opts)
            try? session.setPreferredSampleRate(48_000)
            try? session.setPreferredIOBufferDuration(0.02)
            try session.setActive(true)
            if session.isInputGainSettable {
                try? session.setInputGain(1.0)
            }
            try? session.overrideOutputAudioPort(speaker ? .speaker : .none)
            return "Wideband Voice 16kHz + Hardware AEC/AGC"
        } catch {
            return "AudioSession cảnh báo: \(error.localizedDescription)"
        }
    }

    func configureForIncomingRingtone() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default, options: [])
            try session.setActive(true)
        } catch {
            print("Ringtone audio session error: \(error)")
        }
    }

    func configureForBackgroundKeepAlive() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
        } catch {
            print("Background keep-alive audio session error: \(error)")
        }
    }

    func setSpeaker(enabled: Bool) {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.overrideOutputAudioPort(enabled ? .speaker : .none)
        } catch {
            print("Speaker override error: \(error)")
        }
    }

    func deactivate() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setActive(false, options: .notifyOthersOnDeactivation)
        } catch {
            print("AudioSession deactivate error: \(error)")
        }
    }
}
