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

- the MacBook battery temperature sensor when available,
- a differential thermal model based on the battery temperature slope,
- a user calibration when available,
- a fallback mock ambient baseline around 23°C when not calibrated,
- CPU load,
- macOS thermal state,
- power source and charging state,
- exponential smoothing to avoid abrupt jumps.

The main estimate uses the battery as a slow thermal mass:

```text
T_room ~= T_battery + tau * dT_battery/dt - heat_bias
```

This means RoomSense can react when the Mac is warming up or cooling down toward the surrounding air. The estimate is still approximate because internal Mac heat and airflow affect the battery sensor.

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
