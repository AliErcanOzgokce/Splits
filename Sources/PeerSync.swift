import Foundation
import Network
#if os(macOS) && canImport(AppIntents) && !WIDGET_EXTENSION
import AppIntents
#endif

/// Zero-configuration Apple Continuity-style LAN sync (`_splits._tcp` over Bonjour).
/// Uses fresh one-shot delivery alongside persistent listener sockets so suspended/locked iOS sockets
/// never go half-open or swallow Start / Stop / Lap events.
final class PeerSyncEngine: @unchecked Sendable {
    static let shared = PeerSyncEngine()
    private static let serviceType = "_splits._tcp"

    private let queue = DispatchQueue(label: "com.aliercan.splits.peersync", qos: .userInteractive)
    private var listener: NWListener?
    private var browser: NWBrowser?
    private var connections: [String: NWConnection] = [:]
    private var discoveredEndpoints: [String: NWEndpoint] = [:]
    private var deviceID: String = ""
    private var started = false
    private var pulseTimer: DispatchSourceTimer?

    var onEnvelopeReceived: ((SyncEnvelope, @escaping (SyncEnvelope) -> Void) -> Void)?
    var currentEnvelopeProvider: (() -> SyncEnvelope?)?

    private init() {}

    func start(deviceID: String, advertise: Bool = true) {
        queue.async {
            self.deviceID = deviceID
            guard !self.started else { return }
            self.started = true
            if advertise {
                self.startListener()
            }
            self.startBrowser()
            if advertise {
                self.startPulseTimer()
            }
        }
    }

    /// Tears down suspended sockets when iOS returns from Lock Screen / background and reconnects immediately.
    func restart() {
        queue.async {
            guard self.started, !self.deviceID.isEmpty else { return }
            for (_, c) in self.connections { c.cancel() }
            self.connections.removeAll()
            self.browser?.cancel()
            self.browser = nil
            self.listener?.cancel()
            self.listener = nil
            self.startListener()
            self.startBrowser()
        }
    }

    /// Immediately pushes `envelope` over active connections AND fresh one-shot sockets to all discovered peers.
    func broadcast(_ envelope: SyncEnvelope) {
        guard let payload = try? WorkLog.encodeEnvelope(envelope) else { return }
        let frame = Self.frame(for: payload)
        queue.async {
            for (_, conn) in self.connections where conn.state == .ready {
                conn.send(content: frame, completion: .contentProcessed { [weak self] err in
                    if err != nil {
                        conn.cancel()
                        self?.pruneCancelled()
                    }
                })
            }
            // Also fire fresh one-shot delivery to every discovered endpoint to defeat half-open zombie TCP sockets!
            for (_, endpoint) in self.discoveredEndpoints {
                self.sendOneShot(frame: frame, to: endpoint, completion: nil)
            }
        }
    }

    /// Used by background LiveActivityIntents (Watch / Lock Screen / Widget taps) so iOS waits until
    /// Bonjour discovers peers and flushes the Start/Stop/Lap packet before suspending the process.
    func flushBroadcastAsync(_ envelope: SyncEnvelope) async {
        guard let payload = try? WorkLog.encodeEnvelope(envelope) else { return }
        let frame = Self.frame(for: payload)

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            queue.async {
                if !self.started {
                    self.started = true
                    if self.deviceID.isEmpty { self.deviceID = "intent-\(UUID().uuidString.prefix(6))" }
                    self.startBrowser()
                }

                let finishLock = NSLock()
                var finished = false
                let finishOnce = {
                    finishLock.lock()
                    defer { finishLock.unlock() }
                    guard !finished else { return }
                    finished = true
                    continuation.resume()
                }

                let dispatchNow = {
                    let endpoints = Array(self.discoveredEndpoints.values)
                    for (_, conn) in self.connections where conn.state == .ready {
                        conn.send(content: frame, completion: .contentProcessed { _ in })
                    }
                    guard !endpoints.isEmpty else {
                        finishOnce()
                        return
                    }
                    let group = DispatchGroup()
                    for ep in endpoints {
                        group.enter()
                        self.sendOneShot(frame: frame, to: ep) {
                            group.leave()
                        }
                    }
                    group.notify(queue: self.queue) {
                        finishOnce()
                    }
                }

                if self.discoveredEndpoints.isEmpty {
                    // Cold background wake: give mDNS 350ms to discover Mac/iPhone on LAN
                    self.queue.asyncAfter(deadline: .now() + 0.35) {
                        dispatchNow()
                    }
                } else {
                    dispatchNow()
                }

                // Hard timeout so UI never hangs > 850ms if offline
                self.queue.asyncAfter(deadline: .now() + 0.85) {
                    finishOnce()
                }
            }
        }
    }

    private func sendOneShot(frame: Data, to endpoint: NWEndpoint, completion: (() -> Void)?) {
        let params = NWParameters.tcp
        let conn = NWConnection(to: endpoint, using: params)
        let doneLock = NSLock()
        var done = false
        let completeOnce = {
            doneLock.lock()
            defer { doneLock.unlock() }
            guard !done else { return }
            done = true
            completion?()
        }

        conn.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                conn.send(content: frame, completion: .contentProcessed { _ in
                    completeOnce()
                    // Keep alive briefly to accept any merge reply before closing one-shot socket
                    self?.receiveOneReplyThenClose(conn)
                })
            case .failed, .cancelled:
                completeOnce()
            default:
                break
            }
        }
        conn.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 2.0) {
            completeOnce()
            conn.cancel()
        }
    }

    private func receiveOneReplyThenClose(_ conn: NWConnection) {
        conn.receive(minimumIncompleteLength: 4, maximumLength: 4) { [weak self] header, _, _, err in
            guard let self = self, err == nil, let header = header, header.count == 4 else {
                conn.cancel()
                return
            }
            let length = header.withUnsafeBytes { Int(UInt32(bigEndian: $0.load(as: UInt32.self))) }
            guard length > 0, length < 10_000_000 else {
                conn.cancel()
                return
            }
            conn.receive(minimumIncompleteLength: length, maximumLength: length) { [weak self] body, _, _, _ in
                if let body = body, let envelope = WorkLog.decodeEnvelope(body) {
                    DispatchQueue.main.async {
                        self?.onEnvelopeReceived?(envelope) { _ in }
                    }
                }
                conn.cancel()
            }
        }
    }

    private func startPulseTimer() {
        pulseTimer?.cancel()
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 1.5, repeating: 1.5)
        t.setEventHandler { [weak self] in
            guard let self = self else { return }
            DispatchQueue.main.async {
                guard let env = self.currentEnvelopeProvider?(),
                      let payload = try? WorkLog.encodeEnvelope(env) else { return }
                let frame = Self.frame(for: payload)
                self.queue.async {
                    // Push on ALL ready sockets (both incoming `in-*` and outgoing `out-*`) so Mac -> iPhone
                    // works over the full-duplex socket initiated by iPhone even if Mac outbound browse is restricted!
                    for (k, conn) in self.connections where conn.state == .ready {
                        conn.send(content: frame, completion: .contentProcessed { err in
                            if err != nil {
                                conn.cancel()
                                self.connections.removeValue(forKey: k)
                            }
                        })
                    }
                    for (name, ep) in self.discoveredEndpoints {
                        let key = "out-\(name)"
                        if self.connections[key] == nil {
                            self.openPersistent(to: ep, key: key)
                        }
                    }
                }
            }
        }
        t.resume()
        pulseTimer = t
    }

    private func startListener() {
        do {
            let params = NWParameters.tcp
            let listener = try NWListener(using: params)
            listener.service = NWListener.Service(name: deviceID, type: Self.serviceType)
            listener.newConnectionHandler = { [weak self] conn in
                self?.register(connection: conn, key: "in-\(UUID().uuidString)")
            }
            listener.stateUpdateHandler = { _ in }
            listener.start(queue: queue)
            self.listener = listener
        } catch {
            NSLog("Splits PeerSync listener error: \(error)")
        }
    }

    private func startBrowser() {
        let params = NWParameters.tcp
        let browser = NWBrowser(for: .bonjour(type: Self.serviceType, domain: nil), using: params)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            self?.handleDiscovered(results)
        }
        browser.stateUpdateHandler = { _ in }
        browser.start(queue: queue)
        self.browser = browser
    }

    private func handleDiscovered(_ results: Set<NWBrowser.Result>) {
        var currentNames: Set<String> = []
        for result in results {
            if case let .service(name, _, _, _) = result.endpoint {
                guard name != deviceID, !name.hasPrefix("intent-") else { continue }
                currentNames.insert(name)
                discoveredEndpoints[name] = result.endpoint
                let key = "out-\(name)"
                if let existing = connections[key] {
                    if case .failed = existing.state {
                        existing.cancel()
                        connections.removeValue(forKey: key)
                    } else if case .cancelled = existing.state {
                        connections.removeValue(forKey: key)
                    }
                }
                if connections[key] == nil {
                    openPersistent(to: result.endpoint, key: key)
                }
            }
        }
        // Clean up endpoints that left the network
        for oldName in Array(discoveredEndpoints.keys) where !currentNames.contains(oldName) {
            discoveredEndpoints.removeValue(forKey: oldName)
            if let oldConn = connections.removeValue(forKey: "out-\(oldName)") {
                oldConn.cancel()
            }
        }
    }

    private func openPersistent(to endpoint: NWEndpoint, key: String) {
        let params = NWParameters.tcp
        let conn = NWConnection(to: endpoint, using: params)
        register(connection: conn, key: key)
    }

    private func pruneCancelled() {
        for (k, c) in connections {
            switch c.state {
            case .cancelled, .failed:
                connections.removeValue(forKey: k)
            default:
                break
            }
        }
    }

    private func register(connection: NWConnection, key: String) {
        connections[key] = connection
        connection.stateUpdateHandler = { [weak self] state in
            guard let self = self else { return }
            switch state {
            case .ready:
                self.sendInitialSnapshot(on: connection)
                self.receiveNextFrame(on: connection, key: key)
            case .failed, .cancelled:
                self.connections.removeValue(forKey: key)
            default:
                break
            }
        }
        connection.start(queue: queue)
    }

    private func sendInitialSnapshot(on connection: NWConnection) {
        DispatchQueue.main.async { [weak self] in
            guard let envelope = self?.currentEnvelopeProvider?(),
                  let payload = try? WorkLog.encodeEnvelope(envelope) else { return }
            let frame = Self.frame(for: payload)
            self?.queue.async {
                connection.send(content: frame, completion: .contentProcessed { _ in })
            }
        }
    }

    private func receiveNextFrame(on connection: NWConnection, key: String) {
        connection.receive(minimumIncompleteLength: 4, maximumLength: 4) { [weak self] header, _, isComplete, error in
            guard let self = self else { return }
            if error != nil || isComplete {
                connection.cancel()
                self.connections.removeValue(forKey: key)
                return
            }
            guard let header = header, header.count == 4 else {
                self.receiveNextFrame(on: connection, key: key)
                return
            }
            let length = header.withUnsafeBytes { ptr -> Int in
                Int(UInt32(bigEndian: ptr.load(as: UInt32.self)))
            }
            guard length > 0, length < 10_000_000 else {
                connection.cancel()
                self.connections.removeValue(forKey: key)
                return
            }
            connection.receive(minimumIncompleteLength: length, maximumLength: length) { [weak self] body, _, _, bodyErr in
                guard let self = self else { return }
                if bodyErr != nil {
                    connection.cancel()
                    self.connections.removeValue(forKey: key)
                    return
                }
                if let body = body, let envelope = WorkLog.decodeEnvelope(body) {
                    DispatchQueue.main.async {
                        self.onEnvelopeReceived?(envelope) { replyEnvelope in
                            guard let replyData = try? WorkLog.encodeEnvelope(replyEnvelope) else { return }
                            let replyFrame = Self.frame(for: replyData)
                            self.queue.async {
                                connection.send(content: replyFrame, completion: .contentProcessed { _ in })
                            }
                        }
                    }
                }
                self.receiveNextFrame(on: connection, key: key)
            }
        }
    }

    private static func frame(for payload: Data) -> Data {
        var bigEndianLen = UInt32(payload.count).bigEndian
        var data = Data(bytes: &bigEndianLen, count: 4)
        data.append(payload)
        return data
    }
}

#if os(macOS) && !WIDGET_EXTENSION
/// Bridges Splits on macOS with Apple's system-wide Focus Mode (which iCloud automatically shares
/// across Mac, iPhone, and Apple Watch when "Share Across Devices" is enabled).
enum MacFocusBridge {
    private static let queue = DispatchQueue(label: "com.aliercan.splits.macfocus", qos: .utility)
    private static let onNames = ["Splits Focus On", "Splits Odak Aç"]
    private static let offNames = ["Splits Focus Off", "Splits Odak Kapat"]

    static func syncFocus(isRunning: Bool) {
        queue.async {
            let available = installedShortcuts()
            let candidates = isRunning ? onNames : offNames
            guard let match = candidates.first(where: { available.contains($0) }) else { return }
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
            proc.arguments = ["run", match]
            proc.standardOutput = Pipe()
            proc.standardError = Pipe()
            try? proc.run()
        }
    }

    private static func installedShortcuts() -> Set<String> {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
        proc.arguments = ["list"]
        let out = Pipe()
        proc.standardOutput = out
        proc.standardError = Pipe()
        do {
            try proc.run()
            proc.waitUntilExit()
            let data = out.fileHandleForReading.readDataToEndOfFile()
            let text = String(data: data, encoding: .utf8) ?? ""
            return Set(text.split(whereSeparator: \.isNewline).map { String($0).trimmingCharacters(in: .whitespaces) })
        } catch {
            return []
        }
    }
}

#if canImport(AppIntents)
struct SplitsMacFocusFilter: SetFocusFilterIntent {
    static var title: LocalizedStringResource = "Auto-Start Splits in Focus"
    static var description: IntentDescription? = IntentDescription("Automatically starts the Splits stopwatch on Mac when Work Focus turns on.")

    @Parameter(title: "Start Stopwatch Automatically", default: true)
    var autoStart: Bool

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "Splits Stopwatch",
            subtitle: autoStart ? "Auto-starts when Focus turns on" : "Manual start"
        )
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        if autoStart {
            Store.shared.start()
        }
        return .result()
    }
}
#endif
#endif
