#if os(iOS)
import Foundation
import WidgetKit
import ActivityKit
import WatchConnectivity

enum SplitsIOSBridge {
    private static var didBootstrap = false

    static func bootstrap() {
        guard !didBootstrap else { return }
        didBootstrap = true

        WatchSyncCoordinator.shared.activate()

        Store.shared.onMutation = { log, todayKey in
            Task { @MainActor in
                await LiveActivityUpdater.syncAsync(log: log, todayKey: todayKey)
            }
            WidgetCenter.shared.reloadAllTimelines()
        }

        Store.shared.onBroadcastToWatch = { envelope in
            WatchSyncCoordinator.shared.pushEnvelope(envelope)
        }

        Task { @MainActor in
            await LiveActivityUpdater.syncAsync(log: Store.shared.log, todayKey: Store.shared.todayKey)
        }
    }
}

final class WatchSyncCoordinator: NSObject, WCSessionDelegate {
    static let shared = WatchSyncCoordinator()
    private override init() { super.init() }

    func activate() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func pushEnvelope(_ envelope: SyncEnvelope) {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return }
        guard let data = try? WorkLog.encodeEnvelope(envelope) else { return }
        let payload: [String: Any] = ["envelope": data]
        try? WCSession.default.updateApplicationContext(payload)
        if WCSession.default.isReachable {
            WCSession.default.sendMessage(payload, replyHandler: nil, errorHandler: nil)
        }
    }

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        if activationState == .activated {
            DispatchQueue.main.async {
                self.pushEnvelope(Store.shared.makeEnvelope(at: Date()))
            }
        }
    }

    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) { session.activate() }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        handleIncoming(message)
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        handleIncoming(applicationContext)
    }

    private func handleIncoming(_ payload: [String: Any]) {
        guard let data = payload["envelope"] as? Data,
              let envelope = WorkLog.decodeEnvelope(data) else { return }
        DispatchQueue.main.async {
            let hadExtraLocal = Store.shared.applyRemoteEnvelope(envelope, source: .watch)
            if hadExtraLocal {
                self.pushEnvelope(Store.shared.makeEnvelope(at: Date()))
            }
        }
    }
}
#endif
