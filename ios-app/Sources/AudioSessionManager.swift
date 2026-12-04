import AVFoundation

/// Quản lý phần cứng âm thanh iOS (AVAudioSession) tối ưu cho Gaming Voice Mode & HD Call.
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
            try session.setPreferredSampleRate(48_000)
            try session.setPreferredIOBufferDuration(0.01) // 10ms độ trễ thấp không xung đột game
            try session.setActive(true)
            return "Gaming Voice 10ms (mixWithOthers · 48kHz)"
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
            try session.setCategory(.playAndRecord, mode: .videoChat, options: opts)
            try session.setPreferredIOBufferDuration(0.02)
            try session.setActive(true)
            return "HD Voice/Video Session"
        } catch {
            return "AudioSession cảnh báo: \(error.localizedDescription)"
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
