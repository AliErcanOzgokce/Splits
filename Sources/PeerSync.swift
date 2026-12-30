#if !WIDGET_EXTENSION
import Foundation
import Network
#if os(macOS) && canImport(AppIntents)
import AppIntents
#endif

/// Zero-configuration Apple Continuity-style LAN sync (`_splits._tcp` over Bonjour).
/// Automatically discovers sibling Mac and iPhone instances on the same Wi-Fi or Personal Hotspot
/// and keeps active stopwatch time, laps, and GitHub history in lockstep without accounts or servers.
final class PeerSyncEngine {
    static let shared = PeerSyncEngine()
    private static let serviceType = "_splits._tcp"

    private let queue = DispatchQueue(label: "com.aliercan.splits.peersync", qos: .userInitiated)
    private var listener: NWListener?
    private var browser: NWBrowser?
    private var connections: [String: NWConnection] = [:]
    private var activePeerEndpoints: Set<String> = []
    private var deviceID: String = ""
    private var started = false

    var onEnvelopeReceived: ((SyncEnvelope, @escaping (SyncEnvelope) -> Void) -> Void)?
    var currentEnvelopeProvider: (() -> SyncEnvelope?)?

    private init() {}

    func start(deviceID: String) {
        queue.async {
            guard !self.started else { return }
            self.started = true
            self.deviceID = deviceID
            self.startListener()
            self.startBrowser()
        }
    }

    func broadcast(_ envelope: SyncEnvelope) {
        guard let payload = try? WorkLog.encodeEnvelope(envelope) else { return }
        let frame = Self.frame(for: payload)
        queue.async {
            for (_, conn) in self.connections where conn.state == .ready {
                conn.send(content: frame, completion: .contentProcessed { _ in })
            }
        }
    }

    private func startListener() {
        do {
            let params = NWParameters.tcp
            params.includePeerToPeer = true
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
        params.includePeerToPeer = true
        let browser = NWBrowser(for: .bonjour(type: Self.serviceType, domain: nil), using: params)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            self?.connectToDiscovered(results)
        }
        browser.stateUpdateHandler = { _ in }
        browser.start(queue: queue)
        self.browser = browser
    }

    private func connectToDiscovered(_ results: Set<NWBrowser.Result>) {
        for result in results {
            if case let .service(name, _, _, _) = result.endpoint {
                guard name != deviceID else { continue }
                // Deterministic tie-breaker prevents duplicate parallel sockets, while still reconnecting if absent.
                let endpointKey = "out-\(name)"
                guard connections[endpointKey] == nil else { continue }
                let params = NWParameters.tcp
                params.includePeerToPeer = true
                let conn = NWConnection(to: result.endpoint, using: params)
                activePeerEndpoints.insert(endpointKey)
                register(connection: conn, key: endpointKey)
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
                self.activePeerEndpoints.remove(key)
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

#if os(macOS)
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
/// Allows macOS System Settings > Focus > Work > Focus Filters to auto-start Splits on Mac too.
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
#endif
