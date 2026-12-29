# iPhone redesign

A redesign of the iPhone app, built on **Android beta 6 / iOS build 16** (`v1.0.0-beta.6`). Use it as a design reference. It is not ready to merge: later releases changed most of the same screens.

- See every change: `git diff v1.0.0-beta.6...ios-redesign -- ios`
- Colours, spacing and rules: [DESIGN.md](../../DESIGN.md)
- All screenshots use sample data.

## Where to start

1. `Views/Theme.swift` and the colour sets in `Assets.xcassets`: the palette, card sizes and the text tabs.
2. `Views/Chrome.swift`: the page header, the pinned row under it and the floating tab bar. Every main page uses its `RootScreen`.
3. Then take pages one at a time from the table below.

This version replaces the Compact, Milky and Studio themes on iPhone with one design in light and dark.

## Screens

File names are in `ios/MyDeepal/Views` unless a folder is given.

### Home

`HomeView.swift`, `CarOverview.swift`, `StatusCards.swift`

<img src="home-light.jpg" width="240" alt="Home, light"> <img src="home-dark.jpg" width="240" alt="Home, dark">

### Home, tire pressures (tap the car)

`CarOverview.swift` (`TireStage`)

<img src="tires-light.jpg" width="240" alt="Home, tire pressures (tap the car), light"> <img src="tires-dark.jpg" width="240" alt="Home, tire pressures (tap the car), dark">

### Controls: Vehicle

`ControlsView.swift`, `ActionsRow.swift`

<img src="controls-light.jpg" width="240" alt="Controls: Vehicle, light"> <img src="controls-dark.jpg" width="240" alt="Controls: Vehicle, dark">

### Control PIN popup

`ControlSheet.swift`, `App/ControlKey.swift`

<img src="code-popup-light.jpg" width="240" alt="Control PIN popup, light"> <img src="code-popup-dark.jpg" width="240" alt="Control PIN popup, dark">

### Controls: Climate

`ClimateCard.swift`, `Artwork.swift`

<img src="climate-light.jpg" width="240" alt="Controls: Climate, light"> <img src="climate-dark.jpg" width="240" alt="Controls: Climate, dark">

### Controls: Seats

`SeatsCard.swift`, `App/SeatControl.swift`

<img src="seats-light.jpg" width="240" alt="Controls: Seats, light"> <img src="seats-dark.jpg" width="240" alt="Controls: Seats, dark">

### Energy: Overview

`EnergyView.swift`

<img src="energy-light.jpg" width="240" alt="Energy: Overview, light"> <img src="energy-dark.jpg" width="240" alt="Energy: Overview, dark">

### Energy: Drives

`EnergyView.swift`

<img src="drives-light.jpg" width="240" alt="Energy: Drives, light"> <img src="drives-dark.jpg" width="240" alt="Energy: Drives, dark">

### Energy: Charging

`EnergyView.swift`

<img src="energy-charging-light.jpg" width="240" alt="Energy: Charging, light"> <img src="energy-charging-dark.jpg" width="240" alt="Energy: Charging, dark">

### Charging page

`ChargingView.swift`

<img src="charging-light.jpg" width="240" alt="Charging page, light"> <img src="charging-dark.jpg" width="240" alt="Charging page, dark">

### Health: Overview

`HealthView.swift`, `OilChangePanel.swift`

<img src="health-light.jpg" width="240" alt="Health: Overview, light"> <img src="health-dark.jpg" width="240" alt="Health: Overview, dark">

### Health: Diagnostics

`DiagnosticsView.swift`

<img src="diagnostics-light.jpg" width="240" alt="Health: Diagnostics, light"> <img src="diagnostics-dark.jpg" width="240" alt="Health: Diagnostics, dark">

### Settings

`SettingsView.swift`, `SettingsPages.swift`

<img src="settings-light.jpg" width="240" alt="Settings, light"> <img src="settings-dark.jpg" width="240" alt="Settings, dark">

## Run it with sample data

Add `-fixture` to the launch arguments, with `-fixtureTab controls`, `energy`, `health` or `diagnostics`, and `-fixturePage climate`, `seats`, `drives` or `charging`. No commands reach a car in this mode.

## Known issues

- **Seat heating and ventilation did nothing on the owner's S05.** The cause is unknown. One untested idea is that the car ignores seat requests while climate is off. Take the look of this page, not its behaviour.
- **Door sides need the service change.** On right-hand-drive cars the picture places the front doors from `vehicle.driveSide`, added in `service/src`. That change is not deployed on the hosted service. Without it the driver is drawn on the left.
- **Front windows are not checked.** Which reported front window belongs to which side is unconfirmed on right-hand-drive cars.
- **The PIN popup** was checked with sample data only, not with an expired code from the real service. Face ID may ask twice the first time.
- **Oil change** counts to the next 5,000 km milestone. The app has no service record.
- **Short pages** still scroll by the height of their title.

## Tests

126 DeepalKit tests and 101 service tests pass. The app screens were checked in the iOS 26.1 simulator.

## Artwork

- `CabinRHD` and `CabinSeats` were supplied by the redesign's author.
- The silver car pictures come from `ha-deepal-alternative` and `homey-deepal` (MIT). See the [LICENSE](../../LICENSE).
