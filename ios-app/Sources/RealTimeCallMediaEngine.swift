import Foundation
import AVFoundation
import CoreImage
import CoreMedia
import CoreVideo
import ReplayKit
import SwiftUI
import UIKit

/// Động cơ truyền thông Thời Gian Thực (v2.7.0 Official):
/// - Thoại 2 chiều chuẩn ITU-T G.711 μ-law 8kHz (tương thích 100% bit-for-bit với Android APK)
/// - Chia sẻ Màn hình trực tiếp bằng Apple ReplayKit (tương thích hoàn toàn ESign / KSign / Sideloadly)
/// - Phát khung hình Camera / Màn hình của đầu dây bên kia mượt mà theo thời gian thực.
final class RealTimeCallMediaEngine: ObservableObject {
    static let shared = RealTimeCallMediaEngine()

    @Published var remoteFrameImage: UIImage?
    @Published var remoteFrameKind: String = "none" // "none" | "camera" | "screen"
    @Published var isScreenSharing: Bool = false
    @Published var screenShareError: String = ""
    @Published var liveMicLevel: CGFloat = 0.08
    @Published var isAudioRunning: Bool = false

    private let mediaLock = NSLock()
    private var outboundMuLawBuffer = Data()
    private var latestOutboundFrame: (kind: String, data: Data)?
    private var isMicMutedFlag: Bool = false
    private var isScreenSharingFlag: Bool = false
    private var resamplePhase: Double = 0.0
    private var lastMeterUpdate: CFAbsoluteTime = 0
    private var lastScreenCaptureTime: CFAbsoluteTime = 0

    private var audioEngine: AVAudioEngine?
    private var playerNode: AVAudioPlayerNode?
    private let playbackFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate: 8000.0,
        channels: 1,
        interleaved: false
    )!

    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private let screenProcessQueue = DispatchQueue(label: "superapp.screenshare.encode", qos: .userInitiated)

    private init() {}

    // MARK: - ITU-T G.711 μ-law 8kHz Codec (Khớp 100% với Android CallMediaEngine.java)

    static func linearToMuLaw(_ sample: Int16) -> UInt8 {
        let bias = 0x84
        let clip = 32635
        var pcm = Int(sample)
        var sign = 0
        if pcm < 0 {
            sign = 0x80
            pcm = -pcm
        }
        if pcm > clip { pcm = clip }
        pcm += bias

        var exponent = 7
        var expMask = 0x4000
        while exponent > 0 && (pcm & expMask) == 0 {
            exponent -= 1
            expMask >>= 1
        }
        let mantissa = (pcm >> (exponent + 3)) & 0x0F
        return UInt8(~(sign | (exponent << 4) | mantissa) & 0xFF)
    }

    static func muLawToLinear(_ ulawByte: UInt8) -> Int16 {
        let u = ~Int(ulawByte) & 0xFF
        let sign = u & 0x80
        let exponent = (u >> 4) & 0x07
        let mantissa = u & 0x0F
        var sample = ((mantissa << 3) + 0x84) << exponent
        sample -= 0x84
        let signed = (sign != 0) ? -sample : sample
        return Int16(max(-32768, min(32767, signed)))
    }

    // MARK: - Audio Capture + Playback (AVAudioEngine)

    func setMicMuted(_ muted: Bool) {
        mediaLock.lock()
        isMicMutedFlag = muted
        if muted {
            outboundMuLawBuffer.removeAll(keepingCapacity: true)
        }
        mediaLock.unlock()
        if muted {
            DispatchQueue.main.async {
                self.liveMicLevel = 0.08
            }
        }
    }

    func startAudio(gamingMode: Bool, speaker: Bool) {
        stopAudio()

        if gamingMode {
            _ = AudioSessionManager.shared.configureForGamingVoice(speaker: speaker)
        } else {
            _ = AudioSessionManager.shared.configureForHDCall(speaker: speaker)
        }

        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: playbackFormat)

        let inputNode = engine.inputNode
        let inputFormat = inputNode.outputFormat(forBus: 0)
        if AVAudioSession.sharedInstance().recordPermission == .granted,
           inputFormat.sampleRate >= 8000,
           inputFormat.channelCount > 0 {
            mediaLock.lock()
            resamplePhase = 0.0
            outboundMuLawBuffer.removeAll(keepingCapacity: true)
            mediaLock.unlock()

            inputNode.installTap(onBus: 0, bufferSize: 1024, format: nil) { [weak self] buffer, _ in
                self?.handleCapturedAudio(buffer)
            }
        }

        engine.prepare()
        do {
            try engine.start()
            player.play()
            self.audioEngine = engine
            self.playerNode = player
            DispatchQueue.main.async {
                self.isAudioRunning = true
            }
        } catch {
            print("RealTimeCallMediaEngine audio start error: \(error)")
            inputNode.removeTap(onBus: 0)
        }
    }

    func stopAudio() {
        if let engine = audioEngine {
            engine.inputNode.removeTap(onBus: 0)
            playerNode?.stop()
            engine.stop()
        }
        audioEngine = nil
        playerNode = nil

        mediaLock.lock()
        outboundMuLawBuffer.removeAll(keepingCapacity: false)
        resamplePhase = 0.0
        mediaLock.unlock()

        DispatchQueue.main.async {
            self.isAudioRunning = false
            self.liveMicLevel = 0.08
        }
    }

    private func handleCapturedAudio(_ buffer: AVAudioPCMBuffer) {
        guard let chData = buffer.floatChannelData?[0] else { return }
        let frameCount = Int(buffer.frameLength)
        let sr = buffer.format.sampleRate
        guard frameCount > 0, sr >= 8000.0 else { return }

        mediaLock.lock()
        let muted = isMicMutedFlag
        mediaLock.unlock()

        // 1. Tính âm lượng RMS thật để hiển thị sóng giọng nói Micro
        var sumSq: Float = 0.0
        let strideStep = max(1, frameCount / 64)
        var samplesCount = 0
        var idx = 0
        while idx < frameCount {
            let s = chData[idx]
            sumSq += s * s
            samplesCount += 1
            idx += strideStep
        }
        let rms = sqrt(sumSq / Float(max(1, samplesCount)))
        let now = CFAbsoluteTimeGetCurrent()
        if now - lastMeterUpdate >= 0.09 {
            lastMeterUpdate = now
            let normalized = max(0.08, min(1.0, CGFloat(rms * 5.2)))
            DispatchQueue.main.async {
                self.liveMicLevel = muted ? 0.08 : normalized
            }
        }

        // 2. Nén xuống 8000Hz mono ITU-T G.711 μ-law nếu Mic đang mở
        if muted { return }
        mediaLock.lock()
        if isMicMutedFlag {
            mediaLock.unlock()
            return
        }

        let step = sr / 8000.0
        var phase = resamplePhase
        var chunk = [UInt8]()
        chunk.reserveCapacity(Int(Double(frameCount) / step) + 4)

        while phase < Double(frameCount) {
            let i = Int(phase)
            let clamped = max(-1.0, min(1.0, chData[i]))
            let pcm16 = Int16(clamped * 32767.0)
            chunk.append(Self.linearToMuLaw(pcm16))
            phase += step
        }
        resamplePhase = phase - Double(frameCount)

        if !chunk.isEmpty {
            outboundMuLawBuffer.append(contentsOf: chunk)
            // Giới hạn tối đa 2 giây (16 KB) để không bao giờ bị trễ dồn khi mạng chậm
            if outboundMuLawBuffer.count > 16000 {
                outboundMuLawBuffer.removeFirst(outboundMuLawBuffer.count - 16000)
            }
        }
        mediaLock.unlock()
    }

    func drainOutboundAudio() -> Data? {
        mediaLock.lock()
        defer { mediaLock.unlock() }
        guard !outboundMuLawBuffer.isEmpty else { return nil }
        let out = outboundMuLawBuffer
        outboundMuLawBuffer.removeAll(keepingCapacity: true)
        return out
    }

    func enqueueRemoteAudio(_ ulawData: Data) {
        guard !ulawData.isEmpty,
              let engine = audioEngine, engine.isRunning,
              let player = playerNode else { return }

        let count = ulawData.count
        guard let pcmBuffer = AVAudioPCMBuffer(pcmFormat: playbackFormat, frameCapacity: AVAudioFrameCount(count)),
              let dst = pcmBuffer.floatChannelData?[0] else { return }
        pcmBuffer.frameLength = AVAudioFrameCount(count)

        ulawData.withUnsafeBytes { rawBuf in
            guard let bytes = rawBuf.bindMemory(to: UInt8.self).baseAddress else { return }
            for i in 0..<count {
                let s16 = Self.muLawToLinear(bytes[i])
                dst[i] = Float(s16) / 32768.0
            }
        }

        if !player.isPlaying {
            player.play()
        }
        player.scheduleBuffer(pcmBuffer, completionHandler: nil)
    }

    // MARK: - Live Camera & Apple ReplayKit Screen Sharing

    func pushLocalCameraFrame(_ jpegData: Data) {
        mediaLock.lock()
        defer { mediaLock.unlock() }
        // Ưu tiên luồng Chia sẻ Màn hình khi đang bật Share MH
        guard !isScreenSharingFlag else { return }
        latestOutboundFrame = (kind: "camera", data: jpegData)
    }

    func drainOutboundFrame() -> (kind: String, data: Data)? {
        mediaLock.lock()
        defer { mediaLock.unlock() }
        let out = latestOutboundFrame
        latestOutboundFrame = nil
        return out
    }

    func startScreenShare() {
        let recorder = RPScreenRecorder.shared()
        guard recorder.isAvailable else {
            DispatchQueue.main.async {
                self.screenShareError = "ReplayKit hiện chưa khả dụng trên thiết bị này."
            }
            return
        }

        DispatchQueue.main.async {
            self.screenShareError = ""
        }

        recorder.isMicrophoneEnabled = false
        recorder.startCapture(handler: { [weak self] sampleBuffer, bufferType, error in
            guard let self, error == nil, bufferType == .video else { return }
            let now = CFAbsoluteTimeGetCurrent()
            guard now - self.lastScreenCaptureTime >= 0.22 else { return }
            self.lastScreenCaptureTime = now

            guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
            self.screenProcessQueue.async {
                let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
                let extent = ciImage.extent
                guard extent.width > 0 && extent.height > 0 else { return }
                let maxDim: CGFloat = 540.0
                let scale = min(1.0, maxDim / max(extent.width, extent.height))
                let scaled = scale < 1.0
                    ? ciImage.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                    : ciImage
                guard let cgImg = self.ciContext.createCGImage(scaled, from: scaled.extent) else { return }
                let uiImg = UIImage(cgImage: cgImg)
                guard let jpeg = uiImg.jpegData(compressionQuality: 0.50) else { return }

                self.mediaLock.lock()
                if self.isScreenSharingFlag {
                    self.latestOutboundFrame = (kind: "screen", data: jpeg)
                }
                self.mediaLock.unlock()
            }
        }, completionHandler: { [weak self] error in
            guard let self else { return }
            DispatchQueue.main.async {
                if let error {
                    self.mediaLock.lock()
                    self.isScreenSharingFlag = false
                    self.mediaLock.unlock()
                    self.isScreenSharing = false
                    self.screenShareError = "Chưa bật chia sẻ màn hình: \(error.localizedDescription)"
                } else {
                    self.mediaLock.lock()
                    self.isScreenSharingFlag = true
                    self.mediaLock.unlock()
                    self.isScreenSharing = true
                    self.screenShareError = ""
                }
            }
        })
    }

    func stopScreenShare() {
        mediaLock.lock()
        isScreenSharingFlag = false
        latestOutboundFrame = nil
        mediaLock.unlock()

        let recorder = RPScreenRecorder.shared()
        if recorder.isRecording {
            recorder.stopCapture { _ in }
        }
        DispatchQueue.main.async {
            self.isScreenSharing = false
        }
    }

    func updateRemoteFrame(jpegData: Data?, kind: String) {
        if kind == "none" || jpegData == nil || jpegData?.isEmpty == true {
            DispatchQueue.main.async {
                self.remoteFrameImage = nil
                self.remoteFrameKind = "none"
            }
            return
        }
        guard let data = jpegData, let img = UIImage(data: data) else { return }
        DispatchQueue.main.async {
            self.remoteFrameImage = img
            self.remoteFrameKind = kind
        }
    }

    func stopAll() {
        stopScreenShare()
        stopAudio()
        mediaLock.lock()
        latestOutboundFrame = nil
        mediaLock.unlock()
        DispatchQueue.main.async {
            self.remoteFrameImage = nil
            self.remoteFrameKind = "none"
            self.screenShareError = ""
        }
    }
}
