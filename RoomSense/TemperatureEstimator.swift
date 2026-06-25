import Foundation
import Darwin.Mach
import IOKit
import IOKit.ps

final class TemperatureEstimator {
    private let sensorProvider = SystemSensorProvider()
    private let startDate = Date()
    private let phaseOffset = Double.random(in: 0...(2 * Double.pi))
    private var filteredRoomTemperature: Double?
    private var lastReadingDate: Date?
    private var previousBatterySample: BatteryThermalSample?
    private var filteredBatterySlopeCelsiusPerSecond: Double?

    func currentReading() -> TemperatureReading {
        let now = Date()
        let snapshot = sensorProvider.currentSnapshot()
        let rawRoomTemperature = rawRoomTemperature(from: snapshot, at: now)
        let roomTemperature = smoothedTemperature(rawRoomTemperature, at: now)

        // TODO: Remplacer ambientProxyTemperature par une vraie lecture de capteurs internes Mac.
        // TODO: Ajouter GPU, ventilation et capteurs châssis si disponibles selon le modèle.
        // TODO: Supporter un capteur externe Wi-Fi type ESP32/BME280.
        // TODO: Ajouter une calibration utilisateur pour corriger les écarts de pièce.
        return TemperatureReading(
            valueCelsius: roomTemperature,
            confidence: confidence(from: snapshot),
            source: sourceLabel(for: snapshot),
            isEstimated: true,
            timestamp: now
        )
    }

    func resetFilter() {
        filteredRoomTemperature = nil
        lastReadingDate = nil
        previousBatterySample = nil
        filteredBatterySlopeCelsiusPerSecond = nil
    }

    private func rawRoomTemperature(from snapshot: HostSensorSnapshot, at date: Date) -> Double {
        if let batteryTemperature = snapshot.batteryTemperatureCelsius {
            let differentialEstimate = ambientTemperatureFromBattery(
                batteryTemperature,
                snapshot: snapshot,
                at: date
            )

            if AppSettings.hasCalibration {
                return differentialEstimate * 0.8 + AppSettings.roomTemperatureBaselineCelsius * 0.2
            }

            return differentialEstimate
        }

        let macHeatBias = estimatedMacHeatBias(from: snapshot)
        let ambientProxy = ambientProxyTemperature(at: date, macHeatBias: macHeatBias)
        return ambientProxy - macHeatBias
    }

    private func ambientTemperatureFromBattery(
        _ batteryTemperature: Double,
        snapshot: HostSensorSnapshot,
        at date: Date
    ) -> Double {
        let slope = batterySlopeCelsiusPerSecond(batteryTemperature, at: date)
        let differentialLead = clamp(
            slope * AppSettings.batteryThermalTimeConstant,
            range: -AppSettings.maxDifferentialCorrectionCelsius...AppSettings.maxDifferentialCorrectionCelsius
        )
        let heatBias = estimatedBatteryHeatBias(from: snapshot)

        // Thermal inverse: T_room ~= T_battery + tau * dT_battery/dt - heat_bias.
        return batteryTemperature + differentialLead - heatBias
    }

    private func batterySlopeCelsiusPerSecond(_ batteryTemperature: Double, at date: Date) -> Double {
        defer {
            previousBatterySample = BatteryThermalSample(
                temperatureCelsius: batteryTemperature,
                timestamp: date
            )
        }

        guard
            let previousBatterySample,
            date > previousBatterySample.timestamp
        else {
            return filteredBatterySlopeCelsiusPerSecond ?? 0
        }

        let elapsed = date.timeIntervalSince(previousBatterySample.timestamp)
        guard elapsed > 0 else {
            return filteredBatterySlopeCelsiusPerSecond ?? 0
        }

        let rawSlope = (batteryTemperature - previousBatterySample.temperatureCelsius) / elapsed
        let smoothedSlope: Double

        if let filteredBatterySlopeCelsiusPerSecond {
            smoothedSlope = filteredBatterySlopeCelsiusPerSecond
                + AppSettings.batterySlopeSmoothingFactor
                * (rawSlope - filteredBatterySlopeCelsiusPerSecond)
        } else {
            smoothedSlope = rawSlope
        }

        filteredBatterySlopeCelsiusPerSecond = smoothedSlope
        return smoothedSlope
    }

    private func ambientProxyTemperature(at date: Date, macHeatBias: Double) -> Double {
        let elapsed = date.timeIntervalSince(startDate)
        let slowWave = sin((elapsed / AppSettings.mockVariationPeriod) * 2 * Double.pi + phaseOffset)
        let smallDrift = sin((elapsed / (AppSettings.mockVariationPeriod * 0.43)) * 2 * Double.pi) * 0.04
        let roomDrift = clamp(
            slowWave * AppSettings.mockVariationRangeCelsius + smallDrift,
            range: -AppSettings.mockVariationRangeCelsius...AppSettings.mockVariationRangeCelsius
        )

        // The proxy acts like a future low-temperature internal/chassis sensor:
        // room temperature plus part of the Mac's own heat, then corrected below.
        return AppSettings.roomTemperatureBaselineCelsius
            + roomDrift
            + macHeatBias * AppSettings.proxyHeatLeakFactor
    }

    private func estimatedMacHeatBias(from snapshot: HostSensorSnapshot) -> Double {
        let cpuLoad = snapshot.cpuLoad ?? AppSettings.assumedCPULoadWhenUnavailable
        let cpuBias = cpuLoad * AppSettings.cpuHeatBiasAtFullLoadCelsius
        let acBias = snapshot.isOnACPower ? AppSettings.acPowerHeatBiasCelsius : 0
        let chargingBias = snapshot.isCharging ? AppSettings.chargingHeatBiasCelsius : 0
        let thermalBias = thermalHeatBias(for: snapshot.thermalState)

        return cpuBias + acBias + chargingBias + thermalBias
    }

    private func estimatedBatteryHeatBias(from snapshot: HostSensorSnapshot) -> Double {
        let cpuLoad = snapshot.cpuLoad ?? AppSettings.assumedCPULoadWhenUnavailable
        let cpuBias = cpuLoad * AppSettings.batteryCPUHeatBiasAtFullLoadCelsius
        let acBias = snapshot.isOnACPower ? AppSettings.batteryACPowerHeatBiasCelsius : 0
        let chargingBias = snapshot.isCharging ? AppSettings.batteryChargingHeatBiasCelsius : 0
        let directBatteryPowerBias = min((snapshot.batteryPowerWatts ?? 0) * 0.18, 1.2)

        return cpuBias
            + acBias
            + chargingBias
            + directBatteryPowerBias
            + thermalBatteryHeatBias(for: snapshot.thermalState)
    }

    private func smoothedTemperature(_ rawTemperature: Double, at date: Date) -> Double {
        guard let previous = filteredRoomTemperature, let lastReadingDate else {
            filteredRoomTemperature = rawTemperature
            lastReadingDate = date
            return rawTemperature
        }

        let elapsed = max(0, date.timeIntervalSince(lastReadingDate))
        let alpha = 1 - exp(-elapsed / AppSettings.smoothingTimeConstant)
        let smoothed = previous + alpha * (rawTemperature - previous)
        filteredRoomTemperature = smoothed
        self.lastReadingDate = date
        return smoothed
    }

    private func confidence(from snapshot: HostSensorSnapshot) -> Double {
        let cpuLoad = snapshot.cpuLoad ?? AppSettings.assumedCPULoadWhenUnavailable
        let idleScore = 1 - clamp(cpuLoad, range: 0...1)
        let chargingPenalty = snapshot.isCharging ? 0.08 : 0
        let sensorPenalty = snapshot.cpuLoad == nil ? 0.08 : 0
        let batteryPenalty = snapshot.batteryLevel == nil ? 0.02 : 0
        let batteryTemperatureBonus = snapshot.batteryTemperatureCelsius == nil
            ? 0
            : AppSettings.confidenceBatterySensorBonus
        let differentialPenalty = batteryDifferentialConfidencePenalty()
        let confidence = AppSettings.confidenceBase
            + idleScore * AppSettings.confidenceIdleWeight
            + (AppSettings.hasCalibration ? AppSettings.confidenceCalibrationBonus : 0)
            + batteryTemperatureBonus
            - chargingPenalty
            - thermalConfidencePenalty(for: snapshot.thermalState)
            - sensorPenalty
            - batteryPenalty
            - differentialPenalty

        return clamp(confidence, range: 0.05...0.78)
    }

    private func sourceLabel(for snapshot: HostSensorSnapshot) -> String {
        if let batteryTemperature = snapshot.batteryTemperatureCelsius {
            let batteryLabel = String(format: "batterie %.1f°C + différentiel", batteryTemperature)

            if AppSettings.hasCalibration {
                return "calibration utilisateur + \(batteryLabel)"
            }

            return batteryLabel
        }

        if AppSettings.hasCalibration {
            return "calibration utilisateur + modèle thermique Mac"
        }

        return "non calibré / base mock 23°C"
    }

    private func thermalHeatBias(for state: ProcessInfo.ThermalState) -> Double {
        switch state {
        case .nominal:
            return 0
        case .fair:
            return 0.25
        case .serious:
            return 0.7
        case .critical:
            return 1.2
        @unknown default:
            return 0.5
        }
    }

    private func thermalBatteryHeatBias(for state: ProcessInfo.ThermalState) -> Double {
        switch state {
        case .nominal:
            return 0
        case .fair:
            return 0.35
        case .serious:
            return 0.9
        case .critical:
            return 1.6
        @unknown default:
            return 0.55
        }
    }

    private func thermalConfidencePenalty(for state: ProcessInfo.ThermalState) -> Double {
        switch state {
        case .nominal:
            return 0
        case .fair:
            return 0.08
        case .serious:
            return 0.18
        case .critical:
            return 0.3
        @unknown default:
            return 0.12
        }
    }

    private func batteryDifferentialConfidencePenalty() -> Double {
        let differentialLead = abs(
            (filteredBatterySlopeCelsiusPerSecond ?? 0) * AppSettings.batteryThermalTimeConstant
        )
        let normalizedLead = clamp(
            differentialLead / AppSettings.maxDifferentialCorrectionCelsius,
            range: 0...1
        )

        return normalizedLead * 0.08
    }

    private func clamp(_ value: Double, range: ClosedRange<Double>) -> Double {
        min(max(value, range.lowerBound), range.upperBound)
    }
}

struct HostSensorSnapshot {
    let cpuLoad: Double?
    let thermalState: ProcessInfo.ThermalState
    let isOnACPower: Bool
    let isCharging: Bool
    let batteryLevel: Double?
    let batteryTemperatureCelsius: Double?
    let batteryPowerWatts: Double?
}

private struct BatteryThermalSample {
    let temperatureCelsius: Double
    let timestamp: Date
}

final class SystemSensorProvider {
    private var previousCPUTicks: CPUTicks?

    func currentSnapshot() -> HostSensorSnapshot {
        let powerSource = currentPowerSource()
        let batterySensor = currentBatterySensor()

        return HostSensorSnapshot(
            cpuLoad: currentCPULoad(),
            thermalState: ProcessInfo.processInfo.thermalState,
            isOnACPower: powerSource?.isOnACPower ?? false,
            isCharging: powerSource?.isCharging ?? false,
            batteryLevel: powerSource?.batteryLevel,
            batteryTemperatureCelsius: batterySensor?.temperatureCelsius,
            batteryPowerWatts: batterySensor?.powerWatts
        )
    }

    private func currentCPULoad() -> Double? {
        var cpuInfo = host_cpu_load_info()
        var count = mach_msg_type_number_t(
            MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size
        )

        let result = withUnsafeMutablePointer(to: &cpuInfo) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { reboundPointer in
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, reboundPointer, &count)
            }
        }

        guard result == KERN_SUCCESS else {
            return nil
        }

        let currentTicks = CPUTicks(cpuInfo: cpuInfo)
        defer {
            previousCPUTicks = currentTicks
        }

        guard let previousCPUTicks else {
            return currentTicks.load
        }

        return currentTicks.load(comparedTo: previousCPUTicks)
    }

    private func currentPowerSource() -> PowerSourceSnapshot? {
        guard
            let powerSourcesInfo = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
            let powerSources = IOPSCopyPowerSourcesList(powerSourcesInfo)?.takeRetainedValue() as? [CFTypeRef]
        else {
            return nil
        }

        var isOnACPower = false
        var isCharging = false
        var batteryLevel: Double?

        for powerSource in powerSources {
            guard
                let description = IOPSGetPowerSourceDescription(powerSourcesInfo, powerSource)?
                    .takeUnretainedValue() as? [String: Any]
            else {
                continue
            }

            if let powerState = description[kIOPSPowerSourceStateKey as String] as? String {
                isOnACPower = isOnACPower || powerState == kIOPSACPowerValue
            }

            if let charging = description[kIOPSIsChargingKey as String] as? Bool {
                isCharging = isCharging || charging
            }

            if
                let currentCapacity = numberValue(description[kIOPSCurrentCapacityKey as String]),
                let maxCapacity = numberValue(description[kIOPSMaxCapacityKey as String]),
                maxCapacity > 0
            {
                batteryLevel = currentCapacity / maxCapacity
            }
        }

        return PowerSourceSnapshot(
            isOnACPower: isOnACPower,
            isCharging: isCharging,
            batteryLevel: batteryLevel
        )
    }

    private func currentBatterySensor() -> BatterySensorSnapshot? {
        let service = IOServiceGetMatchingService(
            kIOMainPortDefault,
            IOServiceMatching("AppleSmartBattery")
        )

        guard service != IO_OBJECT_NULL else {
            return nil
        }

        defer {
            IOObjectRelease(service)
        }

        let rawTemperature = registryNumber("Temperature", service: service)
            ?? registryNumber("VirtualTemperature", service: service)
        let temperatureCelsius = rawTemperature.map(normalizedBatteryTemperature)
        let voltageMillivolts = registryNumber("Voltage", service: service)
            ?? registryNumber("AppleRawBatteryVoltage", service: service)
        let amperageMilliamps = registryNumber("Amperage", service: service)
            ?? registryNumber("InstantAmperage", service: service)

        let powerWatts: Double?
        if let voltageMillivolts, let amperageMilliamps {
            powerWatts = abs(voltageMillivolts * amperageMilliamps) / 1_000_000
        } else {
            powerWatts = nil
        }

        guard temperatureCelsius != nil || powerWatts != nil else {
            return nil
        }

        return BatterySensorSnapshot(
            temperatureCelsius: temperatureCelsius,
            powerWatts: powerWatts
        )
    }

    private func registryNumber(_ key: String, service: io_registry_entry_t) -> Double? {
        guard
            let value = IORegistryEntryCreateCFProperty(
                service,
                key as CFString,
                kCFAllocatorDefault,
                0
            )?.takeRetainedValue()
        else {
            return nil
        }

        return numberValue(value)
    }

    private func normalizedBatteryTemperature(_ rawValue: Double) -> Double {
        if rawValue > 2_000 {
            return rawValue / 100
        }

        if rawValue > 200 {
            return rawValue / 10
        }

        return rawValue
    }

    private func numberValue(_ value: Any?) -> Double? {
        if let number = value as? NSNumber {
            return number.doubleValue
        }

        if let double = value as? Double {
            return double
        }

        if let int = value as? Int {
            return Double(int)
        }

        return nil
    }
}

private struct CPUTicks {
    let user: UInt64
    let system: UInt64
    let idle: UInt64
    let nice: UInt64

    init(cpuInfo: host_cpu_load_info) {
        self.user = UInt64(cpuInfo.cpu_ticks.0)
        self.system = UInt64(cpuInfo.cpu_ticks.1)
        self.idle = UInt64(cpuInfo.cpu_ticks.2)
        self.nice = UInt64(cpuInfo.cpu_ticks.3)
    }

    var load: Double {
        load(activeTicks: user + system + nice, totalTicks: total)
    }

    func load(comparedTo previous: CPUTicks) -> Double {
        let activeDelta = (user - previous.user)
            + (system - previous.system)
            + (nice - previous.nice)
        let totalDelta = total - previous.total

        return load(activeTicks: activeDelta, totalTicks: totalDelta)
    }

    private var total: UInt64 {
        user + system + idle + nice
    }

    private func load(activeTicks: UInt64, totalTicks: UInt64) -> Double {
        guard totalTicks > 0 else {
            return 0
        }

        return Double(activeTicks) / Double(totalTicks)
    }
}

private struct PowerSourceSnapshot {
    let isOnACPower: Bool
    let isCharging: Bool
    let batteryLevel: Double?
}

private struct BatterySensorSnapshot {
    let temperatureCelsius: Double?
    let powerWatts: Double?
}
