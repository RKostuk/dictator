import AVFoundation
import AudioToolbox
import CoreAudio
import Foundation

/// Captures one microphone through a HAL audio unit and keeps a 16 kHz mono Float32 copy —
/// the format Parakeet expects.
///
/// AVAudioEngine is not used on purpose: its input node always opens the system default
/// device first, so with Bluetooth headphones it flipped them into the low-quality
/// headset profile and took seconds to start, and after switching it to another
/// device it reported stale formats and failed to start every other time.
final class AudioRecorder {
    /// Called on the audio thread with a 0…1 loudness value for each captured buffer.
    var onLevel: ((Float) -> Void)?
    /// When set, each converted 16 kHz chunk goes here (audio thread) instead of being
    /// kept in memory — long meeting recordings stream straight to disk.
    var onSamples: (([Float]) -> Void)?

    private var unit: AudioUnit?
    private var unitDevice: AudioDeviceID = 0
    private var deviceFormat: AVAudioFormat?
    private var renderBuffer: AVAudioPCMBuffer?
    private var converter: AVAudioConverter?
    private let targetFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!
    private let lock = NSLock()
    private var samples: [Float] = []
    private static let maxFrames: AVAudioFrameCount = 8_192

    deinit { disposeUnit() }

    /// Starts capturing from `device`, or from the system default input when nil.
    func start(device: AudioDeviceID? = nil) throws {
        guard let id = device ?? AudioDevices.defaultInputID() else { throw RecorderError.noInput }

        lock.lock()
        samples.removeAll(keepingCapacity: true)
        lock.unlock()

        if unit == nil || unitDevice != id {
            try makeUnit(for: id)
        }
        if let unit, AudioOutputUnitStart(unit) == noErr { return }

        // The device may have been unplugged and replugged: rebuild once and retry.
        try makeUnit(for: id)
        guard let unit, AudioOutputUnitStart(unit) == noErr else { throw RecorderError.deviceUnavailable }
    }

    /// Stops capture and returns everything recorded since `start()`.
    func stop() -> [Float] {
        if let unit { AudioOutputUnitStop(unit) }
        lock.lock()
        defer { lock.unlock() }
        return samples
    }

    /// A copy of the audio captured so far, for live previews while still recording.
    func snapshot() -> [Float] {
        lock.lock()
        defer { lock.unlock() }
        return samples
    }

    // MARK: Audio unit

    private func makeUnit(for device: AudioDeviceID) throws {
        disposeUnit()

        var description = AudioComponentDescription(
            componentType: kAudioUnitType_Output,
            componentSubType: kAudioUnitSubType_HALOutput,
            componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0, componentFlagsMask: 0)
        guard let component = AudioComponentFindNext(nil, &description) else { throw RecorderError.noInput }
        var created: AudioUnit?
        guard AudioComponentInstanceNew(component, &created) == noErr, let au = created else {
            throw RecorderError.noInput
        }

        func set<T: BitwiseCopyable>(_ property: AudioUnitPropertyID, _ scope: AudioUnitScope, _ element: AudioUnitElement, _ value: T)
            -> OSStatus
        {
            var value = value
            return AudioUnitSetProperty(au, property, scope, element, &value, UInt32(MemoryLayout<T>.size))
        }

        // Input on element 1, no output on element 0.
        var status = set(kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input, 1, UInt32(1))
        status |= set(kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Output, 0, UInt32(0))
        status |= set(kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, device)
        guard status == noErr else {
            AudioComponentInstanceDispose(au)
            throw RecorderError.deviceUnavailable
        }

        // Ask for mono Float32 at the device's own rate; resampling to 16 kHz happens below.
        var hardware = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        AudioUnitGetProperty(au, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 1, &hardware, &size)
        let rate = hardware.mSampleRate > 0 ? hardware.mSampleRate : 48_000
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false)
        else {
            AudioComponentInstanceDispose(au)
            throw RecorderError.noInput
        }
        status = set(kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 1, format.streamDescription.pointee)
        status |= set(kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, UInt32(Self.maxFrames))
        status |= set(
            kAudioOutputUnitProperty_SetInputCallback, kAudioUnitScope_Global, 0,
            AURenderCallbackStruct(inputProc: inputCallback, inputProcRefCon: Unmanaged.passUnretained(self).toOpaque()))
        guard status == noErr, AudioUnitInitialize(au) == noErr else {
            AudioComponentInstanceDispose(au)
            throw RecorderError.deviceUnavailable
        }

        deviceFormat = format
        renderBuffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: Self.maxFrames)
        converter = AVAudioConverter(from: format, to: targetFormat)
        unit = au
        unitDevice = device
    }

    private func disposeUnit() {
        guard let unit else { return }
        AudioOutputUnitStop(unit)
        AudioUnitUninitialize(unit)
        AudioComponentInstanceDispose(unit)
        self.unit = nil
        unitDevice = 0
    }

    /// Pulls `frames` of fresh microphone audio out of the unit (audio thread).
    fileprivate func render(
        flags: UnsafeMutablePointer<AudioUnitRenderActionFlags>, time: UnsafePointer<AudioTimeStamp>,
        bus: UInt32, frames: UInt32
    ) -> OSStatus {
        guard let unit, let buffer = renderBuffer, frames <= buffer.frameCapacity else { return noErr }
        let list = buffer.mutableAudioBufferList
        list.pointee.mBuffers.mDataByteSize = frames * UInt32(MemoryLayout<Float>.size)
        let status = AudioUnitRender(unit, flags, time, bus, frames, list)
        guard status == noErr else { return status }
        buffer.frameLength = frames
        process(buffer)
        return noErr
    }

    private func process(_ buffer: AVAudioPCMBuffer) {
        if let channel = buffer.floatChannelData?[0] {
            let count = Int(buffer.frameLength)
            var sum: Float = 0
            for i in 0..<count { sum += channel[i] * channel[i] }
            let rms = count > 0 ? (sum / Float(count)).squareRoot() : 0
            onLevel?(min(1, (rms * 14).squareRoot()))
        }

        guard let converter else { return }
        let ratio = targetFormat.sampleRate / buffer.format.sampleRate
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
        guard status != .error, let data = output.floatChannelData?[0] else { return }
        let frames = Int(output.frameLength)
        if let onSamples {
            onSamples(Array(UnsafeBufferPointer(start: data, count: frames)))
            return
        }
        lock.lock()
        samples.append(contentsOf: UnsafeBufferPointer(start: data, count: frames))
        lock.unlock()
    }

    enum RecorderError: LocalizedError {
        case noInput
        case deviceUnavailable
        var errorDescription: String? {
            switch self {
            case .noInput: return "Не знайдено мікрофон."
            case .deviceUnavailable: return "Не вдалося ввімкнути вибраний мікрофон."
            }
        }
    }
}

private let inputCallback: AURenderCallback = { refCon, flags, time, bus, frames, _ in
    Unmanaged<AudioRecorder>.fromOpaque(refCon).takeUnretainedValue()
        .render(flags: flags, time: time, bus: bus, frames: frames)
}
