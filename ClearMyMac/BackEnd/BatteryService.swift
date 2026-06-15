// BatteryService.swift
// Читає батарею MacBook і всі підключені пристрої через:
//   1. IOPowerSources API  — для MacBook internal battery
//   2. IORegistry Bluetooth plane — для AirPods, Magic Mouse, Keyboard etc.
//      (AirPods НЕ з'являються в IOPowerSources — тільки в IORegistry)

import Foundation
import IOKit
import IOKit.ps

// MARK: - DeviceBatteryInfo
struct DeviceBatteryInfo: Identifiable, Sendable {
    let id = UUID()
    let name: String
    let type: DeviceType
    let currentPercent: Int
    let isCharging: Bool
    let isPresent: Bool
    let isPluggedIn: Bool

    // MacBook-specific
    let designCapacityMAh: Int?
    let maxCapacityMAh: Int?
    let currentCapacityMAh: Int?
    let cycleCount: Int?
    let temperature: Double?
    let voltage: Double?
    let amperage: Int?
    let timeToEmpty: Int?
    let timeToFull: Int?
    let condition: String?

    // AirPods — три окремі рівні
    var airPodsLeft: Int?
    var airPodsRight: Int?
    var airPodsCase: Int?

    var healthPercent: Double? {
        guard let design = designCapacityMAh, design > 0,
              let max = maxCapacityMAh else { return nil }
        return min(100.0, Double(max) / Double(design) * 100.0)
    }

    var healthCondition: BatteryCondition {
        if let cond = condition {
            if cond.contains("Replace")  { return .replaceNow }
            if cond.contains("Service")  { return .serviceRecommended }
            if cond.contains("Normal") || cond.contains("Good") { return .normal }
        }
        guard let h = healthPercent else { return .unknown }
        switch h {
        case 80...:    return .normal
        case 60..<80:  return .serviceRecommended
        default:       return .replaceNow
        }
    }
}

enum DeviceType: String, Sendable {
    case macBook       = "MacBook"
    case airPods       = "AirPods"
    case magicMouse    = "Magic Mouse"
    case magicKeyboard = "Magic Keyboard"
    case magicTrackpad = "Magic Trackpad"
    case appleWatch    = "Apple Watch"
    case iPhone        = "iPhone"
    case iPad          = "iPad"
    case other         = "Bluetooth Device"

    var icon: String {
        switch self {
        case .macBook:       return "laptopcomputer"
        case .airPods:       return "airpods"
        case .magicMouse:    return "computermouse"
        case .magicKeyboard: return "keyboard"
        case .magicTrackpad: return "trackpad"
        case .appleWatch:    return "applewatch"
        case .iPhone:        return "iphone"
        case .iPad:          return "ipad"
        case .other:         return "battery.75percent"
        }
    }
}

enum BatteryCondition: String, Sendable {
    case normal             = "Normal"
    case serviceRecommended = "Service Recommended"
    case replaceNow         = "Replace Now"
    case unknown            = "Unknown"
}

// MARK: - BatteryService
final class BatteryService: @unchecked Sendable {

    // MARK: - MacBook Internal Battery
    func macBookBattery() -> DeviceBatteryInfo? {
        return macBookViaIOPS() ?? macBookViaIORegistry()
    }

    // Method 1: IOPowerSources (найнадійніший)
    private func macBookViaIOPS() -> DeviceBatteryInfo? {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources  = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef]
        else { return nil }

        for source in sources {
            guard let desc = IOPSGetPowerSourceDescription(snapshot, source)?
                .takeUnretainedValue() as? [String: Any],
                  desc[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  desc[kIOPSIsPresentKey] as? Bool == true
            else { continue }

            let current = desc[kIOPSCurrentCapacityKey] as? Int ?? 0
            let max_    = desc[kIOPSMaxCapacityKey] as? Int ?? 100
            let percent = max_ > 0 ? min(100, current * 100 / max_) : current
            let charging = desc[kIOPSIsChargingKey] as? Bool ?? false
            let plugged  = desc["ExternalConnected"] as? Bool ?? charging

            // Збагачуємо з IORegistry
            let reg = ioRegistryProps()

            let designCap  = reg?["DesignCapacity"] as? Int
            let maxCap     = reg?["AppleRawMaxCapacity"] as? Int ?? reg?["MaxCapacity"] as? Int ?? max_
            let currentCap = reg?["AppleRawCurrentCapacity"] as? Int ?? reg?["CurrentCapacity"] as? Int ?? current
            let cycles     = reg?["CycleCount"] as? Int
            let voltage    = (reg?["Voltage"] as? Int).map { Double($0) / 1000.0 }
            let amperage   = reg?["Amperage"] as? Int
            let tempRaw    = reg?["Temperature"] as? Int
            let temp       = tempRaw.map { Double($0) / 100.0 }
            let tte        = reg?["TimeToEmpty"] as? Int
            let ttf        = reg?["TimeToFull"] as? Int
            let condition  = reg?["BatteryHealthCondition"] as? String
                          ?? reg?["BatteryHealth"] as? String

            return DeviceBatteryInfo(
                name: "MacBook Battery",
                type: .macBook,
                currentPercent: percent,
                isCharging: charging,
                isPresent: true,
                isPluggedIn: plugged,
                designCapacityMAh: designCap,
                maxCapacityMAh: maxCap,
                currentCapacityMAh: currentCap,
                cycleCount: cycles,
                temperature: temp,
                voltage: voltage,
                amperage: amperage,
                timeToEmpty: validTime(tte),
                timeToFull: validTime(ttf),
                condition: condition
            )
        }
        return nil
    }

    // Method 2: Direct IORegistry fallback
    private func macBookViaIORegistry() -> DeviceBatteryInfo? {
        guard let props = ioRegistryProps() else { return nil }

        let designCap  = props["DesignCapacity"] as? Int
        let maxCap     = props["AppleRawMaxCapacity"] as? Int ?? props["MaxCapacity"] as? Int ?? 100
        let currentCap = props["AppleRawCurrentCapacity"] as? Int ?? props["CurrentCapacity"] as? Int ?? 0
        let cycles     = props["CycleCount"] as? Int ?? 0
        let charging   = props["IsCharging"] as? Bool ?? false
        let plugged    = props["ExternalConnected"] as? Bool ?? false
        let temp       = (props["Temperature"] as? Int).map { Double($0) / 100.0 }
        let voltage    = (props["Voltage"] as? Int).map { Double($0) / 1000.0 }
        let amperage   = props["Amperage"] as? Int
        let condition  = props["BatteryHealthCondition"] as? String ?? props["BatteryHealth"] as? String
        let percent    = designCap != nil ? min(100, currentCap * 100 / max(1, maxCap)) : 0

        return DeviceBatteryInfo(
            name: "MacBook Battery",
            type: .macBook,
            currentPercent: percent,
            isCharging: charging,
            isPresent: true,
            isPluggedIn: plugged,
            designCapacityMAh: designCap,
            maxCapacityMAh: maxCap,
            currentCapacityMAh: currentCap,
            cycleCount: cycles,
            temperature: temp,
            voltage: voltage,
            amperage: amperage,
            timeToEmpty: validTime(props["TimeToEmpty"] as? Int),
            timeToFull: validTime(props["TimeToFull"] as? Int),
            condition: condition
        )
    }

    private func ioRegistryProps() -> [String: Any]? {
        for serviceName in ["AppleSmartBattery", "IOPMPowerSource", "AppleARMPMUCharger"] {
            let service = IOServiceGetMatchingService(
                kIOMainPortDefault, IOServiceMatching(serviceName)
            )
            guard service != IO_OBJECT_NULL else { continue }
            defer { IOObjectRelease(service) }

            var props: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(service, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                  let dict = props?.takeRetainedValue() as? [String: Any],
                  dict["CycleCount"] != nil || dict["DesignCapacity"] != nil
            else { continue }
            return dict
        }
        return nil
    }

    // MARK: - Connected Devices (AirPods, Magic Mouse, etc.)
    //
    // AirPods НЕ з'являються в IOPowerSources.
    // Вони живуть в IORegistry під Bluetooth plane як BluetoothDevice
    // з property "BatteryPercent" або "BatteryPercentCase" / "BatteryPercentLeft" / "BatteryPercentRight".
    //
    // Також перевіряємо IOPowerSources для інших BT пристроїв (Magic Mouse/Keyboard).
    func connectedDevices() -> [DeviceBatteryInfo] {
        var devices: [DeviceBatteryInfo] = []
        var seenNames = Set<String>()

        // Source 1: IORegistry Bluetooth plane (AirPods та інші BT пристрої)
        let btDevices = bluetoothDevicesFromIORegistry()
        for d in btDevices {
            if !seenNames.contains(d.name) {
                seenNames.insert(d.name)
                devices.append(d)
            }
        }

        // Source 2: IOPowerSources external (Magic Mouse, Keyboard у деяких версіях macOS)
        let psDevices = externalDevicesFromIOPS()
        for d in psDevices {
            if !seenNames.contains(d.name) {
                seenNames.insert(d.name)
                devices.append(d)
            }
        }

        return devices
    }

    // MARK: IORegistry Bluetooth plane
    // AirPods реєструються тут з properties:
    //   "BatteryPercent"      — загальний (або лівий)
    //   "BatteryPercentCase"  — кейс
    //   "BatteryPercentRight" — праве вухо
    //   "BatteryPercentLeft"  — ліве вухо
    private func bluetoothDevicesFromIORegistry() -> [DeviceBatteryInfo] {
        var result: [DeviceBatteryInfo] = []

        // Ітеруємо всі Bluetooth пристрої через IORegistry
        var iterator = io_iterator_t()
        let matchDict = IOServiceMatching("IOBluetoothDevice") as CFMutableDictionary

        guard IOServiceGetMatchingServices(kIOMainPortDefault, matchDict, &iterator) == KERN_SUCCESS
        else { return [] }
        defer { IOObjectRelease(iterator) }

        var service = IOIteratorNext(iterator)
        while service != IO_OBJECT_NULL {
            defer { IOObjectRelease(service); service = IOIteratorNext(iterator) }

            var props: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(service, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                  let dict = props?.takeRetainedValue() as? [String: Any]
            else { continue }

            // Пристрій повинен бути підключений і мати батарею
            let isConnected = dict["Connected"] as? Bool ?? false
            guard isConnected else { continue }

            let name = dict["Name"] as? String
                    ?? dict["ProductName"] as? String
                    ?? "Unknown BT Device"

            // Шукаємо будь-який battery property
            let batteryMain  = dict["BatteryPercent"] as? Int
                            ?? dict["BatteryPercentSingle"] as? Int
            let batteryLeft  = dict["BatteryPercentLeft"] as? Int
            let batteryRight = dict["BatteryPercentRight"] as? Int
            let batteryCase  = dict["BatteryPercentCase"] as? Int

            // Якщо взагалі немає батарейних properties — пропускаємо
            guard batteryMain != nil || batteryLeft != nil ||
                  batteryRight != nil || batteryCase != nil
            else { continue }

            let deviceType = detectDeviceType(from: name, dict: dict)

            // AirPods — показуємо як один запис з трьома рівнями
            if deviceType == .airPods,
               batteryLeft != nil || batteryRight != nil || batteryCase != nil {

                // Середній відсоток вух як "основний"
                let ears = [batteryLeft, batteryRight].compactMap { $0 }
                let avgEars = ears.isEmpty ? (batteryMain ?? 0) : ears.reduce(0, +) / ears.count

                result.append(DeviceBatteryInfo(
                    name: name,
                    type: .airPods,
                    currentPercent: avgEars,
                    isCharging: false,
                    isPresent: true,
                    isPluggedIn: false,
                    designCapacityMAh: nil,
                    maxCapacityMAh: nil,
                    currentCapacityMAh: nil,
                    cycleCount: nil,
                    temperature: nil,
                    voltage: nil,
                    amperage: nil,
                    timeToEmpty: nil,
                    timeToFull: nil,
                    condition: nil,
                    // AirPods extra
                    airPodsLeft: batteryLeft,
                    airPodsRight: batteryRight,
                    airPodsCase: batteryCase
                ))
            } else {
                // Інший BT пристрій
                let percent = batteryMain ?? 0
                result.append(DeviceBatteryInfo(
                    name: name,
                    type: deviceType,
                    currentPercent: percent,
                    isCharging: false,
                    isPresent: true,
                    isPluggedIn: false,
                    designCapacityMAh: nil,
                    maxCapacityMAh: nil,
                    currentCapacityMAh: nil,
                    cycleCount: nil,
                    temperature: nil,
                    voltage: nil,
                    amperage: nil,
                    timeToEmpty: nil,
                    timeToFull: nil,
                    condition: nil,
                    airPodsLeft: nil,
                    airPodsRight: nil,
                    airPodsCase: nil
                ))
            }
        }

        return result
    }

    // MARK: IOPowerSources external
    private func externalDevicesFromIOPS() -> [DeviceBatteryInfo] {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources  = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef]
        else { return [] }

        var devices: [DeviceBatteryInfo] = []
        for source in sources {
            guard let desc = IOPSGetPowerSourceDescription(snapshot, source)?
                .takeUnretainedValue() as? [String: Any],
                  desc[kIOPSTypeKey] as? String != kIOPSInternalBatteryType
            else { continue }

            let isPresent = desc[kIOPSIsPresentKey] as? Bool ?? true
            guard isPresent else { continue }

            let name     = desc[kIOPSNameKey] as? String ?? "Unknown"
            let current  = desc[kIOPSCurrentCapacityKey] as? Int ?? 0
            let max_     = desc[kIOPSMaxCapacityKey] as? Int ?? 100
            let percent  = max_ > 0 ? min(100, current * 100 / max_) : current
            let charging = desc[kIOPSIsChargingKey] as? Bool ?? false

            devices.append(DeviceBatteryInfo(
                name: name,
                type: detectDeviceType(from: name, dict: desc),
                currentPercent: percent,
                isCharging: charging,
                isPresent: true,
                isPluggedIn: charging,
                designCapacityMAh: nil, maxCapacityMAh: nil,
                currentCapacityMAh: nil, cycleCount: nil,
                temperature: nil, voltage: nil, amperage: nil,
                timeToEmpty: nil, timeToFull: nil, condition: nil,
                airPodsLeft: nil, airPodsRight: nil, airPodsCase: nil
            ))
        }
        return devices
    }

    // MARK: - All devices
    func allDevices() -> [DeviceBatteryInfo] {
        var result: [DeviceBatteryInfo] = []
        if let mac = macBookBattery() { result.append(mac) }
        result.append(contentsOf: connectedDevices())
        return result
    }

    // MARK: - Helpers
    private func validTime(_ t: Int?) -> Int? {
        guard let t, t > 0, t != 65535 else { return nil }
        return t
    }

    private func detectDeviceType(from name: String, dict: [String: Any]) -> DeviceType {
        let lower = name.lowercased()
        if lower.contains("airpods") || lower.contains("air pods") { return .airPods }
        if lower.contains("magic mouse")                            { return .magicMouse }
        if lower.contains("magic keyboard")                        { return .magicKeyboard }
        if lower.contains("trackpad")                              { return .magicTrackpad }
        if lower.contains("apple watch")                           { return .appleWatch }
        if lower.contains("iphone")                                { return .iPhone }
        if lower.contains("ipad")                                  { return .iPad }
        return .other
    }
}
