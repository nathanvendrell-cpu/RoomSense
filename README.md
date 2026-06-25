# RoomSense

RoomSense is a small native macOS menu bar app built with Swift and SwiftUI.

It displays an estimated room temperature in the macOS menu bar:

```text
🌡 ~23.1°C
```

The `~` symbol is intentional: the value is estimated, not measured directly by a room thermometer.

## Current V0

- Menu bar only app, no main window.
- Uses `NSStatusItem` for the menu bar display.
- Refreshes every 5 seconds.
- Shows a compact menu with temperature, confidence, source, and quit action.
- Does not appear in the Dock through `LSUIElement`.
- Uses a mock room baseline plus a first thermal correction model.
- Lets the user calibrate the current room temperature from the menu.

## Estimation Model

macOS does not expose a stable public API for direct room temperature. RoomSense currently estimates room temperature by combining:

- a user calibration when available,
- a fallback mock ambient baseline around 23°C when not calibrated,
- CPU load,
- macOS thermal state,
- power source and charging state,
- exponential smoothing to avoid abrupt jumps.

Without calibration or an external sensor, the app cannot know the absolute room temperature. The Mac sensors are only useful for adjusting an estimate, not for discovering the real ambient temperature from scratch.

The architecture is prepared for future sources:

- internal Mac sensors,
- thermal model improvements,
- external Wi-Fi sensors such as ESP32/BME280,
- user calibration.

## Project Structure

- `RoomSenseApp.swift`: SwiftUI app entry point and app delegate.
- `MenuBarController.swift`: menu bar item, menu, refresh timer, quit action.
- `TemperatureEstimator.swift`: room temperature estimation model.
- `TemperatureReading.swift`: reading data model.
- `AppSettings.swift`: refresh interval and estimation constants.

## Build

Open `RoomSense.xcodeproj` in Xcode and run the `RoomSense` target.

The app is designed to stay in the menu bar and not open a main window.
