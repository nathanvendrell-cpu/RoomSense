import Foundation

enum AppSettings {
    private static let calibratedRoomTemperatureKey = "calibratedRoomTemperatureCelsius"

    static let refreshInterval: TimeInterval = 5

    static let fallbackRoomTemperatureCelsius = 23.0
    static let mockVariationRangeCelsius = 0.3
    static let mockVariationPeriod: TimeInterval = 90

    static let smoothingTimeConstant: TimeInterval = 75
    static let assumedCPULoadWhenUnavailable = 0.15

    static let cpuHeatBiasAtFullLoadCelsius = 1.2
    static let acPowerHeatBiasCelsius = 0.1
    static let chargingHeatBiasCelsius = 0.35
    static let proxyHeatLeakFactor = 0.85

    static let confidenceBase = 0.2
    static let confidenceIdleWeight = 0.14
    static let confidenceCalibrationBonus = 0.18
    static let confidenceBatterySensorBonus = 0.26

    static let batteryThermalTimeConstant: TimeInterval = 900
    static let batterySlopeSmoothingFactor = 0.28
    static let maxDifferentialCorrectionCelsius = 8.0

    static let batteryCPUHeatBiasAtFullLoadCelsius = 1.1
    static let batteryACPowerHeatBiasCelsius = 0.25
    static let batteryChargingHeatBiasCelsius = 1.3

    static var calibratedRoomTemperatureCelsius: Double? {
        get {
            guard UserDefaults.standard.object(forKey: calibratedRoomTemperatureKey) != nil else {
                return nil
            }

            return UserDefaults.standard.double(forKey: calibratedRoomTemperatureKey)
        }
        set {
            if let newValue {
                UserDefaults.standard.set(newValue, forKey: calibratedRoomTemperatureKey)
            } else {
                UserDefaults.standard.removeObject(forKey: calibratedRoomTemperatureKey)
            }
        }
    }

    static var roomTemperatureBaselineCelsius: Double {
        calibratedRoomTemperatureCelsius ?? fallbackRoomTemperatureCelsius
    }

    static var hasCalibration: Bool {
        calibratedRoomTemperatureCelsius != nil
    }
}
