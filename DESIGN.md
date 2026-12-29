# My Deepal — iOS Design System

Native SwiftUI design system for the **My Deepal** iPhone app (`ios/MyDeepal/`) and its WidgetKit / ActivityKit extensions (`ios/MyDeepalWidgets/`).

## Visual Direction

- **Adaptive Automotive Utility:** Cool mineral daylight palette in Light Mode and obsidian-graphite night palette in Dark Mode, following iPhone appearance (`Match iPhone`) by default with explicit `Light` and `Dark` overrides in Settings.
- **One theme:** petrol teal for actions and active indicators, pale ice panels, thin dividers, a silver-white background. Orange means warnings or heat. Blue means cooling or ventilation.
- **Four tabs** are Home, Controls, Energy and Health. Every root screen uses `RootScreen`: title on the left, bell and gear on the right, text subtabs with a teal underline, and a floating tab bar in the PureApps store and Radar glass (blur under a 50% tint, solid with Reduce Transparency) with a grey pill that slides to the selected tab. Content scrolls under it. Only Home shows the vehicle name. Pushed pages and sheets keep the native iOS 26 navigation bar.
- On every main screen the title, bell and gear scroll away, and the row below them (subtabs, or range on Home) stays pinned on a glass bar.
- **Home** shows range and reading age on one row, the silver S05, electric and fuel levels, the last drive and recent alerts. Lock status is a badge on the front door (teal closed, amber open, grey when unknown). Either level turns red on its last two of six bars (33% or less) unless the car is charging. While the car is charging, the electric row changes to a solid fill with three arrows that travel to the current level; Reduce Motion holds them there. Both states use the same columns and row height. Tapping the car turns it to an overhead view with each pressure beside its wheel, in psi. Battery used in the last drive shows percent; a tap swaps it to kWh, or asks for the battery size when none is saved. Commands stay in Controls. A new low-pressure alarm opens the tire view once.
- **Controls** links its actions to the overhead car. Climate airflow appears only while a fresh report says climate is running. **Seats** has four seat buttons on the cabin artwork and a timer that turns both seats off. A tap cycles high, medium, low, off, and one seat never heats and ventilates together. The screen shows what was asked for until the car confirms it, then the report. Seat controls bind to the seat, never to the side of the drawing.
- **Energy** keeps one date for Overview, Drives and Charging. Missing capacities, rates or readings show a dash or a setup action, never a made-up number.
- **Charging** (pushed from Home, Energy and Settings) keeps live charging and the schedule separate: each has its own status, and neither is inferred from the other. A saved schedule is read-only until Edit schedule. Never offer to save weekdays unless the service reports `chargeScheduleDays`. Vehicle update times align right on every screen.
- **Settings** is one short list with current values. Every topic has its own page, and all of them use the drawn page header.
- **Health** opens on the odometer and the next oil change on a 5,000 km schedule, then the two newest alerts. Without a service record it counts to the next milestone and never claims a service was done or missed. At 200 km left the phone gives one reminder per milestone, as a notification and in the alerts. Alerts are grouped by local day, one card per day. Tire pressure lives on Home. Diagnostics holds the Bluetooth readings. Lead Diagnostics with live OBD charge and optional estimated kWh. Mute and date the last reading when offline. Keep the on-demand S05 scan separate, with its own timestamp and dashes for missing data.
- **Large text:** rows stack through `ViewThatFits` or at `.xxLarge`. The linked car stage becomes a grid at accessibility sizes.

## Color Tokens (`Assets.xcassets` + `Theme.swift`)

| Token | Light | Dark | Role |
|---|---|---|---|
| `Ground` | `#F7F8FD` | `#090C10` | App canvas & grouped form background |
| `GroundTop` | `#E9EDF8` | `#0E1319` | Header and top of the background |
| `Ice` | `#E2F2F4` | `#10262B` | Summary panels |
| `Mint` | `#55C9B0` | `#2F8F80` | Energy added by charging |
| `SelectedOff` | `#007C80` | `#177E7E` | Selected Off segment behind white text |
| `Surface` | `#FFFFFF` | `#131820` | Primary cards, action tiles, form rows |
| `Well` | `#ECEFF4` | `#1C232F` | Recessed control pills, steppers, preset buttons |
| `Muted` | `#4B566B` | `#98A5B8` | Secondary labels & metadata  |
| `AccentColor` | `#007C80` | `#3AD6CE` | Deepal glacial teal (primary interactive accent, active climate) |
| `Charging` | `#15804E` | `#34D37B` | Active EV charging & success indicators |
| `Heat` | `#D45B12` | `#FF8C3B` | Cabin heat preset & active seat heating |
| `Cool` | `#1570D6` | `#52A6FF` | Cabin cool preset & active seat ventilation |
| `Warn` | `#BC4F05` | `#FFA54C` | Unlocked doors, open windows/trunk, low battery/fuel, warning lights |
| `Alarm` | `#C4221C` | `#FF6B63` | Low tire pressure alarm, urgent alerts, errors |

## Surface & Radius System

- **Cards (`Theme.cardRadius = 20pt`):** Continuous rounded corners, `Theme.surface` fill, `0.6pt` (`primary @ 6.5%`) border in Light Mode / `0.8pt` (`white @ 8.5%`) machined hairline in Dark Mode, subtle elevation shadow. Optional semantic `borderTint` for active/alert states.
- **Vehicle actions** are white tiles linked to the car by teal lines. An open window or trunk turns its tile and line to `Theme.warn`.
- **Inner Controls (`Theme.controlRadius = 13pt` / `.capsule`):** Preset buttons and the Off, 1, 2, 3 seat level pickers.

## Typography & Hierarchy

- **Font:** System SF Pro with Dynamic Type text styles (`.largeTitle`, `.headline`, `.subheadline`, `.footnote`, `.caption`, `.caption2`).
- **Numeric Telemetry:** `.monospacedDigit()` on every percentage, range, amperage, duration, temperature, tire pressure, and timestamp.
- **Touch Targets & Motion:** ≥44×44pt interactive targets on every button/control; honors `@Environment(\.accessibilityReduceMotion)` on press animations, fan rotation, and toast transitions.

## Iconography & Asset Provenance

- **Silver car (`VehicleArtwork`, on Home, Charging, Diagnostics and Sign-in):** the layered silver S05 in `Assets.xcassets/S05` comes from `ha-deepal-alternative`, revision `f448ea27244fb0bef7cd0237924a47d263639302`, under MIT; the notice ships in `Resources/S05-LICENSE.txt`. The panels share one canvas and are stacked far doors, trunk, body, hood, near doors and windows, so it shows open parts. Front doors arrive as driver and passenger, so the picture places them by `vehicle.driveSide`, with the driver on the left when it is unknown. A tap shows the pressures in psi (`TireStage`).
- **Vehicle top view (`CarTop.imageset/car-top.png`):** `OverheadCar` on Controls and in the tire view. It comes from `homey-deepal` by `hrkvalvik` (built on `ha-deepal-alternative` by `Sunek0`, MIT licence, credited in Settings → About). Stored nose left, `OverheadCar` turns and mirrors it, so the nose points up and the wheel is on the right.
- **Cabin and seat (`Artwork.swift`):** `CabinRHD` (Climate) and `CabinSeats` (Seats) are supplied by the project owner. `CabinSpace` in `SeatsCard.swift` maps the cabin's pixels to the screen for the image, the glow and the buttons. Heat has pale waves rising over the amber dots, an addition to the supplied design. Airflow, heat and ventilation are drawn live on top in the artwork's own coordinates, so replacing an image means updating those points.
- **Icons:** 100% native Apple SF Symbols (`lock.fill`, `lock.open.fill`, `car.window.left`, `suv.side.rear.open.fill`, `headlight.high.beam.fill`, `horn.blast.fill`, `fan.fill`, `flame.fill`, `snowflake`, `carseat.left.and.heat.waves.fill`, `carseat.left.fan.fill`, `carseat.right.and.heat.waves.fill`, `carseat.right.fan.fill`, `steeringwheel.and.heat.waves`, `bolt.fill`, `fuelpump.fill`).
