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
}
