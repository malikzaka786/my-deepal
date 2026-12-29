import DeepalKit
import SwiftUI

/// The overhead car with its four linked actions, and the lock button.
struct VehicleControls: View {
    @Bindable var model: CarModel
    let state: ServiceState
    let confirm: (Confirmation) -> Void
    @Environment(\.dynamicTypeSize) private var size
    @State private var choices: (title: String, actions: [ProtectedAction])?

    private struct Action: Identifiable {
        var id: String
        var title: String
        var symbol: String
        var spoken: String
        var flagged = false
        var perform: () -> Void
    }

    var body: some View {
        VStack(spacing: 14) {
            StatusPair {
                let locked = state.locked
                Label(locked == nil ? "Doors unknown" : (locked == true ? "Doors locked" : "Doors unlocked"),
                      systemImage: locked == false ? "lock.open" : "lock")
                    .font(.headline)
                    .foregroundStyle(locked == false ? Theme.warn : Color.primary)
            } trailing: {
                RefreshStatus(model: model, state: state)
            }
            if size >= .accessibility1 {
                OverheadCar(length: 260)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 12)], spacing: 12) {
                    ForEach(actions) { tile($0, width: nil) }
                }
            } else {
                stage
            }
            OpeningsNotice(state: state, showsUnknown: true)
            WarningsCard(state: state)
            lockButton
        }
        .confirmationDialog("Status unknown. Choose an action.",
                            isPresented: Binding(get: { choices != nil }, set: { if !$0 { choices = nil } }),
                            titleVisibility: .visible) {
            ForEach(choices?.actions ?? []) { action in
                Button(action.title) { model.askControl(action) }
            }
        }
    }

    // MARK: Stage

    private var stage: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let length = h * 0.97, beam = length * OverheadCar.aspect
            let tileWidth: CGFloat = min(88, w * 0.23)
            ZStack {
                OverheadCar(length: length).position(x: w / 2, y: h / 2)
                ForEach(actions) { action in
                    let spot = Self.spots[action.id] ?? (left: true, tile: 0.5, dot: CGPoint(x: 0, y: 0.5))
                    let x = spot.left ? tileWidth / 2 : w - tileWidth / 2
                    Callout(from: CGPoint(x: spot.left ? tileWidth : w - tileWidth, y: h * spot.tile),
                            to: CGPoint(x: w / 2 + beam * spot.dot.x, y: h * spot.dot.y),
                            tint: action.flagged ? Theme.warn : .accentColor)
                    tile(action, width: tileWidth).position(x: x, y: h * spot.tile)
                }
            }
        }
        // Leaves room for the status line and the lock button on short phones.
        .containerRelativeFrame(.vertical) { height, _ in min(430, max(290, height - 190)) }
    }

    /// Tile height and where its line meets the car, as fractions of the stage and the car's width.
    private static let spots: [String: (left: Bool, tile: CGFloat, dot: CGPoint)] = [
        "flash": (true, 0.12, CGPoint(x: -0.36, y: 0.17)),
        "horn": (false, 0.12, CGPoint(x: 0.36, y: 0.17)),
        "windows": (true, 0.47, CGPoint(x: -0.36, y: 0.52)),
        "trunk": (false, 0.77, CGPoint(x: 0.15, y: 0.93)),
    ]

    private func tile(_ action: Action, width: CGFloat?) -> some View {
        let busy = model.isBusy(action.id)
        return Button(action: action.perform) {
            VStack(spacing: 7) {
                Group {
                    if busy { ProgressView() } else { Image(systemName: action.symbol).font(.title2) }
                }
                .frame(height: 28)
                Text(busy ? "Sending…" : action.title)
                    .font(.footnote.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .lineLimit(2).minimumScaleFactor(0.7)
            }
            .foregroundStyle(action.flagged ? Theme.warn : Color.primary)
            .padding(6)
            .frame(width: width)
            .frame(maxWidth: width == nil ? .infinity : nil, minHeight: 88)
            .background(Theme.surface, in: .rect(cornerRadius: 20, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(action.flagged ? Theme.warn.opacity(0.5) : Color.primary.opacity(0.06))
            }
            .shadow(color: .black.opacity(0.1), radius: 9, y: 5)
        }
        .buttonStyle(PressableStyle())
        .disabled(busy)
        .accessibilityLabel(action.spoken)
        .accessibilityValue(busy ? "Sending" : (action.flagged ? "Open" : ""))
    }

    // MARK: Actions

    private var actions: [Action] {
        var list: [Action] = []
        if state.supports(.flashHorn) {
            list.append(Action(id: "flash", title: "Flash lights", symbol: "headlight.high.beam", spoken: "Flash lights") {
                Task { await model.run(.flash) }
            })
            list.append(Action(id: "horn", title: "Horn", symbol: "horn", spoken: "Sound the horn") {
                Task { await model.run(.horn) }
            })
        }
        if state.supports(.windows) {
            if model.usesSecureControls && state.windowsOpen == nil {
                list.append(Action(id: "windows", title: "Windows", symbol: "car.window.left", spoken: "Windows, status unknown") {
                    choices = ("Windows", [.closeWindows, .openWindows])
                })
            } else if state.anyWindowOpen {
                list.append(Action(id: "windows", title: "Close windows", symbol: "car.window.left", spoken: "Close windows", flagged: true) {
                    Task { await model.run(.windows(open: false), key: "windows") }
                })
            } else {
                list.append(Action(id: "windows", title: "Windows", symbol: "car.window.left", spoken: "Open windows") {
                    confirm(Confirmation(title: "Open the windows?", message: "All four windows will open.",
                                         actionTitle: "Open windows", command: .windows(open: true), key: "windows"))
                })
            }
        }
        if state.supports(.trunk) {
            if model.usesSecureControls && state.openings?.trunk == nil {
                list.append(Action(id: "trunk", title: "Trunk", symbol: "suv.side.rear.open", spoken: "Trunk, status unknown") {
                    choices = ("Trunk", [.closeTrunk, .openTrunk])
                })
            } else if state.openings?.trunk == true {
                list.append(Action(id: "trunk", title: "Close trunk", symbol: "suv.side.rear.open", spoken: "Close trunk", flagged: true) {
                    Task { await model.run(.trunk(open: false), key: "trunk") }
                })
            } else {
                list.append(Action(id: "trunk", title: "Trunk", symbol: "suv.side.rear.open", spoken: "Open trunk") {
                    confirm(Confirmation(title: "Open the trunk?", message: "The trunk will open.",
                                         actionTitle: "Open trunk", command: .trunk(open: true), key: "trunk"))
                })
            }
        }
        return list
    }

    @ViewBuilder private var lockButton: some View {
        if state.supports(.lock) {
            let busy = model.isBusy("lock")
            Button {
                switch state.locked {
                case false?: Task { await model.run(.lock(locked: true), key: "lock") }
                case true?:
                    confirm(Confirmation(title: "Unlock the car?", message: "The doors will unlock.",
                                         actionTitle: "Unlock", command: .lock(locked: false), key: "lock"))
                case nil: choices = ("Doors", [.lock, .unlock])
                }
            } label: {
                HStack(spacing: 14) {
                    if busy {
                        ProgressView().tint(.white)
                        Text(state.locked == false ? "Locking…" : "Unlocking…")
                    } else {
                        switch state.locked {
                        case false?: Image(systemName: "lock"); Text("Lock doors")
                        case true?: Image(systemName: "lock.open"); Text("Unlock doors")
                        case nil: Image(systemName: "questionmark.circle"); Text(model.usesSecureControls ? "Lock or unlock" : "Lock status unavailable")
                        }
                    }
                }
            }
            .buttonStyle(WideActionStyle())
            .disabled(busy || (state.locked == nil && !model.usesSecureControls))
        }
    }
}
