import Foundation
import AVFoundation
import CoreAudio
import AudioToolbox

final class AudioRecorder {
    private var engine: AVAudioEngine?
    private var audioFile: AVAudioFile?
    private var converter: AVAudioConverter?
    private var currentURL: URL?
    private var startTime: Date?
    private var peakRMS: Float = 0.0
    private let writeQueue = DispatchQueue(label: "ai.cadence.audio.write")
    private var configChangeObserver: NSObjectProtocol?

    var onLevelUpdate: (([Float]) -> Void)?
    var onConfigurationChanged: (() -> Void)?
    private var levelBars: [Float] = Array(repeating: 0.06, count: 24)

    static let recordingsDirectory: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = base.appendingPathComponent("Cadence/recordings", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    /// Enumerate ALL macOS audio input devices via CoreAudio HAL — physical, Bluetooth, USB, AND virtual (BlackHole, Krisp, etc.).
    static func listInputDevices() -> [AudioInputDevice] {
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        var dataSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(
            AudioObjectID(kAudioObjectSystemObject),
            &propertyAddress,
            0,
            nil,
            &dataSize
        ) == noErr else { return [] }

        let deviceCount = Int(dataSize) / MemoryLayout<AudioDeviceID>.size
        var deviceIDs = Array(repeating: AudioDeviceID(0), count: deviceCount)
        guard AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &propertyAddress,
            0,
            nil,
            &dataSize,
            &deviceIDs
        ) == noErr else { return [] }

        var results: [AudioInputDevice] = []
        for id in deviceIDs {
            guard hasInputChannels(deviceID: id) else { continue }
            guard let uid = stringProperty(deviceID: id, selector: kAudioDevicePropertyDeviceUID),
                  let name = stringProperty(deviceID: id, selector: kAudioDevicePropertyDeviceNameCFString) else {
                continue
            }
            let transport = transportType(deviceID: id)
            let isVirtual = (transport == kAudioDeviceTransportTypeVirtual || transport == kAudioDeviceTransportTypeAggregate)
            results.append(AudioInputDevice(deviceID: id, uid: uid, name: name, isVirtual: isVirtual))
        }
        return results
    }

    private static func hasInputChannels(deviceID: AudioDeviceID) -> Bool {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: kAudioDevicePropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(deviceID, &addr, 0, nil, &size) == noErr, size > 0 else {
            return false
        }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, raw) == noErr else {
            return false
        }
        let bufferList = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        var channels: UInt32 = 0
        for buf in bufferList {
            channels += buf.mNumberChannels
        }
        return channels > 0
    }

    private static func stringProperty(deviceID: AudioDeviceID, selector: AudioObjectPropertySelector) -> String? {
        var addr = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: CFString?
        var size = UInt32(MemoryLayout<CFString?>.size)
        let status = withUnsafeMutablePointer(to: &value) { ptr in
            AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, ptr)
        }
        guard status == noErr, let str = value else { return nil }
        return str as String
    }

    private static func transportType(deviceID: AudioDeviceID) -> UInt32 {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &value)
        return value
    }

    static func requestMicrophonePermission(completion: @escaping (Bool) -> Void) {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            completion(true)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { granted in
                DispatchQueue.main.async { completion(granted) }
            }
        default:
            completion(false)
        }
    }

    static var isMicrophoneAuthorized: Bool {
        AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    }

    static var microphoneAuthorizationStatus: AVAuthorizationStatus {
        AVCaptureDevice.authorizationStatus(for: .audio)
    }

    func startRecording(preferredDeviceUID: String?) throws -> URL {
        stopCleanupOnly()

        let engine = AVAudioEngine()
        let inputNode = engine.inputNode

        // Apply user-selected CoreAudio device (physical or virtual) by persisted UID
        if let uid = preferredDeviceUID, !uid.isEmpty, uid != "system_default" {
            if let match = Self.listInputDevices().first(where: { $0.uid == uid }),
               let audioUnit = inputNode.audioUnit {
                var devID = match.deviceID
                AudioUnitSetProperty(
                    audioUnit,
                    kAudioOutputUnitProperty_CurrentDevice,
                    kAudioUnitScope_Global,
                    0,
                    &devID,
                    UInt32(MemoryLayout<AudioDeviceID>.size)
                )
            }
        }

        let inputFormat = inputNode.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else {
            throw NSError(domain: "CadenceAudio", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Selected audio input device has no active input stream."
            ])
        }

        guard let targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: 16000,
            channels: 1,
            interleaved: false
        ) else {
            throw NSError(domain: "CadenceAudio", code: 2, userInfo: [
                NSLocalizedDescriptionKey: "Failed to create 16kHz mono PCM format."
            ])
        }

        guard let converter = AVAudioConverter(from: inputFormat, to: targetFormat) else {
            throw NSError(domain: "CadenceAudio", code: 3, userInfo: [
                NSLocalizedDescriptionKey: "Failed to initialize CoreAudio 16kHz resampler."
            ])
        }

        let filename = "\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString.prefix(8)).wav"
        let fileURL = Self.recordingsDirectory.appendingPathComponent(filename)
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 16000.0,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false
        ]
        let audioFile = try AVAudioFile(forWriting: fileURL, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)

        self.engine = engine
        self.converter = converter
        self.audioFile = audioFile
        self.currentURL = fileURL
        self.startTime = Date()
        self.peakRMS = 0.0
        self.levelBars = Array(repeating: 0.06, count: 24)

        if let obs = configChangeObserver {
            NotificationCenter.default.removeObserver(obs)
        }
        configChangeObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: engine,
            queue: .main
        ) { [weak self] _ in
            self?.onConfigurationChanged?()
        }

        inputNode.installTap(onBus: 0, bufferSize: 1024, format: inputFormat) { [weak self] buffer, _ in
            guard let self = self else { return }
            self.processIncomingBuffer(buffer, targetFormat: targetFormat)
        }

        engine.prepare()
        try engine.start()
        return fileURL
    }

    /// Safely release any stale AVAudioEngine handles across macOS sleep/wake or Bluetooth route switch.
    func resetAfterWakeOrRouteChange() {
        if let obs = configChangeObserver {
            NotificationCenter.default.removeObserver(obs)
            configChangeObserver = nil
        }
        stopCleanupOnly()
    }

    private func processIncomingBuffer(_ buffer: AVAudioPCMBuffer, targetFormat: AVAudioFormat) {
        // Compute live RMS for waveform visualization
        if let channelData = buffer.floatChannelData?[0], buffer.frameLength > 0 {
            let count = Int(buffer.frameLength)
            var sumSq: Float = 0
            for i in 0..<count {
                let s = channelData[i]
                sumSq += s * s
            }
            let rms = sqrt(sumSq / Float(count))
            if rms > peakRMS { peakRMS = rms }
            // Smooth visual curve (log-like boost for natural speech levels)
            let normalized = min(1.0, max(0.06, pow(rms * 9.0, 0.65)))
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.levelBars.removeFirst()
                self.levelBars.append(normalized)
                self.onLevelUpdate?(self.levelBars)
            }
        }

        // Convert to 16kHz mono float32 and write synchronously to local WAV
        writeQueue.async { [weak self] in
            guard let self = self,
                  let converter = self.converter,
                  let audioFile = self.audioFile else { return }

            let ratio = targetFormat.sampleRate / buffer.format.sampleRate
            let outCapacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64
            guard let converted = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: outCapacity) else { return }

            var provided = false
            var error: NSError?
            let status = converter.convert(to: converted, error: &error) { _, outStatus in
                if provided {
                    outStatus.pointee = .noDataNow
                    return nil
                }
                provided = true
                outStatus.pointee = .haveData
                return buffer
            }
            if status != .error, converted.frameLength > 0 {
                try? audioFile.write(from: converted)
            }
        }
    }

    func stopRecording() -> (url: URL, duration: TimeInterval, peakRMS: Float)? {
        guard let url = currentURL else { return nil }
        let duration = Date().timeIntervalSince(startTime ?? Date())
        let peak = peakRMS

        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()

        // Flush pending writes before closing WAV header
        writeQueue.sync {
            self.audioFile = nil
            self.converter = nil
        }

        engine = nil
        currentURL = nil
        startTime = nil
        return (url, duration, peak)
    }

    private func stopCleanupOnly() {
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        writeQueue.sync {
            self.audioFile = nil
            self.converter = nil
        }
        engine = nil
        currentURL = nil
        startTime = nil
    }
}
