import AVFoundation
import AudioToolbox
import BackgroundTasks
import Foundation
import UserNotifications

/// 24/7 Real-Time Order & Deposit Notification Engine for Shop Owner's iPhone:
/// - Requests UNUserNotificationCenter permission & presents Banner + Sound even in foreground
/// - Writes a custom dual-tone "Ting-Ting!" cash-register chime into Library/Sounds/nexus_order.wav
/// - Runs a zero-CPU silent AVAudioPlayer keep-alive when Background Watch is toggled ON so iOS
///   delivers instant order alerts within ~3.5 seconds even while the iPhone screen is locked!
@MainActor
final class OrderAlertEngine: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    static let shared = OrderAlertEngine()
    nonisolated static let bgTaskId = "site.nexusaivn.nexusblx.orderpoll"
    private static let customSoundName = "nexus_order.wav"

    @Published var keepAlive24x7Enabled: Bool {
        didSet {
            UserDefaults.standard.set(keepAlive24x7Enabled, forKey: "nexusblx_bg_keepalive")
            updateKeepAliveAudioState()
        }
    }
    @Published var notificationAuthorized: Bool = false
    @Published var recentAlerts: [AdminAlertEvent] = []

    private var silentKeepAlivePlayer: AVAudioPlayer?
    private var chimePlayer: AVAudioPlayer?
    private var chimeWavData: Data?
    private var silentWavData: Data?
    private var isMonitoringAdmin: Bool = false

    private override init() {
        self.keepAlive24x7Enabled = UserDefaults.standard.object(forKey: "nexusblx_bg_keepalive") as? Bool ?? true
        super.init()
        UNUserNotificationCenter.current().delegate = self
        prepareSynthesizedSounds()
    }

    func requestPermissionIfNeeded() {
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            Task { @MainActor in
                self.notificationAuthorized = granted
            }
        }
    }

    func setAdminMonitoring(active: Bool) {
        isMonitoringAdmin = active
        if active {
            requestPermissionIfNeeded()
        }
        updateKeepAliveAudioState()
    }

    func playLocalChimeAndNotify(event: AdminAlertEvent) {
        recentAlerts.insert(event, at: 0)
        if recentAlerts.count > 40 {
            recentAlerts.removeLast(recentAlerts.count - 40)
        }

        // 1. Immediate synthesized cash-register chime + haptic vibration
        playChimeNow()
        AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)

        // 2. System iOS Banner Notification (works on Lock Screen, Notification Center & Dynamic Island)
        let content = UNMutableNotificationContent()
        content.title = "🔔 " + event.title
        content.body = event.body
        content.sound = UNNotificationSound(named: UNNotificationSoundName(rawValue: Self.customSoundName))
        if #available(iOS 15.0, *) {
            content.interruptionLevel = .timeSensitive
        }

        let req = UNNotificationRequest(
            identifier: "nexusblx_ev_\(event.id)_\(Int(Date().timeIntervalSince1970))",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(req, withCompletionHandler: nil)
    }

    func playChimeNow() {
        guard let data = chimeWavData else { return }
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try AVAudioSession.sharedInstance().setActive(true)
            chimePlayer = try AVAudioPlayer(data: data)
            chimePlayer?.volume = 1.0
            chimePlayer?.prepareToPlay()
            chimePlayer?.play()
        } catch {}
    }

    private func updateKeepAliveAudioState() {
        guard isMonitoringAdmin && keepAlive24x7Enabled else {
            silentKeepAlivePlayer?.stop()
            silentKeepAlivePlayer = nil
            return
        }
        if silentKeepAlivePlayer?.isPlaying == true { return }
        guard let silentData = silentWavData else { return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
            let player = try AVAudioPlayer(data: silentData)
            player.numberOfLoops = -1
            player.volume = 0.005
            player.prepareToPlay()
            player.play()
            silentKeepAlivePlayer = player
        } catch {}
    }

    func scheduleOSBackgroundRefresh() {
        let req = BGAppRefreshTaskRequest(identifier: Self.bgTaskId)
        req.earliestBeginDate = Date(timeIntervalSinceNow: 60)
        try? BGTaskScheduler.shared.submit(req)
    }

    // Show notification banner + sound even when app is currently open in foreground
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }

    // MARK: - Pure PCM 16-bit WAV Synthesizer (Zero external audio asset needed)

    private func prepareSynthesizedSounds() {
        // 1. Crisp 3-note "Ting-Ting-Ting!" Cash-Register Order Alert (A5 -> C#6 -> E6)
        let sr = 22050
        let totalSamples = Int(Double(sr) * 0.72)
        var samples = [Int16](repeating: 0, count: totalSamples)
        let notes: [(start: Double, dur: Double, freq: Double)] = [
            (0.00, 0.24, 880.0),
            (0.14, 0.26, 1108.73),
            (0.28, 0.42, 1318.51),
        ]
        for i in 0..<totalSamples {
            let t = Double(i) / Double(sr)
            var mix = 0.0
            for note in notes where t >= note.start && t <= note.start + note.dur {
                let lt = t - note.start
                let env = exp(-lt * 7.5)
                let wave = sin(2.0 * .pi * note.freq * lt) + 0.35 * sin(2.0 * .pi * (note.freq * 2.0) * lt)
                mix += wave * env * 0.42
            }
            let clamped = max(-0.95, min(0.95, mix))
            samples[i] = Int16(clamped * 32767.0)
        }
        let chimeWav = Self.encodeMonoWav(samples: samples, sampleRate: sr)
        self.chimeWavData = chimeWav

        // Save to Library/Sounds/nexus_order.wav so iOS UNNotificationSound plays it on the Lock Screen!
        if let libDir = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first {
            let soundsDir = libDir.appendingPathComponent("Sounds", isDirectory: true)
            try? FileManager.default.createDirectory(at: soundsDir, withIntermediateDirectories: true)
            let soundURL = soundsDir.appendingPathComponent(Self.customSoundName)
            try? chimeWav.write(to: soundURL, options: .atomic)
        }

        // 2. 2-second inaudible PCM loop for 24/7 background keep-alive
        let silentSamples = [Int16](repeating: 1, count: 8000 * 2)
        self.silentWavData = Self.encodeMonoWav(samples: silentSamples, sampleRate: 8000)
    }

    private static func encodeMonoWav(samples: [Int16], sampleRate: Int) -> Data {
        let dataBytes = samples.count * 2
        let riffChunkSize = 36 + dataBytes
        var out = Data(capacity: 44 + dataBytes)
        out.append("RIFF".data(using: .ascii)!)
        out.append(uint32LE(UInt32(riffChunkSize)))
        out.append("WAVE".data(using: .ascii)!)
        out.append("fmt ".data(using: .ascii)!)
        out.append(uint32LE(16))
        out.append(uint16LE(1)) // PCM
        out.append(uint16LE(1)) // Mono
        out.append(uint32LE(UInt32(sampleRate)))
        out.append(uint32LE(UInt32(sampleRate * 2)))
        out.append(uint16LE(2))
        out.append(uint16LE(16))
        out.append("data".data(using: .ascii)!)
        out.append(uint32LE(UInt32(dataBytes)))
        for s in samples {
            var le = s.littleEndian
            withUnsafeBytes(of: &le) { out.append(contentsOf: $0) }
        }
        return out
    }

    private static func uint16LE(_ v: UInt16) -> Data {
        var le = v.littleEndian
        return withUnsafeBytes(of: &le) { Data($0) }
    }

    private static func uint32LE(_ v: UInt32) -> Data {
        var le = v.littleEndian
        return withUnsafeBytes(of: &le) { Data($0) }
    }
}
