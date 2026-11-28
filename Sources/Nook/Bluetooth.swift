import Foundation
import IOBluetooth

struct BTEvent: Equatable {
    var name: String
    var symbol: String
    var connected: Bool
    var battery: Int?       // percent, when the device reports one
    var isAudio: Bool
}

/// Watches Bluetooth devices connecting and disconnecting.
@MainActor
final class BluetoothSource: NSObject {
    var onEvent: ((BTEvent) -> Void)?
    var onLow: ((BTEvent) -> Void)?
    var lowThreshold: () -> Int = { 20 }
    private var warned: Set<String> = []
    private var lowTimer: Timer?
    private var connectNote: IOBluetoothUserNotification?
    private var disconnectNotes: [String: IOBluetoothUserNotification] = [:]
    private var startedAt = Date()

    func start() {
        startedAt = Date()
        connectNote = IOBluetoothDevice.register(forConnectNotifications: self, selector: #selector(connected(_:device:)))
        // devices already connected at launch: watch for their disconnect, but don't announce them
        for d in (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? [] where d.isConnected() { watchDisconnect(d) }
        lowTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkLow() }
        }
    }

    /// Warns once when a connected device's battery drops to the threshold.
    private func checkLow() {
        for d in (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? [] where d.isConnected() {
            guard let addr = d.addressString, let b = Self.battery(d) else { continue }
            if b <= lowThreshold() {
                if !warned.contains(addr) { warned.insert(addr); onLow?(Self.event(d, connected: true)) }
            } else { warned.remove(addr) }
        }
    }

    private func watchDisconnect(_ d: IOBluetoothDevice) {
        guard let addr = d.addressString, disconnectNotes[addr] == nil else { return }
        disconnectNotes[addr] = d.register(forDisconnectNotification: self, selector: #selector(disconnected(_:device:)))
    }

    @objc private func connected(_ n: IOBluetoothUserNotification, device d: IOBluetoothDevice) {
        watchDisconnect(d)
        // the connect notification also fires for already-connected devices right after registering
        guard Date().timeIntervalSince(startedAt) > 2 else { return }
        // battery level arrives a moment after the link comes up
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            self?.onEvent?(Self.event(d, connected: true))
        }
    }

    @objc private func disconnected(_ n: IOBluetoothUserNotification, device d: IOBluetoothDevice) {
        if let addr = d.addressString { disconnectNotes[addr]?.unregister(); disconnectNotes[addr] = nil }
        onEvent?(Self.event(d, connected: false))
    }

    static func event(_ d: IOBluetoothDevice, connected: Bool) -> BTEvent {
        let name = d.name ?? "Bluetooth Device"
        let major = d.deviceClassMajor, minor = d.deviceClassMinor
        let isAudio = major == UInt32(kBluetoothDeviceClassMajorAudio)
        return BTEvent(name: name, symbol: symbol(name: name, major: major, minor: minor),
                       connected: connected, battery: connected ? battery(d) : nil, isAudio: isAudio)
    }

    /// Reads the battery level macOS keeps for Apple and many third-party devices.
    /// These are undocumented properties, so each is checked before use.
    static func battery(_ d: IOBluetoothDevice) -> Int? {
        var vals: [Int] = []
        for key in ["batteryPercentCombined", "batteryPercentSingle", "batteryPercentLeft", "batteryPercentRight"] {
            guard d.responds(to: NSSelectorFromString(key)) else { continue }
            if let v = d.value(forKey: key) as? Int, v > 0, v <= 100 {
                if key == "batteryPercentCombined" || key == "batteryPercentSingle" { return v }
                vals.append(v)
            }
        }
        return vals.min()
    }

    static func symbol(name: String, major: UInt32, minor: UInt32) -> String {
        let n = name.lowercased()
        if n.contains("airpods max") { return "airpodsmax" }
        if n.contains("airpods pro") { return "airpodspro" }
        if n.contains("airpods") { return "airpods" }
        if n.contains("beats") { return "beats.headphones" }
        if n.contains("keyboard") { return "keyboard.fill" }
        if n.contains("mouse") { return "magicmouse.fill" }
        if n.contains("trackpad") { return "rectangle.and.hand.point.up.left.fill" }
        if n.contains("controller") || n.contains("dualsense") || n.contains("xbox") { return "gamecontroller.fill" }
        if n.contains("pencil") { return "applepencil" }
        if n.contains("watch") { return "applewatch" }
        if n.contains("iphone") { return "iphone" }
        if n.contains("ipad") { return "ipad" }
        switch major {
        case UInt32(kBluetoothDeviceClassMajorAudio):
            return n.contains("speaker") || n.contains("boom") || n.contains("jbl") ? "hifispeaker.fill" : "headphones"
        case UInt32(kBluetoothDeviceClassMajorPeripheral):
            if minor & 0x10 != 0 { return "keyboard.fill" }
            if minor & 0x20 != 0 { return "computermouse.fill" }
            return "gamecontroller.fill"
        case UInt32(kBluetoothDeviceClassMajorPhone): return "iphone"
        case UInt32(kBluetoothDeviceClassMajorComputer): return "laptopcomputer"
        default: return "dot.radiowaves.left.and.right"
        }
    }
}
