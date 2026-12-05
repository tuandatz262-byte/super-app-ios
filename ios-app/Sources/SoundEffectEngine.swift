import Foundation
import AVFoundation
import AudioToolbox

/// Bộ tổng hợp hiệu ứng âm thanh chuẩn PCM WAV chạy trực tiếp trong RAM + rung iPhone
/// (Không cần file MP3 rời, phát tức thì không bao giờ lỗi thiếu asset).
final class SoundEffectEngine {
    static let shared = SoundEffectEngine()

    private var loopPlayer: AVAudioPlayer?
    private var fxPlayer: AVAudioPlayer?
    private var vibrateTimer: Timer?

    private lazy var ringbackWAV: Data = makeToneWAV(
        segments: [
            (freqs: [440, 480], duration: 1.0, volume: 0.24),
            (freqs: [], duration: 1.8, volume: 0.0)
        ]
    )

    private lazy var ringtoneWAV: Data = makeToneWAV(
        segments: [
            (freqs: [587.33, 880.0], duration: 0.16, volume: 0.30),
            (freqs: [739.99, 1108.73], duration: 0.16, volume: 0.30),
            (freqs: [880.0, 1318.51], duration: 0.22, volume: 0.32),
            (freqs: [1174.66], duration: 0.28, volume: 0.30),
            (freqs: [], duration: 0.95, volume: 0.0)
        ]
    )

    private lazy var connectedWAV: Data = makeToneWAV(
        segments: [
            (freqs: [523.25], duration: 0.09, volume: 0.28),
            (freqs: [783.99, 1046.5], duration: 0.16, volume: 0.30)
        ]
    )

    private lazy var endedWAV: Data = makeToneWAV(
        segments: [
            (freqs: [587.33], duration: 0.09, volume: 0.26),
            (freqs: [392.0], duration: 0.18, volume: 0.26)
        ]
    )

    private lazy var gamingModeWAV: Data = makeToneWAV(
        segments: [
            (freqs: [440.0], duration: 0.07, volume: 0.28),
            (freqs: [659.25], duration: 0.07, volume: 0.30),
            (freqs: [880.0, 1318.5], duration: 0.14, volume: 0.32)
        ]
    )

    private lazy var msgSentWAV: Data = makeToneWAV(
        segments: [
            (freqs: [820.0], duration: 0.055, volume: 0.18)
        ]
    )

    private lazy var msgReceivedWAV: Data = makeToneWAV(
        segments: [
            (freqs: [660.0], duration: 0.06, volume: 0.20),
            (freqs: [990.0], duration: 0.09, volume: 0.20)
        ]
    )

    private init() {}

    func startRingback() {
        stopLoopingTones()
        playLoop(data: ringbackWAV, vibrate: false)
    }

    func startIncomingRingtone() {
        stopLoopingTones()
        playLoop(data: ringtoneWAV, vibrate: true)
    }

    func stopLoopingTones() {
        loopPlayer?.stop()
        loopPlayer = nil
        vibrateTimer?.invalidate()
        vibrateTimer = nil
    }

    func playCallConnected() {
        stopLoopingTones()
        playOneShot(data: connectedWAV)
        AudioServicesPlaySystemSound(1519) // Haptic nhẹ xác nhận vào thoại
    }

    func playCallEnded() {
        stopLoopingTones()
        playOneShot(data: endedWAV)
        AudioServicesPlaySystemSound(1520)
    }

    func playGamingModeActivated() {
        playOneShot(data: gamingModeWAV)
        AudioServicesPlaySystemSound(1519)
    }

    func playMessageSent() {
        playOneShot(data: msgSentWAV)
    }

    func playMessageReceived() {
        playOneShot(data: msgReceivedWAV)
    }

    private func playLoop(data: Data, vibrate: Bool) {
        DispatchQueue.main.async {
            do {
                let player = try AVAudioPlayer(data: data, fileTypeHint: AVFileType.wav.rawValue)
                player.numberOfLoops = -1
                player.volume = 1.0
                player.prepareToPlay()
                player.play()
                self.loopPlayer = player
            } catch {
                print("SoundEffectEngine loop error: \(error)")
            }

            if vibrate {
                AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
                self.vibrateTimer = Timer.scheduledTimer(withTimeInterval: 1.8, repeats: true) { _ in
                    AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
                }
            }
        }
    }

    private func playOneShot(data: Data) {
        DispatchQueue.main.async {
            do {
                let player = try AVAudioPlayer(data: data, fileTypeHint: AVFileType.wav.rawValue)
                player.numberOfLoops = 0
                player.volume = 1.0
                player.prepareToPlay()
                player.play()
                self.fxPlayer = player
            } catch {
                print("SoundEffectEngine fx error: \(error)")
            }
        }
    }

    /// Tạo dữ liệu PCM WAV 16-bit mono 44.1kHz mượt mà với fade-in/out chống nổ loa.
    private func makeToneWAV(segments: [(freqs: [Double], duration: Double, volume: Double)]) -> Data {
        let sampleRate: Double = 44100.0
        var pcm = Data()

        for seg in segments {
            let count = Int(sampleRate * seg.duration)
            let fadeSamples = max(1, min(count / 8, Int(sampleRate * 0.012)))
            for i in 0..<count {
                let t = Double(i) / sampleRate
                var sample = 0.0
                if !seg.freqs.isEmpty {
                    for f in seg.freqs {
                        sample += sin(2.0 * Double.pi * f * t)
                    }
                    sample /= Double(seg.freqs.count)
                }
                var env = 1.0
                if i < fadeSamples {
                    env = Double(i) / Double(fadeSamples)
                } else if i > count - fadeSamples {
                    env = Double(count - i) / Double(fadeSamples)
                }
                let val = max(-1.0, min(1.0, sample * seg.volume * env))
                var intSample = Int16(val * 32767.0).littleEndian
                withUnsafeBytes(of: &intSample) { pcm.append(contentsOf: $0) }
            }
        }

        let dataSize = UInt32(pcm.count)
        let chunkSize = UInt32(36 + dataSize)
        var header = Data()
        header.append(contentsOf: "RIFF".utf8)
        appendUInt32(&header, chunkSize)
        header.append(contentsOf: "WAVE".utf8)
        header.append(contentsOf: "fmt ".utf8)
        appendUInt32(&header, 16)          // Subchunk1Size (PCM)
        appendUInt16(&header, 1)           // AudioFormat = PCM
        appendUInt16(&header, 1)           // NumChannels = 1
        appendUInt32(&header, 44100)       // SampleRate
        appendUInt32(&header, 44100 * 2)   // ByteRate
        appendUInt16(&header, 2)           // BlockAlign
        appendUInt16(&header, 16)          // BitsPerSample
        header.append(contentsOf: "data".utf8)
        appendUInt32(&header, dataSize)
        header.append(pcm)
        return header
    }

    private func appendUInt32(_ data: inout Data, _ value: UInt32) {
        var v = value.littleEndian
        withUnsafeBytes(of: &v) { data.append(contentsOf: $0) }
    }

    private func appendUInt16(_ data: inout Data, _ value: UInt16) {
        var v = value.littleEndian
        withUnsafeBytes(of: &v) { data.append(contentsOf: $0) }
    }
}

/// Đo cường độ âm thanh Micro thật theo thời gian thực để vẽ sóng giọng nói trong cuộc gọi.
final class MicLevelMonitor: ObservableObject {
    @Published var level: CGFloat = 0.08

    private var recorder: AVAudioRecorder?
    private var timer: Timer?

    func start() {
        stop()
        guard AVAudioSession.sharedInstance().recordPermission == .granted else {
            DispatchQueue.main.async { self.level = 0.10 }
            return
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("superapp_mic_meter.caf")
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatAppleLossless),
            AVSampleRateKey: 44100.0,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.min.rawValue
        ]
        do {
            let rec = try AVAudioRecorder(url: url, settings: settings)
            rec.isMeteringEnabled = true
            rec.record()
            recorder = rec
            timer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
                guard let self, let r = self.recorder else { return }
                r.updateMeters()
                let power = r.averagePower(forChannel: 0) // -160 dB đến 0 dB
                let normalized = max(0.08, min(1.0, CGFloat((power + 52.0) / 52.0)))
                DispatchQueue.main.async {
                    self.level = normalized
                }
            }
        } catch {
            // Nếu chưa cấp quyền mic, giữ mức nhẹ an toàn
            DispatchQueue.main.async {
                self.level = 0.12
            }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        recorder?.stop()
        recorder = nil
        DispatchQueue.main.async {
            self.level = 0.08
        }
    }
}
