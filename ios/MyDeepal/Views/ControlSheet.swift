import DeepalKit
import LocalAuthentication
import SwiftUI

/// One approval of a protected action: the code when it is needed, then the request, then the car's own report.
@MainActor @Observable
final class ControlRequest {
    enum Step: Equatable {
        case checking, code, ready, verifying, verified, sending, watching
        case done(String), failed(String)
    }

    let action: ProtectedAction
    private(set) var step = Step.checking
    /// Why the last code was not taken.
    private(set) var codeIssue: String?
    /// The car's last report after the request, when it does not match yet.
    private(set) var reading: ProtectedAction.Observation?
    @ObservationIgnored private let model: CarModel
    @ObservationIgnored private var approval: (config: ServiceConfig, key: ControlKey.Handle)?
    @ObservationIgnored private var ticket: APIClient.ControlChallenge?
    @ObservationIgnored private var active = true
    @ObservationIgnored private var submitted = false
    /// The code was checked in this popup, so asking for it again would not help.
    @ObservationIgnored private var codeChecked = false

    init(model: CarModel, action: ProtectedAction) {
        (self.model, self.action) = (model, action)
    }

    /// Once the request has left, only the car knows. Until then closing the popup sends nothing.
    var canClose: Bool { step != .sending }
    var hasEnded: Bool {
        switch step {
        case .done, .failed: true
        default: false
        }
    }

    func close() { active = false }

    /// Leaving the app ends an approval that has not been sent.
    func leaveApp() -> Bool {
        guard !submitted else { return false }
        active = false
        return true
    }

    private var isCurrent: Bool { active && !Task.isCancelled && approval?.config == AppEnvironment.store.config }

    // MARK: Steps

    func start() async {
        #if DEBUG
        if AppEnvironment.isFixtureMode { return await startSample() }
        #endif
        guard let config = AppEnvironment.store.config, config.baseURL == ServiceConfig.communityURL else {
            step = .failed("Sign in again to use vehicle controls.")
            return
        }
        do {
            let key = try ControlKey.prepare(config: config, reset: action == .setup)
            approval = (config, key)
            let ticket = try await APIClient(config: config).challenge(for: action, publicKey: key.publicKey)
            guard isCurrent else { return }
            self.ticket = ticket
            step = ticket.needsPin ? .code : .ready
        } catch { step = .failed(explanation(error)) }
    }

    /// Checks the code on its own first, so a wrong one never reaches the car, then goes on to the action.
    func submit(code: String) async {
        guard step == .code else { return }
        codeIssue = nil
        step = .verifying
        #if DEBUG
        if AppEnvironment.isFixtureMode { return await submitSample(code: code) }
        #endif
        guard let approval, isCurrent else { step = .failed("Sign-in changed. Close this and try again."); return }
        let api = APIClient(config: approval.config)
        // One look approves this one action: checking the code and sending the request. It ends with this call.
        let context = LAContext()
        defer { context.invalidate() }
        do {
            let safeCode = try ProtectedAction.encrypt(code)
            try await ControlKey.authenticate(action, context: context)
            guard isCurrent else { return }
            let check = try await api.challenge(for: .setup, publicKey: approval.key.publicKey)
            let proof = try approval.key.signature(
                ProtectedAction.setup.input(challenge: check.challenge, publicKey: approval.key.publicKey, safeCode: safeCode), context: context)
            guard isCurrent else { return }
            let reply = try await api.confirmControl(check, signature: proof, safeCode: safeCode)
            guard isCurrent else { return }
            guard reply.ok && reply.isDone else { throw APIError.service(message: "Couldn’t check your code. Nothing was sent to your car.") }
            try ControlKey.commit(approval.key, config: approval.config)
        } catch {
            guard active else { return }
            if case .rejected("pin_required", _)? = error as? APIError {
                codeIssue = "That code wasn’t accepted. Too many tries can lock it."
                step = .code
            } else if error is CancellationError || error is LAError {
                codeIssue = "Face ID or Touch ID didn’t finish. Enter your code again."
                step = .code
            } else { step = .failed(explanation(error)) }
            return
        }
        codeChecked = true
        step = .verified
        try? await Task.sleep(for: .seconds(1))
        guard isCurrent else { return }
        if action == .setup { step = .done("Vehicle controls are ready."); return }
        do {
            let next = try await api.challenge(for: action, publicKey: approval.key.publicKey)
            guard isCurrent else { return }
            guard !next.needsPin else { throw APIError.rejected(code: "unavailable", message: nil) }
            ticket = next
        } catch { step = .failed(explanation(error)); return }
        await send(context)
    }

    /// The code is still valid from an earlier time, so one tap and a look are enough.
    func approve() async {
        guard step == .ready else { return }
        step = .verifying
        #if DEBUG
        if AppEnvironment.isFixtureMode { return await sendSample() }
        #endif
        let context = LAContext()
        defer { context.invalidate() }
        do { try await ControlKey.authenticate(action, context: context) } catch {
            guard active else { return }
            if error is CancellationError || error is LAError { step = .ready } else { step = .failed(explanation(error)) }
            return
        }
        await send(context)
    }

    private func send(_ context: LAContext) async {
        guard let approval, let ticket, isCurrent else {
            if active { step = .failed("Sign-in changed. Close this and try again.") }
            return
        }
        do {
            let proof = try approval.key.signature(
                action.input(challenge: ticket.challenge, publicKey: approval.key.publicKey, safeCode: ""), context: context)
            step = .sending
            submitted = true
            if action == .lock || action == .unlock { model.forgetLock() }
            _ = try await APIClient(config: approval.config).confirmControl(ticket, signature: proof, safeCode: "")
        } catch {
            // Changan can end a saved code before its 7 days. It was refused unsent, so ask as on the first time and carry on.
            if case .rejected("pin_required", _)? = error as? APIError, !codeChecked {
                submitted = false
                if active { step = .code }
                return
            }
            // A refusal before the car was asked ends here. After a lost reply only the car's report can tell.
            var refused = !submitted
            if let error = error as? APIError {
                switch error {
                case .unauthorized: refused = true
                case let .rejected(code, _) where code != "failed": refused = true
                default: break
                }
            }
            if refused { step = .failed(explanation(error)); return }
        }
        await watch()
    }

    /// Reads saved reports until one from after the request matches. It never repeats the request.
    private func watch() async {
        step = .watching
        for delay in [0, 4, 4, 6, 8, 10, 12, 15] where ticket?.requestId != nil {
            try? await Task.sleep(for: .seconds(delay))
            guard isCurrent, step == .watching else { return }
            await model.load()
            noteReport()
            guard step == .watching else { return }
        }
        guard isCurrent else { return }
        step = .failed("Your car hasn’t confirmed this. Check it before trying again.")
    }

    var report: ProtectedAction.Observation? {
        guard approval?.config == AppEnvironment.store.config else { return nil }
        return action.observation(in: model.state, requestId: ticket?.requestId)
    }

    func noteReport() {
        guard step == .watching, let report else { return }
        reading = report
        if report.matches { step = .done(report.message) }
    }

    private func explanation(_ error: Error) -> String {
        if let e = error as? APIError {
            switch e {
            case let .rejected(code, _):
                switch code {
                case "pin_required": return "Your code was accepted, but the request was still refused. Sign out in Settings, sign in again, then retry."
                case "rate_limited": return "Too many tries. Wait at least 15 minutes and check your code in the official app."
                case "expired": return "This took too long. Close it and try again."
                case "not_signed_in": return "Sign in again to use vehicle controls."
                case "busy": return "Your car is still busy with another request. Try again in a moment."
                case "unsupported": return "Your car does not support this."
                case "invalid_request", "unavailable": return "Your code couldn’t be checked. Close this and try again."
                default: break
                }
            case .unauthorized: return "Sign in again to use vehicle controls."
            case let .service(message) where !submitted: return message ?? "Check your connection and try again."
            default: break
            }
        }
        if submitted { return "Your car hasn’t confirmed this. Check it before trying again." }
        return "This didn’t work, and nothing was sent to your car. If your Face ID or Touch ID changed, set up the code again in Settings, Vehicle access."
    }

    // MARK: Samples

    #if DEBUG
    /// -fixtureControl saved (no code needed), expired (saved, then refused), silent (the car never confirms). The code 000000 is wrong.
    private var sample: String? {
        let args = ProcessInfo.processInfo.arguments
        return args.firstIndex(of: "-fixtureControl").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
    }

    private func startSample() async {
        try? await Task.sleep(for: .seconds(0.6))
        step = sample == "saved" || sample == "expired" ? .ready : .code
    }

    private func submitSample(code: String) async {
        try? await Task.sleep(for: .seconds(1.5))
        guard active else { return }
        if code == "000000" {
            codeIssue = "That code wasn’t accepted. Too many tries can lock it."
            step = .code
            return
        }
        codeChecked = true
        step = .verified
        try? await Task.sleep(for: .seconds(1))
        guard active else { return }
        if action == .setup { step = .done("Vehicle controls are ready.") } else { await sendSample() }
    }

    private func sendSample() async {
        step = .sending
        submitted = true
        try? await Task.sleep(for: .seconds(1.5))
        if sample == "expired" && !codeChecked { submitted = false; step = .code; return }
        step = .watching
        try? await Task.sleep(for: .seconds(1.5))
        guard active else { return }
        if sample == "silent" { step = .failed("Your car hasn’t confirmed this. Check it before trying again."); return }
        if let command = action.command { await model.run(command, quiet: true) }
        step = .done("Sample car updated.")
    }
    #endif
}

/// The popup over the page: code, verified, action, result. Shown without the system's slide, so it fades by itself.
struct ControlDialog: View {
    let action: ProtectedAction
    @State private var request: ControlRequest
    @State private var code = ""
    @State private var shown = false
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase

    init(model: CarModel, action: ProtectedAction) {
        self.action = action
        _request = State(initialValue: ControlRequest(model: model, action: action))
    }

    private var caution: String {
        switch action {
        case .setup: "This checks your code. Nothing is sent to your car."
        case .unlock: "Anyone nearby will be able to open the doors."
        case .lock: "Make sure everyone has left the car."
        case .closeWindows, .openWindows: "All windows will move. Make sure they’re clear."
        case .closeTrunk, .openTrunk: "Make sure the area around the trunk is clear."
        }
    }

    var body: some View {
        GeometryReader { geo in
            // Scrolls only when large text and the keyboard leave too little room.
            ScrollView {
                card.frame(maxWidth: .infinity, minHeight: geo.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(Color(red: 20 / 255, green: 37 / 255, blue: 52 / 255).opacity(0.4).ignoresSafeArea())
        .opacity(shown ? 1 : 0)
        .onAppear { withAnimation(.easeOut(duration: 0.18)) { shown = true } }
        .task { await request.start() }
        .onChange(of: request.step) { _, step in stepChanged(step) }
        .onChange(of: request.report) { request.noteReport() }
        .onChange(of: phase) { _, value in
            if value == .background, request.leaveApp() { code = ""; withoutAnimation { dismiss() } }
        }
        .onDisappear { request.close(); code = "" }
        .sensoryFeedback(trigger: request.step) { _, step in
            switch step {
            case .verified, .done: .success
            case .failed: .error
            case .code where request.codeIssue != nil: .error
            default: nil
            }
        }
        .appAppearance()
    }

    private var card: some View {
        VStack(spacing: 0) {
            Text(action.title).font(.title2.bold()).tracking(-0.5).accessibilityAddTraits(.isHeader)
            content.padding(.top, 8)
            if !isDone {
                Button(request.hasEnded || request.step == .watching ? "Close" : "Cancel") { close() }
                    .buttonStyle(.plain).font(.callout.weight(.semibold)).foregroundStyle(Color.accentColor)
                    .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
                    .padding(.top, 10)
                    .disabled(!request.canClose).opacity(request.canClose ? 1 : 0) // Keeps its place, so the popup holds still.
            }
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 20).padding(.top, 24).padding(.bottom, 14)
        .frame(maxWidth: 360)
        .background(Theme.surface, in: .rect(cornerRadius: 22, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Color.primary.opacity(0.1)) }
        .padding(20)
        .animation(.easeOut(duration: 0.18), value: request.step)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { if request.canClose { close() } }
    }

    private var isDone: Bool { if case .done = request.step { true } else { false } }

    @ViewBuilder private var content: some View {
        switch request.step {
        case .checking: progress("One moment…")
        case .code:
            VStack(spacing: 14) {
                Text(caution).font(.subheadline).foregroundStyle(Theme.muted)
                CodeBoxes(code: $code, focused: $focused) { digits in Task { await request.submit(code: digits) } }
                if let issue = request.codeIssue {
                    Text(issue).font(.footnote.weight(.semibold)).foregroundStyle(Theme.alarm)
                } else {
                    Text("Enter the 6-digit control PIN from the official app.").font(.footnote).foregroundStyle(Theme.muted)
                }
            }
        case .ready:
            VStack(spacing: 16) {
                Text(caution).font(.subheadline).foregroundStyle(Theme.muted)
                Button(action.title) { Task { await request.approve() } }.buttonStyle(WideActionStyle())
            }
        case .verifying: progress("Verifying…")
        case .verified: result("checkmark.circle.fill", "Code verified", .accentColor)
        case .sending: progress("Sending to your car…")
        case .watching: progress(request.reading.map { $0.message + " Still checking…" } ?? "Waiting for your car to confirm…")
        case .done(let text): result("checkmark.circle.fill", text, .accentColor).padding(.bottom, 10)
        case .failed(let text): result("exclamationmark.circle.fill", text, Theme.alarm)
        }
    }

    private func progress(_ text: String) -> some View {
        VStack(spacing: 14) {
            ProgressView().controlSize(.large).frame(height: 44)
            Text(text).font(.subheadline).foregroundStyle(Theme.muted)
        }
        .padding(.top, 8)
        .accessibilityElement(children: .combine)
    }

    private func result(_ symbol: String, _ text: String, _ tint: Color) -> some View {
        VStack(spacing: 14) {
            Image(systemName: symbol).font(.system(size: 44)).foregroundStyle(tint).frame(height: 44).accessibilityHidden(true)
            Text(text).font(.subheadline.weight(.semibold))
        }
        .padding(.top, 8)
        .accessibilityElement(children: .combine)
    }

    private func stepChanged(_ step: ControlRequest.Step) {
        code = ""
        focused = step == .code
        switch step {
        case .verified: AccessibilityNotification.Announcement("Code verified").post()
        case .failed(let text): AccessibilityNotification.Announcement(text).post()
        case .done(let text):
            AccessibilityNotification.Announcement(text).post()
            Task {
                try? await Task.sleep(for: .seconds(1.6))
                close()
            }
        default: break
        }
    }

    private func close() {
        request.close()
        focused = false
        withAnimation(.easeOut(duration: 0.18)) { shown = false } completion: { withoutAnimation { dismiss() } }
    }

    /// Six boxes over one hidden field. The sixth digit sends the code.
    private struct CodeBoxes: View {
        @Binding var code: String
        var focused: FocusState<Bool>.Binding
        let submit: (String) -> Void

        /// Acts in the setter: `onChange` can miss the last digit when all six arrive at once.
        private var typed: Binding<String> {
            Binding { code } set: { new in
                let digits = String(new.filter { $0.isASCII && $0.isNumber }.prefix(6))
                guard digits != code else { return }
                code = digits
                if digits.count == 6 { submit(digits) }
            }
        }

        var body: some View {
            HStack(spacing: 8) {
                ForEach(0..<6, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.well)
                        .overlay {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(focused.wrappedValue && i == code.count ? Color.accentColor : Color.primary.opacity(0.1),
                                              lineWidth: focused.wrappedValue && i == code.count ? 2 : 1)
                        }
                        .overlay { if i < code.count { Circle().fill(Color.primary).frame(width: 11, height: 11) } }
                        .frame(maxWidth: 44).frame(height: 52)
                }
            }
            .accessibilityHidden(true)
            .overlay {
                SecureField("", text: typed)
                    .keyboardType(.numberPad)
                    .textContentType(.oneTimeCode) // Keeps the password suggestions away.
                    .focused(focused)
                    .foregroundStyle(.clear).tint(.clear)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .accessibilityLabel("Control PIN, 6 digits")
            }
            .onAppear { focused.wrappedValue = true }
        }
    }
}
