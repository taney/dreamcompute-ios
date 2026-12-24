import SwiftUI

struct BiometricLockView: View {
    @ObservedObject var lock: BiometricLockManager
    var allowsAutoPrompt: Bool
    var onSignOut: () -> Void

    var body: some View {
        ZStack {
            Color(red: 0.04, green: 0.07, blue: 0.12)
                .ignoresSafeArea()

            VStack(spacing: 22) {
                Spacer()

                Image(systemName: lock.symbolName)
                    .font(.system(size: 56, weight: .regular))
                    .foregroundStyle(.white)
                    .frame(width: 96, height: 96)
                    .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 28, style: .continuous))
                    .accessibilityHidden(true)

                VStack(spacing: 8) {
                    Text("DreamCompute Locked")
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(.white)
                    Text("Unlock to access your saved OpenStack credentials and cloud instances.")
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.72))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 28)
                }

                if let message = lock.unlockMessage {
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(.orange)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 28)
                }

                Button {
                    Task { await lock.unlock() }
                } label: {
                    HStack(spacing: 8) {
                        if lock.isAuthenticating {
                            ProgressView()
                                .tint(.white)
                        } else {
                            Image(systemName: lock.symbolName)
                        }
                        Text(lock.unlockTitle)
                            .fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .disabled(lock.isAuthenticating)
                .padding(.horizontal, 36)

                Spacer()

                Button("Sign Out", action: onSignOut)
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.7))
                    .padding(.bottom, 28)
            }
        }
        .onAppear {
            lock.refreshKind()
            promptIfNeeded()
        }
        .onChange(of: lock.shouldAutoPrompt) { _, shouldPrompt in
            if shouldPrompt {
                promptIfNeeded()
            }
        }
    }

    private func promptIfNeeded() {
        guard allowsAutoPrompt, lock.consumeAutoPrompt() else { return }
        Task { await lock.unlock() }
    }
}

struct AppSwitcherPrivacyCover: View {
    var body: some View {
        ZStack {
            Rectangle()
                .fill(.ultraThinMaterial)
            VStack(spacing: 12) {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 44))
                Text("DreamCompute")
                    .font(.headline)
            }
            .foregroundStyle(.primary)
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

extension View {
    func appLockOverlay(lock: BiometricLockManager, model: AppModel) -> some View {
        overlay {
            if lock.isLocked {
                BiometricLockView(
                    lock: lock,
                    allowsAutoPrompt: model.allowsLockAutoPrompt,
                    onSignOut: { model.signOutFromLock() }
                )
                .zIndex(100)
            } else if lock.showsPrivacyCover {
                AppSwitcherPrivacyCover()
                    .zIndex(99)
            }
        }
    }
}
