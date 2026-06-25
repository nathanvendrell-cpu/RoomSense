import Foundation

struct TemperatureReading {
    let valueCelsius: Double
    let confidence: Double
    let source: String
    let isEstimated: Bool
    let timestamp: Date
}
