import Foundation
import Darwin.Mach
import IOKit.ps

final class TemperatureEstimator {
    private let sensorProvider = SystemSensorProvider()
    private let startDate = Date()
    private let phaseOffset = Double.random(in: 0...(2 * Double.pi))
    private var filteredRoomTemperature: Double?
    private var lastReadingDate: Date?

    func currentReading() -> TemperatureReading {
        let now = Date()
        let snapshot = sensorProvider.currentSnapshot()
        let macHeatBias = estimatedMacHeatBias(from: snapshot)
        let ambientProxy = ambientProxyTemperature(at: now, macHeatBias: macHeatBias)
        let rawRoomTemperature = ambientProxy - macHeatBias
        let roomTemperature = smoothedTemperature(rawRoomTemperature, at: now)

        // TODO: Remplacer ambientProxyTemperature par une vraie lecture de capteurs internes Mac.
        // TODO: Ajouter GPU, ventilation et capteurs châssis si disponibles selon le modèle.
        // TODO: Supporter un capteur externe Wi-Fi type ESP32/BME280.
        // TODO: Ajouter une calibration utilisateur pour corriger les écarts de pièce.
        return TemperatureReading(
            valueCelsius: roomTemperature,
            confidence: confidence(from: snapshot),
            source: sourceLabel(),
            isEstimated: true,
            timestamp: now
        )
    }

    func resetFilter() {
        filteredRoomTemperature = nil
        lastReadingDate = nil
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
        let confidence = AppSettings.confidenceBase
            + idleScore * AppSettings.confidenceIdleWeight
            + (AppSettings.hasCalibration ? AppSettings.confidenceCalibrationBonus : 0)
            - chargingPenalty
            - thermalConfidencePenalty(for: snapshot.thermalState)
            - sensorPenalty
            - batteryPenalty

        return clamp(confidence, range: 0.05...0.62)
    }

    private func sourceLabel() -> String {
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
}

final class SystemSensorProvider {
    private var previousCPUTicks: CPUTicks?

    func currentSnapshot() -> HostSensorSnapshot {
        let powerSource = currentPowerSource()

        return HostSensorSnapshot(
            cpuLoad: currentCPULoad(),
            thermalState: ProcessInfo.processInfo.thermalState,
            isOnACPower: powerSource?.isOnACPower ?? false,
            isCharging: powerSource?.isCharging ?? false,
            batteryLevel: powerSource?.batteryLevel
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
                let currentCapacity = description[kIOPSCurrentCapacityKey as String] as? Double,
                let maxCapacity = description[kIOPSMaxCapacityKey as String] as? Double,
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
