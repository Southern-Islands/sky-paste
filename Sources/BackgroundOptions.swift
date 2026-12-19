import ServiceManagement

// Keep the menu-bar route until a real global shortcut has been registered.
// No login-item state or capture state is involved in this decision.
struct BackgroundOptions: Equatable {
    var runInBackground = true
    private(set) var showMenuIcon = true
    private(set) var shortcutAvailable = false

    mutating func applyShortcut(enabled: Bool, registered: Bool, wantsMenuIcon: Bool) {
        shortcutAvailable = enabled && registered
        setMenuIcon(wantsMenuIcon)
    }

    mutating func setMenuIcon(_ visible: Bool) {
        showMenuIcon = visible || !shortcutAvailable
    }
}

// Open at Login changes only when the user flips the switch. The status always
// comes back from the system, never from a saved preference.
protocol LoginService: AnyObject {
    var status: SMAppService.Status { get }
    func register() throws
    func unregister() throws
}
extension SMAppService: LoginService {}

struct LoginItemState: Equatable {
    var status: SMAppService.Status
    var problem: String?
    var isOn: Bool { status == .enabled || status == .requiresApproval }
    var note: String? {
        if let problem { return problem }
        switch status {
        case .requiresApproval: return "Waiting for your approval in System Settings › General › Login Items."
        case .notFound: return "macOS can’t find this copy of the app. Move it to Applications, open it from there and try again."
        default: return nil
        }
    }

    static func read(_ service: LoginService) -> LoginItemState { LoginItemState(status: service.status) }

    // Keep a prior failure explanation until the service actually changes state.
    func onReturn(settingsVisible: Bool, service: @autoclosure () -> LoginService) -> LoginItemState? {
        guard settingsVisible else { return nil }
        let current = Self.read(service())
        return current.status == status ? nil : current
    }

    static func change(_ on: Bool, service: LoginService) -> LoginItemState {
        do {
            if on { try service.register() } else { try service.unregister() }
            return LoginItemState(status: service.status)
        } catch {
            let status = service.status
            let verb = on ? "turn on" : "turn off"
            return LoginItemState(status: status, problem: "Couldn’t \(verb) Open at Login. It is \(status == .enabled ? "still on" : status == .requiresApproval ? "waiting for approval" : "off"). (\(error.localizedDescription))")
        }
    }
}
