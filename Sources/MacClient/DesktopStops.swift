import Combine
import Foundation
import StreamProtocol

/// The other Mac's Virtual Desktop in Sill Viewer's one Desktop window (docs/viewer-0.7-plan.md, phase 1): whether the
/// Desktop shows it, and going to it or back to a screen.
///
/// A Sill 0.7 host lists the Desktop's stops, its screens and then the Virtual Desktop while its switch is on
/// (`WindowList.desktopDisplays`, `desktopDisplay`, `desktopVirtual`), and only steps to the next one (kind 47). So a stop
/// chosen here is stepped to: one step at a time, the next only once the host's list shows where the last one landed. Turning
/// the switch on from a device shows it to that device, so that needs no step (one more would go past it).
///
/// `onVirtual` is true from the moment this window asks for it, so the size it should have goes out before the host makes the
/// display. Main thread.
final class DesktopStops {
    enum Goal: Equatable {
        case virtual
        /// A screen by its stop number, counting from 1.
        case screen(Int)
    }

    private let client: StreamClient
    /// Whether the Desktop shows the Virtual Desktop, or comes back to it, or has just been asked to.
    private(set) var onVirtual = false
    /// Called when `onVirtual` changed, or what the menu says (the stops, the switch).
    var onChange: ((_ virtualChanged: Bool) -> Void)?

    /// Going to it was asked for from here, and it has not come yet.
    var asked: Bool { turningOn || goal == .virtual }

    private var goal: Goal?
    private var stepsLeft = 0
    /// The stop shown as the last step went out: the next waits for another.
    private var steppedFrom: Int?
    /// Turning the switch on: the host shows it by itself.
    private var turningOn = false
    private var expiry: DispatchWorkItem?
    private var subscriptions = Set<AnyCancellable>()

    init(client: StreamClient) {
        self.client = client
        // Each says it is about to change; looked at once all of a list's fields are set.
        let changes: [AnyPublisher<Void, Never>] = [
            client.$hostDesktopDisplays.removeDuplicates().map { _ in }.eraseToAnyPublisher(),
            client.$hostDesktopDisplay.removeDuplicates().map { _ in }.eraseToAnyPublisher(),
            client.$hostDesktopVirtual.removeDuplicates().map { _ in }.eraseToAnyPublisher(),
            client.$lockWhy.map { $0 == nil }.removeDuplicates().map { _ in }.eraseToAnyPublisher(),
            client.$connected.removeDuplicates().map { _ in }.eraseToAnyPublisher(),
        ]
        Publishers.MergeMany(changes).receive(on: DispatchQueue.main).sink { [weak self] in self?.look() }.store(in: &subscriptions)
    }

    // MARK: What the host says

    /// The switch as the host has it (with this Mac's unanswered pick); nil: a host without a Virtual Desktop.
    var switchedOn: Bool? { client.settings.displayed?.virtualDesktop }

    /// The host's list says the Desktop shows it.
    private var listed: Bool { client.hostDesktopVirtual != nil && client.hostDesktopVirtual == client.hostDesktopDisplay }

    /// Open Apps on the Virtual Desktop as the host has it: an app opened from here while the Desktop shows the Virtual
    /// Desktop opens on it, not in a window of its own; nil: a host without it.
    var opensApps: Bool? { client.settings.displayed?.virtualDesktopApps }

    /// Why the switch cannot be changed from here, in words; nil when it can. On, it can always be turned off by a paired Mac.
    var switchProblem: String? {
        guard let on = switchedOn else { return "Needs Sill 0.7 or later on \(client.macName)" }
        if client.settings.host?.takesVirtualDesktop != true { return VirtualDesktopWords.unpaired(mac: client.macName) }
        if on { return nil }
        if client.lockWhy != nil { return "Not while \(client.macName) is locked" }
        guard let state = client.settings.host?.virtualDesktopState, !state.available else { return nil }
        return state.note ?? "Not available on \(client.macName) now"
    }

    /// The settings' switch, for every device. On: shown in the Desktop window at once, as the host does for the device
    /// that turned it on. Off: back to the main screen.
    func setSwitch(_ on: Bool) {
        guard switchProblem == nil, switchedOn != on else { return }
        if on { show(.virtual) } else { turnOff() }
    }

    func setOpensApps(_ on: Bool) { client.changeSettings(HostSettingsChange(virtualDesktopApps: on)) }

    /// Why it cannot be shown now, in words for the Size menu; nil when it can.
    var unavailable: String? {
        guard let on = switchedOn else { return "Needs Sill 0.7 or later on \(client.macName)" }
        if client.lockWhy != nil { return "Not while \(client.macName) is locked" }
        if on, client.hostDesktopVirtual != nil { return nil }
        if let note = client.settings.host?.virtualDesktopState?.note { return note }
        if !on { return "Turn it on in the launcher’s settings" }
        return nil
    }

    /// The other Mac's screens among the stops, by number, with their names; empty with one stop (no choice to offer).
    var screens: [(number: Int, name: String)] {
        guard let count = client.hostDesktopDisplays, count > 1 else { return [] }
        return (1...count).filter { $0 != client.hostDesktopVirtual }.map { n in
            let names = client.hostDesktopDisplayNames ?? []
            let name = names.count == count ? names[n - 1].trimmingCharacters(in: .whitespacesAndNewlines) : ""
            return (n, name.isEmpty ? "Display \(n)" : name)
        }
    }

    /// The stop shown, or come back to, counting from 1.
    var current: Int? { client.hostDesktopDisplay }

    // MARK: Going to one

    func show(_ goal: Goal) {
        guard client.connected, client.lockWhy == nil else { return }
        cancel()
        if goal == .virtual, switchedOn == false {
            windowLog("desktop: turning the Virtual Desktop on")
            turningOn = true
            expire(after: 10)
            set(true)                       // its size goes out first
            client.changeSettings(HostSettingsChange(virtualDesktop: true))
            return
        }
        guard number(of: goal) != nil else { return }
        self.goal = goal
        stepsLeft = client.hostDesktopDisplays ?? 0
        if goal == .virtual { set(true) }
        step()
    }

    /// Off for every device: the host goes back to its main screen.
    private func turnOff() {
        cancel()
        client.changeSettings(HostSettingsChange(virtualDesktop: false))
    }

    private func number(of goal: Goal) -> Int? {
        switch goal {
        case .virtual: return client.hostDesktopVirtual
        case .screen(let n): return n <= (client.hostDesktopDisplays ?? 0) ? n : nil
        }
    }

    private func step() {
        guard let goal else { return }
        guard let wanted = number(of: goal), wanted != client.hostDesktopDisplay, stepsLeft > 0 else { return finish() }
        // Only while the Desktop streams does the button step; anything else picks the Desktop first.
        guard client.active == .desktop else { return finish() }
        // The last step lands on the stop after the one it left, round to the first; anything else is a list from before it,
        // and a step more would go past the one wanted (seen once in 15 runs, 2026-12-24).
        if let from = steppedFrom, client.hostDesktopDisplay != from % max(client.hostDesktopDisplays ?? 1, 1) + 1 { return }
        steppedFrom = client.hostDesktopDisplay
        stepsLeft -= 1
        expire(after: 5)
        windowLog("desktop: stepping from \(client.hostDesktopDisplay ?? 0) to \(wanted)")
        client.tapDesktop()
    }

    private func finish() {
        cancel()
        look()
    }

    private func cancel() {
        goal = nil
        steppedFrom = nil
        turningOn = false
        expiry?.cancel()
        expiry = nil
    }

    /// A step the host dropped (it was switching), or a Virtual Desktop it could not make: what its list says stands.
    private func expire(after seconds: Double) {
        expiry?.cancel()
        let work = DispatchWorkItem { [weak self] in
            windowLog("desktop: the stop asked for never came")
            self?.finish()
        }
        expiry = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    private func look() {
        guard client.connected else {
            cancel()
            set(false)
            return
        }
        // A locked Mac lists no stops: it comes back to the one it had.
        guard client.lockWhy == nil else { onChange?(false); return }
        if goal != nil { step() }
        if turningOn, listed { cancel() }
        guard goal != .virtual, !turningOn else { onChange?(false); return }   // asked for, not landed: as asked
        if onVirtual == listed { onChange?(false) } else { set(listed) }
    }

    private func set(_ virtual: Bool) {
        guard onVirtual != virtual else { return }
        onVirtual = virtual
        windowLog("desktop: \(virtual ? "on the Virtual Desktop" : "on a screen")")
        onChange?(true)
    }
}
