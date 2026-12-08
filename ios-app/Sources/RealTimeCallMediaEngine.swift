import Foundation
import AVFoundation
import CoreImage
import CoreMedia
import CoreVideo
import ReplayKit
import SwiftUI
import UIKit

/// Real-Time Call Media Engine (v2.9.0 Official):
/// - Continuous circular ring buffer + AVAudioSourceNode for gapless 16kHz wideband voice
/// - Adaptive microphone and speaker gain boost with soft limiting
/// - High-resolution 960px ReplayKit screen capture.
final class RealTimeCallMediaEngine: ObservableObject {
    static let shared = RealTimeCallMediaEngine()

    static let voiceSampleRate: Double = 16_000.0
    private static let ringCapacity: Int = 64_000
    private static let prebufferSamples: Int = 2_880
    private static let maxLatencySamples: Int = 16_800

    @Published var remoteFrameImage: UIImage?
    @Published var remoteFrameKind: String = "none"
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
    private var agcGain: Float = 6.0
    private var lastMeterUpdate: CFAbsoluteTime = 0
    private var lastScreenCaptureTime: CFAbsoluteTime = 0

    private let jitterLock = NSLock()
    private var ringBuffer = [Float](repeating: 0.0, count: 64_000)
    private var ringReadPos: Int = 0
    private var ringWritePos: Int = 0
    private var ringAvailable: Int = 0
    private var jitterPrimed: Bool = false
    private var lastPlayedSample: Float = 0.0

    private var activeGamingMode: Bool = false
    private var activeSpeaker: Bool = true
    private var shouldKeepAudioAlive: Bool = false
    private var configObserver: NSObjectProtocol?
    private var interruptionObserver: NSObjectProtocol?
    private var routeObserver: NSObjectProtocol?
    private var watchdogTimer: Timer?

    private var audioEngine: AVAudioEngine?
    private var sourceNode: AVAudioSourceNode?
    private let streamFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate: 16_000.0,
        channels: 1,
        interleaved: false
    )!

    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private let screenProcessQueue = DispatchQueue(label: "superapp.screenshare.encode", qos: .userInitiated)

    private init() {}

    // MARK: - ITU-T G.711 u-law 16kHz Codec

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

    @inline(__always)
    private static func softLimit(_ x: Float) -> Float {
        let ax = abs(x)
        if ax <= 0.65 { return x }
        let sign: Float = x >= 0 ? 1.0 : -1.0
        return sign * (0.65 + 0.34 * tanh((ax - 0.65) * 2.2))
    }

    // MARK: - Audio Capture & Continuous Playback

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

    func setSpeakerOn(_ speaker: Bool) {
        activeSpeaker = speaker
        AudioSessionManager.shared.setSpeaker(enabled: speaker)
        if shouldKeepAudioAlive, let eng = audioEngine, !eng.isRunning {
            try? eng.start()
        }
    }

    func startAudio(gamingMode: Bool, speaker: Bool) {
        stopAudioInternal(keepAliveFlag: true)
        activeGamingMode = gamingMode
        activeSpeaker = speaker
        shouldKeepAudioAlive = true

        if gamingMode {
            _ = AudioSessionManager.shared.configureForGamingVoice(speaker: speaker)
        } else {
            _ = AudioSessionManager.shared.configureForHDCall(speaker: speaker)
        }

        jitterLock.lock()
        ringReadPos = 0
        ringWritePos = 0
        ringAvailable = 0
        jitterPrimed = false
        lastPlayedSample = 0.0
        jitterLock.unlock()

        let engine = AVAudioEngine()

        let srcNode = AVAudioSourceNode(format: streamFormat) { [weak self] _, _, frameCount, audioBufferList -> OSStatus in
            let abl = UnsafeMutableAudioBufferListPointer(audioBufferList)
            let count = Int(frameCount)
            guard let self, let outPtr = abl.first?.mData?.assumingMemoryBound(to: Float.self) else {
                for buf in abl {
                    if let p = buf.mData { memset(p, 0, Int(buf.mDataByteSize)) }
                }
                return noErr
            }
            self.fillOutputSamples(into: outPtr, count: count)
            if abl.count > 1 {
                for ch in 1..<abl.count {
                    if let p = abl[ch].mData?.assumingMemoryBound(to: Float.self) {
                        memcpy(p, outPtr, count * MemoryLayout<Float>.size)
                    }
                }
            }
            return noErr
        }

        engine.attach(srcNode)
        engine.connect(srcNode, to: engine.mainMixerNode, format: streamFormat)
        srcNode.volume = 1.0
        engine.mainMixerNode.outputVolume = 1.0

        let inputNode = engine.inputNode
        let inputFormat = inputNode.outputFormat(forBus: 0)
        if AVAudioSession.sharedInstance().recordPermission == .granted,
           inputFormat.sampleRate >= 8000,
           inputFormat.channelCount > 0 {
            mediaLock.lock()
            resamplePhase = 0.0
            agcGain = 6.0
            outboundMuLawBuffer.removeAll(keepingCapacity: true)
            mediaLock.unlock()

            inputNode.installTap(onBus: 0, bufferSize: 1024, format: nil) { [weak self] buffer, _ in
                self?.handleCapturedAudio(buffer)
            }
        }

        engine.prepare()
        do {
            try engine.start()
            self.audioEngine = engine
            self.sourceNode = srcNode

            AudioSessionManager.shared.setSpeaker(enabled: speaker)
            installAudioObservers(for: engine)
            startAudioWatchdog()

            DispatchQueue.main.async {
                self.isAudioRunning = true
            }
        } catch {
            print("RealTimeCallMediaEngine audio start error: \(error)")
            inputNode.removeTap(onBus: 0)
        }
    }

    private func fillOutputSamples(into dst: UnsafeMutablePointer<Float>, count: Int) {
        jitterLock.lock()
        defer { jitterLock.unlock() }

        if !jitterPrimed {
            if ringAvailable >= Self.prebufferSamples {
                jitterPrimed = true
            } else {
                for i in 0..<count {
                    lastPlayedSample *= 0.92
                    dst[i] = lastPlayedSample
                }
                return
            }
        }

        if ringAvailable == 0 {
            jitterPrimed = false
            for i in 0..<count {
                lastPlayedSample *= 0.90
                dst[i] = lastPlayedSample
            }
            return
        }

        let cap = Self.ringCapacity
        var rPos = ringReadPos
        var avail = ringAvailable
        var prev = lastPlayedSample

        for i in 0..<count {
            if avail > 0 {
                let s = ringBuffer[rPos]
                rPos += 1
                if rPos >= cap { rPos = 0 }
                avail -= 1
                prev = s
                dst[i] = s
            } else {
                prev *= 0.96
                dst[i] = prev
            }
        }

        ringReadPos = rPos
        ringAvailable = avail
        lastPlayedSample = prev
    }

    private func installAudioObservers(for engine: AVAudioEngine) {
        let nc = NotificationCenter.default
        configObserver = nc.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: engine,
            queue: .main
        ) { [weak self] _ in
            guard let self, self.shouldKeepAudioAlive else { return }
            if let eng = self.audioEngine, !eng.isRunning {
                self.startAudio(gamingMode: self.activeGamingMode, speaker: self.activeSpeaker)
            }
        }

        interruptionObserver = nc.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let self, self.shouldKeepAudioAlive,
                  let typeVal = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: typeVal) else { return }
            if type == .ended {
                self.startAudio(gamingMode: self.activeGamingMode, speaker: self.activeSpeaker)
            }
        }

        routeObserver = nc.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self, self.shouldKeepAudioAlive else { return }
            if self.activeSpeaker {
                try? AVAudioSession.sharedInstance().overrideOutputAudioPort(.speaker)
            }
        }
    }

    private func startAudioWatchdog() {
        watchdogTimer?.invalidate()
        watchdogTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            guard let self, self.shouldKeepAudioAlive else { return }
            if self.audioEngine?.isRunning != true {
                self.startAudio(gamingMode: self.activeGamingMode, speaker: self.activeSpeaker)
            }
        }
    }

    func stopAudio() {
        stopAudioInternal(keepAliveFlag: false)
    }

    private func stopAudioInternal(keepAliveFlag: Bool) {
        shouldKeepAudioAlive = keepAliveFlag
        watchdogTimer?.invalidate()
        watchdogTimer = nil
        for obs in [configObserver, interruptionObserver, routeObserver] {
            if let o = obs { NotificationCenter.default.removeObserver(o) }
        }
        configObserver = nil
        interruptionObserver = nil
        routeObserver = nil

        if let engine = audioEngine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        audioEngine = nil
        sourceNode = nil

        mediaLock.lock()
        outboundMuLawBuffer.removeAll(keepingCapacity: false)
        resamplePhase = 0.0
        mediaLock.unlock()

        jitterLock.lock()
        ringReadPos = 0
        ringWritePos = 0
        ringAvailable = 0
        jitterPrimed = false
        lastPlayedSample = 0.0
        jitterLock.unlock()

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

        var sumSq: Float = 0.0
        let strideStep = max(1, frameCount / 128)
        var samplesCount = 0
        var idx = 0
        while idx < frameCount {
            let s = chData[idx]
            sumSq += s * s
            samplesCount += 1
            idx += strideStep
        }
        let rms = sqrt(sumSq / Float(max(1, samplesCount)))

        var currentGain: Float = 6.0
        mediaLock.lock()
        if rms > 0.0020 {
            let desired = min(14.0, max(3.2, 0.42 / rms))
            let alpha: Float = (desired < agcGain) ? 0.30 : 0.12
            agcGain = agcGain + (desired - agcGain) * alpha
        } else {
            agcGain = agcGain + (3.8 - agcGain) * 0.04
        }
        currentGain = agcGain
        mediaLock.unlock()

        let now = CFAbsoluteTimeGetCurrent()
        if now - lastMeterUpdate >= 0.08 {
            lastMeterUpdate = now
            let normalized = max(0.08, min(1.0, CGFloat(rms * currentGain * 2.4)))
            DispatchQueue.main.async {
                self.liveMicLevel = muted ? 0.08 : normalized
            }
        }

        if muted { return }
        mediaLock.lock()
        if isMicMutedFlag {
            mediaLock.unlock()
            return
        }

        let step = sr / Self.voiceSampleRate
        var phase = resamplePhase
        var chunk = [UInt8]()
        chunk.reserveCapacity(Int(Double(frameCount) / step) + 4)

        while phase < Double(frameCount) {
            let i = Int(phase)
            let boosted = Self.softLimit(chData[i] * currentGain)
            let pcm16 = Int16(max(-1.0, min(1.0, boosted)) * 32767.0)
            chunk.append(Self.linearToMuLaw(pcm16))
            phase += step
        }
        resamplePhase = phase - Double(frameCount)

        if !chunk.isEmpty {
            outboundMuLawBuffer.append(contentsOf: chunk)
            if outboundMuLawBuffer.count > 32_000 {
                outboundMuLawBuffer.removeFirst(outboundMuLawBuffer.count - 32_000)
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
        guard !ulawData.isEmpty, shouldKeepAudioAlive else { return }

        if let eng = audioEngine, !eng.isRunning {
            try? eng.start()
        }

        let count = ulawData.count
        var decoded = [Float](repeating: 0.0, count: count)

        var sumSq: Float = 0.0
        ulawData.withUnsafeBytes { rawBuf in
            guard let bytes = rawBuf.bindMemory(to: UInt8.self).baseAddress else { return }
            for i in 0..<count {
                let f = Float(Self.muLawToLinear(bytes[i])) / 32768.0
                decoded[i] = f
                sumSq += f * f
            }
        }
        let rms = sqrt(sumSq / Float(max(1, count)))
        let rxGain: Float = (rms > 0.003) ? min(4.2, max(2.2, 0.46 / rms)) : 2.4

        jitterLock.lock()
        let cap = Self.ringCapacity
        var wPos = ringWritePos
        var avail = ringAvailable

        for i in 0..<count {
            let sample = Self.softLimit(decoded[i] * rxGain)
            if avail == cap {
                ringReadPos = (ringReadPos + 1) % cap
                avail -= 1
            }
            ringBuffer[wPos] = sample
            wPos += 1
            if wPos >= cap { wPos = 0 }
            avail += 1
        }

        if avail > Self.maxLatencySamples {
            let trim = avail - (Self.prebufferSamples * 3)
            if trim > 0 {
                ringReadPos = (ringReadPos + trim) % cap
                avail -= trim
            }
        }

        ringWritePos = wPos
        ringAvailable = avail
        if avail >= Self.prebufferSamples {
            jitterPrimed = true
        }
        jitterLock.unlock()
    }

    // MARK: - Sharp HD Camera & ReplayKit Screen Sharing

    func pushLocalCameraFrame(_ jpegData: Data) {
        mediaLock.lock()
        defer { mediaLock.unlock() }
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
                let maxDim: CGFloat = 960.0
                let scale = min(1.0, maxDim / max(extent.width, extent.height))
                let scaled = scale < 1.0
                    ? ciImage.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                    : ciImage
                guard let cgImg = self.ciContext.createCGImage(scaled, from: scaled.extent) else { return }
                let uiImg = UIImage(cgImage: cgImg)
                guard let jpeg = uiImg.jpegData(compressionQuality: 0.72) else { return }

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
        guard let data = jpegData else { return }
        DispatchQueue.global(qos: .userInteractive).async { [weak self] in
            guard let self, let img = UIImage(data: data) else { return }
            DispatchQueue.main.async {
                self.remoteFrameImage = img
                self.remoteFrameKind = kind
            }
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
