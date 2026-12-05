import CoreAudio
import Foundation

nonisolated enum InputDevice {
    static var current: AudioObjectID? {
        let device: AudioObjectID? = value(of: kAudioHardwarePropertyDefaultInputDevice, on: AudioObjectID(kAudioObjectSystemObject))
        return device == kAudioObjectUnknown ? nil : device
    }

    static var isBluetooth: Bool {
        guard let device = current,
              let transport: UInt32 = value(of: kAudioDevicePropertyTransportType, on: device) else { return false }
        return transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE
    }

    static var othersArePlaying: Bool {
        let system = AudioObjectID(kAudioObjectSystemObject)
        let ownPID = ProcessInfo.processInfo.processIdentifier
        return list(of: kAudioHardwarePropertyProcessObjectList, on: system).contains { process in
            let pid: pid_t? = value(of: kAudioProcessPropertyPID, on: process)
            let running: UInt32? = value(of: kAudioProcessPropertyIsRunningOutput, on: process)
            return pid != ownPID && (running ?? 0) != 0
        }
    }

    static func watch(_ changed: @escaping @Sendable () -> Void) -> Watch {
        Watch(selector: kAudioHardwarePropertyDefaultInputDevice, changed)
    }

    final class Watch: @unchecked Sendable {
        private var address: AudioObjectPropertyAddress
        private let block: AudioObjectPropertyListenerBlock

        fileprivate init(selector: AudioObjectPropertySelector, _ changed: @escaping @Sendable () -> Void) {
            address = InputDevice.address(selector)
            block = { _, _ in changed() }
            AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, block)
        }

        deinit {
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, block)
        }
    }

    // MARK: Core Audio

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    private static func value<T>(of selector: AudioObjectPropertySelector, on object: AudioObjectID) -> T? {
        var address = address(selector)
        var size = UInt32(MemoryLayout<T>.size)
        let pointer = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<T>.alignment)
        defer { pointer.deallocate() }
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, pointer) == noErr else { return nil }
        return pointer.load(as: T.self)
    }

    private static func list(of selector: AudioObjectPropertySelector, on object: AudioObjectID) -> [AudioObjectID] {
        var address = address(selector)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var objects = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &objects) == noErr else { return [] }
        return objects
    }
}
