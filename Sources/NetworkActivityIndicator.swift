import Combine
import Foundation
import UIKit

/// The one counter behind the always-visible network
/// indicator. Every network entrance in the main app
/// registers here while it is actually communicating:
/// `BrowserCookieSession`, the shared-session entry below,
/// reverse geocoding, and web-page loads. Domain-gate
/// waiting and local saved-page display never register,
/// so the bar means communication, not "work in progress"
/// (the row/card spinners keep that meaning).
///
/// Registration is thread-safe because a background
/// shortcut can be communicating when the user opens the
/// app; the overlay then shows it as soon as it installs.
final class NetworkActivityCenter: ObservableObject,
    @unchecked Sendable {
    static let shared = NetworkActivityCenter()

    @Published private(set) var isActive = false

    private let lock = NSLock()
    private var activeIDs: Set<UUID> = []
    private var observers: [UUID: (Bool) -> Void] = [:]

    private init() {}

    /// Whether anything is communicating right now,
    /// readable from any thread.
    var currentlyActive: Bool {
        lock.lock()
        defer { lock.unlock() }
        return !activeIDs.isEmpty
    }

    func begin() -> UUID {
        let id = UUID()
        lock.lock()
        let wasActive = !activeIDs.isEmpty
        activeIDs.insert(id)
        lock.unlock()
        if !wasActive { publish(active: true) }
        return id
    }

    func end(_ id: UUID) {
        lock.lock()
        activeIDs.remove(id)
        let active = !activeIDs.isEmpty
        lock.unlock()
        if !active { publish(active: false) }
    }

    /// Runs `operation` counted as communicating, ending
    /// the count on success, failure and cancellation.
    func withActivity<T>(
        _ operation: () async throws -> T
    ) async rethrows -> T {
        let token = NetworkActivityToken()
        defer { token.invalidate() }
        return try await operation()
    }

    /// The shared-session entrance for requests that must
    /// keep the plain `URLSession.shared` behaviour (no
    /// browser cookies): weather, the app-update check and
    /// fetching a site name.
    func data(for request: URLRequest) async throws
        -> (Data, URLResponse) {
        try await withActivity {
            try await URLSession.shared.data(for: request)
        }
    }

    /// UIKit-side observer, always called on the main
    /// queue. Returns a key for `removeObserver`.
    func addObserver(
        _ observer: @escaping (Bool) -> Void
    ) -> UUID {
        let key = UUID()
        lock.lock()
        observers[key] = observer
        lock.unlock()
        return key
    }

    func removeObserver(_ key: UUID) {
        lock.lock()
        observers[key] = nil
        lock.unlock()
    }

    private func publish(active: Bool) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            // A begin/end pair can overtake each other in
            // the queue; the counter itself is the truth.
            let current = currentlyActive
            if isActive != current {
                isActive = current
            }
            lock.lock()
            let callbacks = Array(observers.values)
            lock.unlock()
            for callback in callbacks {
                callback(current)
            }
            _ = active
        }
    }
}

/// One counted stretch of communication. Invalidating —
/// or simply letting it go — ends the count, so a page
/// controller that disappears mid-load cannot leave the
/// indicator stuck on.
final class NetworkActivityToken {
    private let lock = NSLock()
    private var id: UUID?

    init() {
        id = NetworkActivityCenter.shared.begin()
    }

    func invalidate() {
        lock.lock()
        let ending = id
        id = nil
        lock.unlock()
        if let ending {
            NetworkActivityCenter.shared.end(ending)
        }
    }

    deinit { invalidate() }
}

/// Installs the indicator in its own passthrough window
/// above the app window, so it stays visible over sheets
/// and full-screen pages while never taking touches.
/// It lives only while the app is in the foreground;
/// other apps, the Home Screen and the lock screen never
/// see it, and it cannot enter the Dynamic Island
/// itself — it sits at the top-right of the status-bar
/// area, beside it.
@MainActor
enum NetworkActivityOverlay {
    private static var window: PassthroughWindow?
    private static var observerKey: UUID?
    private static var sceneObserver: NSObjectProtocol?
    private static var installRetries = 0

    static func installIfNeeded() {
        if sceneObserver == nil {
            sceneObserver = NotificationCenter.default
                .addObserver(
                    forName: UIScene.didActivateNotification,
                    object: nil, queue: .main
                ) { _ in
                    Task { @MainActor in
                        installIfNeeded()
                    }
                }
        }
        guard let scene = UIApplication.shared
            .connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: {
                $0.activationState == .foregroundActive
                    || $0.activationState
                        == .foregroundInactive
            })
        else { return }
        // Never show the overlay before the app's own
        // window is key: a second window shown first at
        // launch can take over the scene and leave the
        // app window black underneath. The scene
        // observer and applicationDidBecomeActive call
        // back in; one deferred retry covers the gap
        // between scene activation and the main window
        // becoming key.
        guard scene.windows.contains(where: {
            $0.isKeyWindow && $0 !== window
        }) else {
            if installRetries < 20 {
                installRetries += 1
                DispatchQueue.main.asyncAfter(
                    deadline: .now() + 0.25
                ) {
                    Task { @MainActor in
                        installIfNeeded()
                    }
                }
            }
            return
        }
        installRetries = 0
        if let window, window.windowScene === scene {
            window.isHidden = false
            return
        }
        let indicator = NetworkActivityBarView()
        let controller = UIViewController()
        // A clear background alone is not transparency:
        // views and windows are opaque by default, and an
        // opaque full-screen window with a clear colour
        // composites as black over the whole app. Every
        // layer of the overlay must opt out of opacity.
        controller.view.backgroundColor = .clear
        controller.view.isOpaque = false
        controller.view.isUserInteractionEnabled = false
        controller.view.addSubview(indicator)
        indicator.translatesAutoresizingMaskIntoConstraints
            = false
        NSLayoutConstraint.activate([
            indicator.topAnchor.constraint(
                equalTo: controller.view.topAnchor,
                constant: 7),
            indicator.trailingAnchor.constraint(
                equalTo: controller.view.trailingAnchor,
                constant: -14),
            indicator.widthAnchor.constraint(
                equalToConstant: 48),
            indicator.heightAnchor.constraint(
                equalToConstant: 5),
        ])
        let overlay = PassthroughWindow(windowScene: scene)
        overlay.rootViewController = controller
        // Above the app (including its sheets and
        // full-screen pages), below system alerts.
        overlay.windowLevel = .statusBar + 1
        overlay.backgroundColor = .clear
        overlay.isOpaque = false
        overlay.isUserInteractionEnabled = false
        overlay.isHidden = false
        window = overlay
        if let observerKey {
            NetworkActivityCenter.shared
                .removeObserver(observerKey)
        }
        observerKey = NetworkActivityCenter.shared
            .addObserver { [weak indicator] active in
                indicator?.setActive(active)
            }
        indicator.setActive(
            NetworkActivityCenter.shared.currentlyActive)
    }
}

private final class PassthroughWindow: UIWindow {
    override func hitTest(
        _ point: CGPoint, with event: UIEvent?
    ) -> UIView? {
        nil
    }
}

/// A thin rounded track with a bright segment travelling
/// back and forth inside it. Colours follow the system
/// label colours, so it reads on light and dark
/// backgrounds and over the status-bar items it crosses.
private final class NetworkActivityBarView: UIView {
    private let trackLayer = CALayer()
    private let segmentLayer = CAGradientLayer()
    private var active = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        layer.addSublayer(trackLayer)
        layer.addSublayer(segmentLayer)
        applyColours()
        alpha = 0
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let radius = bounds.height / 2
        trackLayer.frame = bounds
        trackLayer.cornerRadius = radius
        segmentLayer.frame = CGRect(
            x: 0, y: 0,
            width: bounds.width * 0.45,
            height: bounds.height)
        segmentLayer.cornerRadius = radius
        layer.cornerRadius = radius
        layer.masksToBounds = true
        if active { startAnimation() }
    }

    override func traitCollectionDidChange(
        _ previousTraitCollection: UITraitCollection?
    ) {
        super.traitCollectionDidChange(
            previousTraitCollection)
        applyColours()
    }

    func setActive(_ newValue: Bool) {
        guard active != newValue else {
            if newValue { startAnimation() }
            return
        }
        active = newValue
        if newValue {
            alpha = 1
            startAnimation()
        } else {
            segmentLayer.removeAnimation(
                forKey: "travel")
            alpha = 0
        }
    }

    private func applyColours() {
        trackLayer.backgroundColor = UIColor
            .tertiaryLabel.withAlphaComponent(0.35).cgColor
        let bright = UIColor.label.cgColor
        let clear = UIColor.label
            .withAlphaComponent(0).cgColor
        segmentLayer.colors = [clear, bright, clear]
        segmentLayer.startPoint = CGPoint(x: 0, y: 0.5)
        segmentLayer.endPoint = CGPoint(x: 1, y: 0.5)
    }

    private func startAnimation() {
        guard bounds.width > 0 else { return }
        if UIAccessibility.isReduceMotionEnabled {
            // Still visible, just not travelling.
            segmentLayer.removeAnimation(forKey: "travel")
            segmentLayer.position = CGPoint(
                x: bounds.width / 2,
                y: bounds.height / 2)
            return
        }
        guard segmentLayer.animation(forKey: "travel")
            == nil else { return }
        let segmentWidth = segmentLayer.bounds.width
        let travel = CABasicAnimation(
            keyPath: "position.x")
        travel.fromValue = segmentWidth / 2
        travel.toValue = bounds.width - segmentWidth / 2
        travel.duration = 0.7
        travel.autoreverses = true
        travel.repeatCount = .infinity
        travel.timingFunction = CAMediaTimingFunction(
            name: .easeInEaseOut)
        segmentLayer.add(travel, forKey: "travel")
    }
}
