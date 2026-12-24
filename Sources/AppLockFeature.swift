import SwiftUI
import UIKit

/// Face ID lock gate for the iPhone app.
///
/// While the lock is on, a cover window (the character only) sits
/// above everything — including sheets and the browser — whenever
/// the app is locked or merely inactive, so the app-switcher
/// snapshot never shows the list. Tapping the character retries
/// authentication after a failure or cancellation; opening the app
/// asks automatically. Background Shortcut actions are untouched:
/// they only refresh what already exists.
@MainActor
final class AppLockGate: ObservableObject {
    static let shared = AppLockGate()

    /// True while the app content must stay covered and pending
    /// external actions (links, widget/Watch actions, share inbox)
    /// must wait.
    @Published private(set) var isLocked = false

    /// Runs deferred external actions once the app unlocks.
    var onUnlock: (() -> Void)?

    private var started = false
    private var isAuthenticating = false
    private var backgroundedAt: Date?
    private var coverWindow: UIWindow?
    private var observers: [NSObjectProtocol] = []

    private init() {}

    var config: AppLockConfig { AppLockStore.currentConfig() }
    var isEnabled: Bool { config.enabled }

    /// Called from the root view's onAppear. Safe to call again.
    func start() {
        guard !started else {
            if isLocked { showCover() }
            return
        }
        started = true
        AppLockStore.publishSharedConfig(config)
        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: UIApplication.willResignActiveNotification,
            object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.willResignActive() }
        })
        observers.append(center.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.didEnterBackground() }
        })
        observers.append(center.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.didBecomeActive() }
        })
        guard isEnabled else { return }
        isLocked = true
        showCover()
        if UIApplication.shared.applicationState == .active {
            Task { await authenticateUnlock() }
        }
    }

    /// Re-reads the settings after they change in the settings
    /// screen or an import. Turning the lock off (which itself
    /// required authentication) uncovers the app right away.
    func refreshConfig() {
        AppLockStore.publishSharedConfig(config)
        guard isEnabled else {
            isLocked = false
            backgroundedAt = nil
            hideCover()
            return
        }
        if isLocked { showCover() }
    }

    /// The user just authenticated (turning the lock on, importing
    /// lock settings, or an external addition), so this session
    /// counts as unlocked until the timing rule locks it again.
    func markUnlocked() {
        let wasLocked = isLocked
        isLocked = false
        backgroundedAt = nil
        hideCover()
        if wasLocked { onUnlock?() }
    }

    /// Authentication for additions from outside the app (share
    /// sheet is handled in the extension; this covers Shortcut and
    /// link task addition). With the lock off this always passes.
    /// A successful check also unlocks the app itself.
    func authenticateForExternalAdd(reason: String) async -> Bool {
        guard isEnabled else { return true }
        let success = await authenticate(reason: reason)
        if success { markUnlocked() }
        return success
    }

    /// Plain authentication for settings changes (turning the lock
    /// on/off, resetting settings while locked).
    func authenticateForSettings(reason: String) async -> Bool {
        await authenticate(reason: reason)
    }

    private func authenticateUnlock() async {
        guard isEnabled, isLocked, !isAuthenticating else { return }
        if await authenticate(reason: "毎日ちょっとずつを開きます") {
            markUnlocked()
        }
    }

    private func authenticate(reason: String) async -> Bool {
        guard !isAuthenticating else { return false }
        // A Shortcut that opens the app can run its intent before
        // the app is active; Face ID needs an active app, so wait
        // briefly for the foreground transition.
        var waited = 0
        while UIApplication.shared.applicationState != .active, waited < 50 {
            try? await Task.sleep(for: .milliseconds(100))
            waited += 1
        }
        guard UIApplication.shared.applicationState == .active else {
            return false
        }
        isAuthenticating = true
        defer { isAuthenticating = false }
        return await AppLockStore.authenticate(reason: reason)
    }

    // MARK: App lifecycle

    private func willResignActive() {
        // Cover before the app-switcher snapshot is taken. The
        // authentication prompt itself resigns active, but the
        // cover is already up then (or must stay down while
        // authenticating from the settings screen).
        guard isEnabled, !isAuthenticating else { return }
        showCover()
    }

    private func didEnterBackground() {
        guard isEnabled else { return }
        backgroundedAt = Date()
        if config.delayMinutes == 0 {
            isLocked = true
        }
        showCover()
    }

    private func didBecomeActive() {
        guard isEnabled else {
            hideCover()
            return
        }
        guard !isAuthenticating else { return }
        if isLocked {
            showCover()
            Task { await authenticateUnlock() }
            return
        }
        if let backgroundedAt,
           config.delayMinutes > 0,
           Date().timeIntervalSince(backgroundedAt)
               >= TimeInterval(config.delayMinutes * 60) {
            self.backgroundedAt = nil
            isLocked = true
            showCover()
            Task { await authenticateUnlock() }
            return
        }
        backgroundedAt = nil
        hideCover()
    }

    // MARK: Cover window

    private func showCover() {
        guard isEnabled else { return }
        let rootView = AppLockCoverView(isLocked: isLocked) { [weak self] in
            Task { @MainActor in await self?.authenticateUnlock() }
        }
        if let coverWindow {
            (coverWindow.rootViewController as? UIHostingController<AppLockCoverView>)?
                .rootView = rootView
            coverWindow.isHidden = false
            return
        }
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first else { return }
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        window.backgroundColor = .systemBackground
        window.rootViewController = UIHostingController(rootView: rootView)
        window.isHidden = false
        coverWindow = window
    }

    private func hideCover() {
        coverWindow?.isHidden = true
    }
}

/// Lock / privacy cover: the character only, plus a small hint
/// while actually locked. Tapping retries authentication.
private struct AppLockCoverView: View {
    var isLocked: Bool
    var onTap: () -> Void

    private var defaults: UserDefaults { .standard }

    var body: some View {
        ZStack {
            Color(.systemBackground)
                .ignoresSafeArea()
            VStack(spacing: 18) {
                if defaults.string(forKey: "pocketLink.characterDisplayMode") == "hidden" {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 64, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 240, height: 240)
                } else {
                CharacterPortrait(
                    themeColor: themeColor,
                    happy: false,
                    accessory: defaults.string(forKey: "pocketLink.bearAccessory") ?? "season",
                    scarfColor: themeColor,
                    sleeping: false,
                    character: defaults.string(forKey: "pocketLink.character") ?? "bear",
                    size: 240
                )
                }
                if isLocked {
                    Text("タップして開く")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { onTap() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isLocked ? "ロック中。タップして開く" : "毎日ちょっとずつ")
        .accessibilityAddTraits(.isButton)
    }

    private var themeColor: Color {
        switch defaults.string(forKey: "pocketLink.themeColor") ?? "teal" {
        case "pink": return .pink
        case "orange": return .orange
        case "purple": return .purple
        case "blue": return .blue
        case "green": return .green
        default: return .teal
        }
    }
}
