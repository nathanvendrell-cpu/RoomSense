import Foundation

enum AppSettings {
    static let refreshInterval: TimeInterval = 5

    static let mockBaseTemperatureCelsius = 23.0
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
    static let confidenceCalibrationBonus = 0.0
}
