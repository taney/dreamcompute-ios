import Foundation
import LocalAuthentication

enum LockTimeout: String, CaseIterable, Identifiable, Codable {
    case immediately
    case oneMinute
    case fiveMinutes
    case fifteenMinutes
    case never

    var id: String { rawValue }

    var title: String {
        switch self {
        case .immediately: return "Immediately"
        case .oneMinute: return "1 minute"
        case .fiveMinutes: return "5 minutes"
        case .fifteenMinutes: return "15 minutes"
        case .never: return "Never"
        }
    }

    var seconds: TimeInterval {
        switch self {
        case .immediately: return 0
        case .oneMinute: return 60
        case .fiveMinutes: return 300
        case .fifteenMinutes: return 900
        case .never: return .infinity
        }
    }

    func shouldLock(elapsed: TimeInterval) -> Bool {
        switch self {
        case .never: return false
        default: return elapsed >= seconds
        }
    }
}

enum BiometricKind: Equatable {
    case faceID
    case touchID
    case opticID
    case passcode
    case none

    var unlockTitle: String {
        switch self {
        case .faceID: return "Unlock with Face ID"
        case .touchID: return "Unlock with Touch ID"
        case .opticID: return "Unlock with Optic ID"
        case .passcode: return "Unlock with Passcode"
        case .none: return "Unlock"
        }
    }

    var requireTitle: String {
        switch self {
        case .faceID: return "Require Face ID"
        case .touchID: return "Require Touch ID"
        case .opticID: return "Require Optic ID"
        case .passcode, .none: return "Require Passcode"
        }
    }

    var symbolName: String {
        switch self {
        case .faceID: return "faceid"
        case .touchID: return "touchid"
        case .opticID: return "opticid"
        case .passcode, .none: return "lock.shield.fill"
        }
    }
}

enum BiometricAuthResult: Equatable {
    case success
    case canceled
    case failure(String)
}

enum LockVisibility: Equatable {
    case active
    case inactive
    case background
}

protocol BiometricAuthenticating: AnyObject {
    func currentKind() -> BiometricKind
    func authenticate(reason: String) async -> BiometricAuthResult
}

final class LocalAuthenticationAuthenticator: BiometricAuthenticating {
    func currentKind() -> BiometricKind {
        let context = LAContext()
        var error: NSError?
        let canEvaluate = context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error)
        switch context.biometryType {
        case .faceID: return .faceID
        case .touchID: return .touchID
        case .opticID: return .opticID
        case .none: return canEvaluate ? .passcode : .none
        @unknown default: return canEvaluate ? .passcode : .none
        }
    }

    func authenticate(reason: String) async -> BiometricAuthResult {
        let context = LAContext()
        context.localizedCancelTitle = "Cancel"
        do {
            let success = try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
            return success ? .success : .failure("Authentication failed.")
        } catch let error as LAError {
            switch error.code {
            case .userCancel, .appCancel, .systemCancel:
                return .canceled
            default:
                return .failure(error.localizedDescription)
            }
        } catch {
            return .failure(error.localizedDescription)
        }
    }
}

/// Gates saved DreamCompute credentials behind Face ID, Touch ID, Optic ID, or the device passcode.
@MainActor
final class BiometricLockManager: ObservableObject {
    static let enabledKey = "biometricLockEnabled"
    static let timeoutKey = "biometricLockTimeout"

    @Published private(set) var isLocked = false
    @Published private(set) var isAuthenticating = false
    @Published private(set) var unlockMessage: String?
    @Published private(set) var settingsMessage: String?
    @Published private(set) var kind: BiometricKind
    @Published private(set) var isEnabled: Bool
    @Published var timeout: LockTimeout {
        didSet {
            defaults.set(timeout.rawValue, forKey: Self.timeoutKey)
        }
    }
    @Published private(set) var showsPrivacyCover = false
    @Published private(set) var shouldAutoPrompt = false

    var onUnlocked: (() -> Void)?

    private let authenticator: BiometricAuthenticating
    private let defaults: UserDefaults
    private let now: () -> Date
    private var backgroundedAt: Date?

    init(
        authenticator: BiometricAuthenticating = LocalAuthenticationAuthenticator(),
        defaults: UserDefaults = .standard,
        now: @escaping () -> Date = Date.init
    ) {
        self.authenticator = authenticator
        self.defaults = defaults
        self.now = now
        self.kind = authenticator.currentKind()
        if defaults.object(forKey: Self.enabledKey) == nil {
            self.isEnabled = true
        } else {
            self.isEnabled = defaults.bool(forKey: Self.enabledKey)
        }
        if let raw = defaults.string(forKey: Self.timeoutKey),
           let stored = LockTimeout(rawValue: raw) {
            self.timeout = stored
        } else {
            self.timeout = .fiveMinutes
        }
    }

    var unlockTitle: String { kind.unlockTitle }
    var requireTitle: String { kind.requireTitle }
    var symbolName: String { kind.symbolName }

    func refreshKind() {
        kind = authenticator.currentKind()
    }

    static func shouldLockOnColdLaunch(
        enabled: Bool,
        hasSavedCredentials: Bool,
        isSignedIn: Bool
    ) -> Bool {
        enabled && (hasSavedCredentials || isSignedIn)
    }

    func applyColdLaunch(hasSavedCredentials: Bool, isSignedIn: Bool) {
        refreshKind()
        if Self.shouldLockOnColdLaunch(
            enabled: isEnabled,
            hasSavedCredentials: hasSavedCredentials,
            isSignedIn: isSignedIn
        ) {
            engageLock()
        } else {
            isLocked = false
            shouldAutoPrompt = false
            unlockMessage = nil
        }
    }

    func engageLock(autoPrompt: Bool = true) {
        isLocked = true
        unlockMessage = nil
        shouldAutoPrompt = autoPrompt
    }

    func noteSignedOut() {
        isLocked = false
        shouldAutoPrompt = false
        unlockMessage = nil
        showsPrivacyCover = false
        backgroundedAt = nil
    }

    func consumeAutoPrompt() -> Bool {
        guard isLocked, shouldAutoPrompt, !isAuthenticating else { return false }
        shouldAutoPrompt = false
        return true
    }

    func unlock() async {
        guard isLocked, !isAuthenticating else { return }
        isAuthenticating = true
        unlockMessage = nil
        defer { isAuthenticating = false }
        let result = await authenticator.authenticate(reason: "Unlock DreamCompute to access your saved OpenStack credentials and cloud instances.")
        switch result {
        case .success:
            isLocked = false
            shouldAutoPrompt = false
            unlockMessage = nil
            onUnlocked?()
        case .canceled:
            isLocked = true
            unlockMessage = nil
        case .failure(let message):
            isLocked = true
            unlockMessage = message
        }
    }

    /// Turning the lock off requires a successful biometric or passcode check.
    func setEnabled(_ enabled: Bool) async {
        if enabled {
            isEnabled = true
            defaults.set(true, forKey: Self.enabledKey)
            settingsMessage = nil
            return
        }
        guard isEnabled else { return }
        let result = await authenticator.authenticate(reason: "Confirm to turn off the DreamCompute lock.")
        switch result {
        case .success:
            isEnabled = false
            defaults.set(false, forKey: Self.enabledKey)
            isLocked = false
            shouldAutoPrompt = false
            settingsMessage = nil
            showsPrivacyCover = false
            backgroundedAt = nil
        case .canceled:
            settingsMessage = nil
        case .failure(let message):
            settingsMessage = message
        }
    }

    func handle(visibility: LockVisibility, isSignedIn: Bool, hasSavedCredentials: Bool) {
        let protected = isEnabled && (isSignedIn || hasSavedCredentials)
        switch visibility {
        case .inactive:
            // Control Center, notification center, and app-switcher peeks are inactive only.
            // Do not record a background timestamp or engage the lock here.
            showsPrivacyCover = isEnabled && isSignedIn
        case .background:
            showsPrivacyCover = isEnabled && isSignedIn
            if protected {
                backgroundedAt = now()
            }
        case .active:
            showsPrivacyCover = false
            guard let started = backgroundedAt else { return }
            backgroundedAt = nil
            let elapsed = now().timeIntervalSince(started)
            if protected && timeout.shouldLock(elapsed: elapsed) {
                engageLock()
            }
        }
    }
}
