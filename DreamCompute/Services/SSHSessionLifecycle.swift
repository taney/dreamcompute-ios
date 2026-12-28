import Foundation
import UIKit

enum SSHLifecyclePhase: String, Equatable {
    case idle
    case connected
    case backgroundGrace
    case suspended
    case reconnecting
    case disconnected
}

enum SSHLifecycleEvent: Equatable {
    case connected
    case enteredBackground(sshConnected: Bool)
    case enteredForeground
    case backgroundExpired
    case socketClosed
    case reconnectSucceeded
    case reconnectFailed
    case userStopped
}

struct SSHLifecycleTransition: Equatable {
    var phase: SSHLifecyclePhase
    var beginBackgroundTask: Bool
    var endBackgroundTask: Bool
    var startKeepalives: Bool
    var stopKeepalives: Bool
    var autoReconnect: Bool
    var preserveScrollback: Bool
    var statusLine: String?
}

/// Pure state machine for SSH background grace, keepalives, and foreground reconnect.
enum SSHSessionLifecycle {
    static let keepaliveInterval: TimeInterval = 15
    static let backgroundGraceSeconds: TimeInterval = 30

    static func reduce(
        phase: SSHLifecyclePhase,
        event: SSHLifecycleEvent,
        autoReconnectEnabled: Bool
    ) -> SSHLifecycleTransition {
        switch (phase, event) {
        case (_, .userStopped):
            return SSHLifecycleTransition(
                phase: .idle,
                beginBackgroundTask: false,
                endBackgroundTask: true,
                startKeepalives: false,
                stopKeepalives: true,
                autoReconnect: false,
                preserveScrollback: true,
                statusLine: nil
            )

        case (.idle, .connected), (.disconnected, .connected), (.reconnecting, .reconnectSucceeded), (.reconnecting, .connected):
            let reconnected = phase == .reconnecting
            return SSHLifecycleTransition(
                phase: .connected,
                beginBackgroundTask: false,
                endBackgroundTask: true,
                startKeepalives: true,
                stopKeepalives: false,
                autoReconnect: false,
                preserveScrollback: true,
                statusLine: reconnected ? "[Reconnected]" : nil
            )

        case (.connected, .enteredBackground(true)):
            return SSHLifecycleTransition(
                phase: .backgroundGrace,
                beginBackgroundTask: true,
                endBackgroundTask: false,
                startKeepalives: true,
                stopKeepalives: false,
                autoReconnect: false,
                preserveScrollback: true,
                statusLine: nil
            )

        case (.connected, .enteredBackground(false)), (.idle, .enteredBackground), (.disconnected, .enteredBackground):
            return unchanged(phase)

        case (.backgroundGrace, .backgroundExpired):
            return SSHLifecycleTransition(
                phase: .suspended,
                beginBackgroundTask: false,
                endBackgroundTask: true,
                startKeepalives: false,
                stopKeepalives: true,
                autoReconnect: false,
                preserveScrollback: true,
                statusLine: nil
            )

        case (.backgroundGrace, .socketClosed), (.suspended, .socketClosed), (.connected, .socketClosed):
            return SSHLifecycleTransition(
                phase: autoReconnectEnabled ? .suspended : .disconnected,
                beginBackgroundTask: false,
                endBackgroundTask: phase == .backgroundGrace,
                startKeepalives: false,
                stopKeepalives: true,
                autoReconnect: false,
                preserveScrollback: true,
                statusLine: nil
            )

        case (.backgroundGrace, .enteredForeground):
            return SSHLifecycleTransition(
                phase: .connected,
                beginBackgroundTask: false,
                endBackgroundTask: true,
                startKeepalives: true,
                stopKeepalives: false,
                autoReconnect: false,
                preserveScrollback: true,
                statusLine: nil
            )

        case (.suspended, .enteredForeground):
            if autoReconnectEnabled {
                return SSHLifecycleTransition(
                    phase: .reconnecting,
                    beginBackgroundTask: false,
                    endBackgroundTask: true,
                    startKeepalives: false,
                    stopKeepalives: true,
                    autoReconnect: true,
                    preserveScrollback: true,
                    statusLine: "[Reconnecting...]"
                )
            }
            return SSHLifecycleTransition(
                phase: .disconnected,
                beginBackgroundTask: false,
                endBackgroundTask: true,
                startKeepalives: false,
                stopKeepalives: true,
                autoReconnect: false,
                preserveScrollback: true,
                statusLine: nil
            )

        case (.reconnecting, .reconnectFailed):
            return SSHLifecycleTransition(
                phase: .disconnected,
                beginBackgroundTask: false,
                endBackgroundTask: true,
                startKeepalives: false,
                stopKeepalives: true,
                autoReconnect: false,
                preserveScrollback: true,
                statusLine: nil
            )

        case (.reconnecting, .enteredForeground), (.reconnecting, .enteredBackground):
            return unchanged(phase)

        default:
            return unchanged(phase)
        }
    }

    private static func unchanged(_ phase: SSHLifecyclePhase) -> SSHLifecycleTransition {
        SSHLifecycleTransition(
            phase: phase,
            beginBackgroundTask: false,
            endBackgroundTask: false,
            startKeepalives: false,
            stopKeepalives: false,
            autoReconnect: false,
            preserveScrollback: true,
            statusLine: nil
        )
    }
}

/// Owns the UIKit background task that keeps a short SSH grace window alive.
final class SSHBackgroundTaskController {
    private var identifier: UIBackgroundTaskIdentifier = .invalid

    var isActive: Bool { identifier != .invalid }

    func begin(expiration: @escaping () -> Void) {
        end()
        let start = {
            self.identifier = UIApplication.shared.beginBackgroundTask(withName: "dreamcompute.ssh.grace") { [weak self] in
                expiration()
                self?.end()
            }
        }
        if Thread.isMainThread {
            start()
        } else {
            DispatchQueue.main.sync(execute: start)
        }
    }

    func end() {
        let finish = {
            guard self.identifier != .invalid else { return }
            UIApplication.shared.endBackgroundTask(self.identifier)
            self.identifier = .invalid
        }
        if Thread.isMainThread {
            finish()
        } else {
            DispatchQueue.main.sync(execute: finish)
        }
    }
}
