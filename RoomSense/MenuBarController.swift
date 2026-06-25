import AppKit

final class MenuBarController: NSObject {
    private let statusItem: NSStatusItem
    private let estimator: TemperatureEstimator
    private var timer: Timer?

    init(estimator: TemperatureEstimator = TemperatureEstimator()) {
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.estimator = estimator
        super.init()
    }

    deinit {
        stop()
        NSStatusBar.system.removeStatusItem(statusItem)
    }

    func start() {
        updateReading()

        let timer = Timer(
            timeInterval: AppSettings.refreshInterval,
            target: self,
            selector: #selector(refreshTimerDidFire),
            userInfo: nil,
            repeats: true
        )
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    @objc private func refreshTimerDidFire() {
        updateReading()
    }

    @objc private func quit() {
        NSApplication.shared.terminate(nil)
    }

    @objc private func calibrate() {
        NSApplication.shared.activate(ignoringOtherApps: true)

        let alert = NSAlert()
        alert.messageText = "Calibrer RoomSense"
        alert.informativeText = "Entre la température réelle de la pièce en °C."
        alert.alertStyle = .informational
        alert.addButton(withTitle: "Enregistrer")
        alert.addButton(withTitle: "Annuler")

        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 180, height: 24))
        input.placeholderString = "ex. 28,5"
        if let calibratedTemperature = AppSettings.calibratedRoomTemperatureCelsius {
            input.stringValue = String(format: "%.1f", calibratedTemperature)
        }
        alert.accessoryView = input

        guard alert.runModal() == .alertFirstButtonReturn else {
            return
        }

        guard let temperature = parseTemperature(input.stringValue), (-20...60).contains(temperature) else {
            showInvalidCalibrationAlert()
            return
        }

        AppSettings.calibratedRoomTemperatureCelsius = temperature
        estimator.resetFilter()
        updateReading()
    }

    @objc private func resetCalibration() {
        AppSettings.calibratedRoomTemperatureCelsius = nil
        estimator.resetFilter()
        updateReading()
    }

    private func updateReading() {
        let reading = estimator.currentReading()

        statusItem.button?.title = menuBarTitle(for: reading)
        statusItem.button?.toolTip = "RoomSense"
        statusItem.menu = makeMenu(for: reading)
    }

    private func menuBarTitle(for reading: TemperatureReading) -> String {
        let prefix = reading.isEstimated ? "~" : ""
        return String(format: "🌡 %@%.1f°C", prefix, reading.valueCelsius)
    }

    private func detailTemperature(for reading: TemperatureReading) -> String {
        let prefix = reading.isEstimated ? "~" : ""
        return String(format: "%@%.1f°C", prefix, reading.valueCelsius)
    }

    private func confidenceLabel(for confidence: Double) -> String {
        switch confidence {
        case ..<0.34:
            return "faible"
        case ..<0.67:
            return "moyenne"
        default:
            return "élevée"
        }
    }

    private func sourceLabel(for reading: TemperatureReading) -> String {
        reading.source == "mock" ? "mock / estimation interne" : reading.source
    }

    private func makeMenu(for reading: TemperatureReading) -> NSMenu {
        let menu = NSMenu()

        menu.addItem(disabledItem("RoomSense"))
        menu.addItem(disabledItem("Température estimée : \(detailTemperature(for: reading))"))
        menu.addItem(disabledItem("Confiance : \(confidenceLabel(for: reading.confidence))"))
        menu.addItem(disabledItem("Source : \(sourceLabel(for: reading))"))
        menu.addItem(disabledItem("Calibration : \(calibrationLabel())"))
        menu.addItem(.separator())

        let calibrateItem = NSMenuItem(title: "Calibrer...", action: #selector(calibrate), keyEquivalent: "")
        calibrateItem.target = self
        menu.addItem(calibrateItem)

        let resetCalibrationItem = NSMenuItem(
            title: "Réinitialiser calibration",
            action: #selector(resetCalibration),
            keyEquivalent: ""
        )
        resetCalibrationItem.target = self
        resetCalibrationItem.isEnabled = AppSettings.hasCalibration
        menu.addItem(resetCalibrationItem)
        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quitter", action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        return menu
    }

    private func disabledItem(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    private func calibrationLabel() -> String {
        guard let temperature = AppSettings.calibratedRoomTemperatureCelsius else {
            return "non définie"
        }

        return String(format: "%.1f°C", temperature)
    }

    private func parseTemperature(_ value: String) -> Double? {
        let trimmedValue = value.trimmingCharacters(in: .whitespacesAndNewlines)

        let formatter = NumberFormatter()
        formatter.locale = .current
        formatter.numberStyle = .decimal

        if let number = formatter.number(from: trimmedValue) {
            return number.doubleValue
        }

        return Double(trimmedValue.replacingOccurrences(of: ",", with: "."))
    }

    private func showInvalidCalibrationAlert() {
        let alert = NSAlert()
        alert.messageText = "Calibration invalide"
        alert.informativeText = "Entre une valeur réaliste entre -20°C et 60°C."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }
}
