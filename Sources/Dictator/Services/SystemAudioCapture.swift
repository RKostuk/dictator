import AVFoundation
import AudioToolbox
import CoreAudio
import Foundation

/// Captures everything the Mac plays (the other side of a call) through a Core Audio
/// process tap, and hands it out as 16 kHz mono Float32 chunks.
///
/// Process taps need macOS 14.2+ and the "System Audio Recording" permission
/// (`NSAudioCaptureUsageDescription`); macOS asks the first time a tap starts.
/// Unlike ScreenCaptureKit this does not need the Screen Recording permission.
@available(macOS 14.2, *)
final class SystemAudioCapture {
    /// Called on a private audio queue with each converted chunk.
    var onSamples: (([Float]) -> Void)?

    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private var tapFormat: AVAudioFormat?
    private var converter: AVAudioConverter?
    private let queue = DispatchQueue(label: "app.dictator.slovo.system-audio", qos: .userInitiated)
    private let targetFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!

    deinit { stop() }

    private var startCalledAt = Date()
    private var awaitingFirstBuffer = false

    func start() throws {
        stop()
        startCalledAt = Date()
        awaitingFirstBuffer = true

        // A global tap of every process, left audible: it only listens.
        let description = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
        description.uuid = UUID()
        description.name = "Слово — мітинг"
        description.isPrivate = true
        description.muteBehavior = .unmuted

        var tap = AudioObjectID(kAudioObjectUnknown)
        var status = AudioHardwareCreateProcessTap(description, &tap)
        guard status == noErr else { throw CaptureError.tap(status) }
        tapID = tap

        var streamDescription = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioTapPropertyFormat, mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        status = AudioObjectGetPropertyData(tap, &address, 0, nil, &size, &streamDescription)
        guard status == noErr, let format = AVAudioFormat(streamDescription: &streamDescription) else {
            stop()
            throw CaptureError.tap(status)
        }
        tapFormat = format
        converter = AVAudioConverter(from: format, to: targetFormat)
        converter?.downmix = true

        // The tap is read through a private aggregate device clocked by the output device.
        guard let outputUID = Self.defaultOutputUID() else {
            stop()
            throw CaptureError.noOutput
        }
        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Слово — мітинг",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
            kAudioAggregateDeviceTapListKey: [
                [
                    kAudioSubTapDriftCompensationKey: true,
                    kAudioSubTapUIDKey: description.uuid.uuidString,
                ]
            ],
        ]
        var device = AudioObjectID(kAudioObjectUnknown)
        status = AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &device)
        guard status == noErr else {
            stop()
            throw CaptureError.aggregate(status)
        }
        aggregateID = device

        status = AudioDeviceCreateIOProcIDWithBlock(&procID, device, queue) { [weak self] _, input, _, _, _ in
            self?.process(input)
        }
        guard status == noErr else {
            stop()
            throw CaptureError.aggregate(status)
        }
        status = AudioDeviceStart(device, procID)
        guard status == noErr else {
            stop()
            throw CaptureError.aggregate(status)
        }
        DiagnosticLog.write("system start call=\(Int(Date().timeIntervalSince(startCalledAt) * 1000))ms")
    }

    func stop() {
        if aggregateID != kAudioObjectUnknown {
            if let procID {
                AudioDeviceStop(aggregateID, procID)
                AudioDeviceDestroyIOProcID(aggregateID, procID)
            }
            AudioHardwareDestroyAggregateDevice(aggregateID)
        }
        procID = nil
        aggregateID = AudioObjectID(kAudioObjectUnknown)
        if tapID != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tapID)
        }
        tapID = AudioObjectID(kAudioObjectUnknown)
        converter = nil
        tapFormat = nil
    }

    private func process(_ input: UnsafePointer<AudioBufferList>) {
        guard let format = tapFormat, let converter,
            let buffer = AVAudioPCMBuffer(pcmFormat: format, bufferListNoCopy: input, deallocator: nil),
            buffer.frameLength > 0
        else { return }
        if awaitingFirstBuffer {
            awaitingFirstBuffer = false
            DiagnosticLog.write("system first buffer after \(Int(Date().timeIntervalSince(startCalledAt) * 1000))ms")
        }

        let ratio = targetFormat.sampleRate / format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio + 64)
        guard let output = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: capacity) else { return }
        var consumed = false
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, inputStatus in
            if consumed {
                inputStatus.pointee = .noDataNow
                return nil
            }
            consumed = true
            inputStatus.pointee = .haveData
            return buffer
        }
        guard status != .error, let data = output.floatChannelData?[0], output.frameLength > 0 else { return }
        onSamples?(Array(UnsafeBufferPointer(start: data, count: Int(output.frameLength))))
    }

    private static func defaultOutputUID() -> String? {
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultSystemOutputDevice, mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        guard
            AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
                == noErr
        else { return nil }

        var uid: Unmanaged<CFString>?
        size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        address.mSelector = kAudioDevicePropertyDeviceUID
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &uid) == noErr, let uid else { return nil }
        return uid.takeRetainedValue() as String
    }

    enum CaptureError: LocalizedError {
        case tap(OSStatus)
        case aggregate(OSStatus)
        case noOutput

        var errorDescription: String? {
            switch self {
            case .tap(let status): return tr("Не вдалося підключитися до звуку системи (\(status)).", "Couldn't connect to system audio (\(status)).")
            case .aggregate(let status): return tr("Не вдалося почати запис звуку системи (\(status)).", "Couldn't start recording system audio (\(status)).")
            case .noOutput: return tr("Не знайдено пристрій виводу звуку.", "No audio output device found.")
            }
        }
    }
}
