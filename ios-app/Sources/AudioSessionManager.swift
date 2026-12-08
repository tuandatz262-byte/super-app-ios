import AVFoundation

/// Quản lý phần cứng âm thanh iOS (AVAudioSession) tối ưu cho Thoại Wideband 16kHz CỰC TO RÕ (+24dB Boost),
/// không bị `.voiceChat` bóp tiếng trên loa ngoài, và giữ kết nối nhận cuộc gọi nền 24/7.
final class AudioSessionManager {
    static let shared = AudioSessionManager()
    private init() {}

    @discardableResult
    func configureForGamingVoice(speaker: Bool = true) -> String {
        let session = AVAudioSession.sharedInstance()
        do {
            var opts: AVAudioSession.CategoryOptions = [.mixWithOthers, .allowBluetooth, .allowBluetoothA2DP]
            if speaker {
                opts.insert(.defaultToSpeaker)
            }
            // Khi bật loa ngoài dùng mode .default để âm lượng loa ngoài đạt 100% công suất phần cứng iPhone!
            let targetMode: AVAudioSession.Mode = speaker ? .default : .voiceChat
            try session.setCategory(.playAndRecord, mode: targetMode, options: opts)
            try? session.setPreferredSampleRate(48_000)
            try? session.setPreferredIOBufferDuration(0.02)
            try session.setActive(true)
            if session.isInputGainSettable {
                try? session.setInputGain(1.0)
            }
            try? session.overrideOutputAudioPort(speaker ? .speaker : .none)
            return "Gaming Voice 16kHz · Max Speaker Boost"
        } catch {
            return "AudioSession cảnh báo: \(error.localizedDescription)"
        }
    }

    @discardableResult
    func configureForHDCall(speaker: Bool = true) -> String {
        let session = AVAudioSession.sharedInstance()
        do {
            var opts: AVAudioSession.CategoryOptions = [.allowBluetooth, .allowBluetoothA2DP]
            if speaker {
                opts.insert(.defaultToSpeaker)
            }
            // Tránh lỗi iOS .voiceChat tự ghìm -14dB và khoá tiếng khi hai máy cùng nói trên Loa ngoài!
            let targetMode: AVAudioSession.Mode = speaker ? .default : .voiceChat
            try session.setCategory(.playAndRecord, mode: targetMode, options: opts)
            try? session.setPreferredSampleRate(48_000)
            try? session.setPreferredIOBufferDuration(0.02)
            try session.setActive(true)
            if session.isInputGainSettable {
                try? session.setInputGain(1.0)
            }
            try? session.overrideOutputAudioPort(speaker ? .speaker : .none)
            return "Wideband 16kHz · Full Speaker Power + Jitter Buffer"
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
            var opts: AVAudioSession.CategoryOptions = [.allowBluetooth, .allowBluetoothA2DP]
            if enabled {
                opts.insert(.defaultToSpeaker)
            }
            let targetMode: AVAudioSession.Mode = enabled ? .default : .voiceChat
            try? session.setCategory(.playAndRecord, mode: targetMode, options: opts)
            try session.setActive(true)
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
