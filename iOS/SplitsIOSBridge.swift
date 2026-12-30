#if os(iOS)
import Foundation
import UIKit
import AVFoundation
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
            BackgroundRunKeepAlive.shared.setRunning(log.isRunning)
            Task { @MainActor in
                await LiveActivityUpdater.syncAsync(log: log, todayKey: todayKey)
            }
            WidgetCenter.shared.reloadAllTimelines()
        }

        Store.shared.onBroadcastToWatch = { envelope in
            WatchSyncCoordinator.shared.pushEnvelope(envelope)
        }

        BackgroundRunKeepAlive.shared.setRunning(Store.shared.log.isRunning)
        Task { @MainActor in
            await LiveActivityUpdater.syncAsync(log: Store.shared.log, todayKey: Store.shared.todayKey)
        }
    }
}

/// Keeps Splits' LAN sync socket alive while the iPhone screen is locked ONLY when the stopwatch is actively ticking,
/// so pressing Stop or Lap on Mac stops the locked iPhone Live Activity and Apple Watch Smart Stack immediately!
/// Uses zero-volume `.ambient` + `.mixWithOthers` audio so Music/Spotify/YouTube are never paused or ducked,
/// and shuts down completely 2 seconds after Stop for zero idle battery drain.
final class BackgroundRunKeepAlive {
    static let shared = BackgroundRunKeepAlive()

    private var player: AVAudioPlayer?
    private var bgTask: UIBackgroundTaskIdentifier = .invalid
    private var stopWorkItem: DispatchWorkItem?
    private var isKeepingAlive = false

    private init() {}

    func setRunning(_ running: Bool) {
        DispatchQueue.main.async {
            self.stopWorkItem?.cancel()
            self.stopWorkItem = nil

            if running {
                guard !self.isKeepingAlive else { return }
                self.isKeepingAlive = true
                self.startSilentLoop()
            } else {
                guard self.isKeepingAlive else { return }
                // Give Live Activity XPC (to Lock Screen & Apple Watch) 2s to finish flushing before sleeping
                let item = DispatchWorkItem { [weak self] in
                    self?.stopSilentLoop()
                }
                self.stopWorkItem = item
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.0, execute: item)
            }
        }
    }

    private func startSilentLoop() {
        if bgTask == .invalid {
            bgTask = UIApplication.shared.beginBackgroundTask(withName: "SplitsActiveStopwatchSync") { [weak self] in
                if let id = self?.bgTask, id != .invalid {
                    UIApplication.shared.endBackgroundTask(id)
                    self?.bgTask = .invalid
                }
            }
        }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.ambient, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
            if player == nil {
                player = try AVAudioPlayer(data: Self.makeSilentWAV())
                player?.numberOfLoops = -1
                player?.volume = 0.0
                player?.prepareToPlay()
            }
            player?.play()
        } catch {
            NSLog("Splits keep-alive audio error: \(error)")
        }
    }

    private func stopSilentLoop() {
        isKeepingAlive = false
        player?.stop()
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
        if bgTask != .invalid {
            UIApplication.shared.endBackgroundTask(bgTask)
            bgTask = .invalid
        }
    }

    /// Generates a tiny 1-second 8kHz 8-bit mono silent PCM WAV in memory (zero disk files needed).
    private static func makeSilentWAV() -> Data {
        let sampleRate: UInt32 = 8000
        let numSamples: UInt32 = 8000
        let dataSize = numSamples
        let chunkSize = 36 + dataSize
        var d = Data()
        d.append(contentsOf: Array("RIFF".utf8))
        var cs = chunkSize.littleEndian; d.append(Data(bytes: &cs, count: 4))
        d.append(contentsOf: Array("WAVEfmt ".utf8))
        var sub1: UInt32 = 16; sub1 = sub1.littleEndian; d.append(Data(bytes: &sub1, count: 4))
        var fmt: UInt16 = 1; fmt = fmt.littleEndian; d.append(Data(bytes: &fmt, count: 2))
        var ch: UInt16 = 1; ch = ch.littleEndian; d.append(Data(bytes: &ch, count: 2))
        var sr = sampleRate.littleEndian; d.append(Data(bytes: &sr, count: 4))
        var br = sampleRate.littleEndian; d.append(Data(bytes: &br, count: 4))
        var ba: UInt16 = 1; ba = ba.littleEndian; d.append(Data(bytes: &ba, count: 2))
        var bps: UInt16 = 8; bps = bps.littleEndian; d.append(Data(bytes: &bps, count: 2))
        d.append(contentsOf: Array("data".utf8))
        var ds = dataSize.littleEndian; d.append(Data(bytes: &ds, count: 4))
        // In 8-bit unsigned PCM WAV, 128 (0x80) is exact zero-crossing digital silence
        d.append(Data(repeating: 0x80, count: Int(numSamples)))
        return d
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
            let needsReply = Store.shared.applyRemoteEnvelope(envelope, source: .watch)
            if needsReply {
                self.pushEnvelope(Store.shared.makeEnvelope(at: Date()))
            }
        }
    }
}
#endif
