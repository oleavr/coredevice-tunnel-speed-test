import SwiftUI
import Network

@MainActor
final class MultiTCPServer: ObservableObject {
    @Published var records: [TransferRecord] = []
    @Published var listeners: [PerInterfaceListener] = []
    @Published var statusLine: String = "Idle"

    private lazy var monitor: UtunMonitorObjC = {
        UtunMonitorObjC { [weak self] in
            Task { @MainActor in self?.refresh() }
        }
    }()

    private let sinkPort: NWEndpoint.Port = .init(rawValue: 5050)!
    private let sourcePort: NWEndpoint.Port = .init(rawValue: 5051)!

    init() {
        monitor.start()
        refresh()
    }

    @MainActor
    func refresh() {
        let found = Set(TunInterfaceFinder.findAll())
        let existing = Set(listeners.map { $0.iface })

        for iface in found.subtracting(existing) {
            let l = PerInterfaceListener(
                iface: iface,
                sinkPort: sinkPort,
                sourcePort: sourcePort
            ) { [weak self] rec in
                self?.records.insert(rec, at: 0)
            }
            listeners.append(l)
            l.start()
        }

        let removed = listeners.filter { !found.contains($0.iface) }
        removed.forEach { $0.stop() }
        listeners.removeAll { l in removed.contains(where: { $0.id == l.id }) }

        statusLine = listeners.isEmpty
            ? "No utun ::1 interfaces"
            : "Active listeners: \(listeners.count)"
    }

    func stopListener(id: String) {
        guard let idx = listeners.firstIndex(where: { $0.id == id }) else { return }
        listeners[idx].stop()
        listeners.remove(at: idx)
        statusLine = listeners.isEmpty ? "Stopped" : "Active listeners: \(listeners.count)"
    }

    func stopAll() {
        listeners.forEach { $0.stop() }
        listeners.removeAll()
        statusLine = "Stopped"
    }

    func clearLog() { records.removeAll() }
}

final class PerInterfaceListener: ObservableObject, Identifiable {
    let id: String
    let iface: TunIPv6
    let sinkPort: NWEndpoint.Port
    let sourcePort: NWEndpoint.Port

    @Published var status: String = "Idle"
    @Published var isListening: Bool = false

    private var sinkListener: NWListener?
    private var sourceListener: NWListener?
    private let queue = DispatchQueue(label: "PerIface.\(UUID().uuidString)")
    private let onRecord: (TransferRecord) -> Void

    private var inflight = 0
    private let inflightLock = NSLock()
    private func incInflight() { inflightLock.lock(); inflight += 1; inflightLock.unlock() }
    private func decInflight() { inflightLock.lock(); inflight = max(0, inflight - 1); inflightLock.unlock() }
    private func hasInflight() -> Bool { inflightLock.lock(); defer { inflightLock.unlock() }; return inflight > 0 }

    init(iface: TunIPv6,
         sinkPort: NWEndpoint.Port,
         sourcePort: NWEndpoint.Port,
         onRecord: @escaping (TransferRecord) -> Void) {
        self.id = iface.name
        self.iface = iface
        self.sinkPort = sinkPort
        self.sourcePort = sourcePort
        self.onRecord = onRecord
    }

    func start() {
        startSink()
        startSource()
    }

    func stop() {
        sinkListener?.cancel(); sinkListener = nil
        sourceListener?.cancel(); sourceListener = nil
        DispatchQueue.main.async {
            self.isListening = false
            self.status = "Stopped"
        }
    }

    private func startSink() {
        guard sinkListener == nil else { return }
        do {
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            params.requiredLocalEndpoint = .hostPort(host: .ipv6(iface.ipAddr), port: sinkPort)

            let l = try NWListener(using: params)
            sinkListener = l

            l.stateUpdateHandler = { [weak self] st in
                guard let self else { return }
                DispatchQueue.main.async {
                    switch st {
                    case .ready:
                        self.isListening = true
                        self.status = "Listening (sink: \(self.sinkPort.rawValue), source: \(self.sourcePort.rawValue))"
                    case .waiting(let e):
                        self.status = "Waiting: \(e.localizedDescription)"
                    case .failed(let e):
                        self.status = "Failed: \(e.localizedDescription)"
                        self.sinkListener?.cancel(); self.sinkListener = nil
                    case .cancelled:
                        self.status = "Stopped"
                        self.sinkListener = nil
                    default: break
                    }
                }
            }

            l.newConnectionHandler = { [weak self] conn in
                self?.handleSink(conn)
            }

            l.start(queue: queue)
        } catch {
            DispatchQueue.main.async { self.status = "Sink error: \(error.localizedDescription)" }
        }
    }

    private struct Acc { var total = 0; var start: CFAbsoluteTime?; var end: CFAbsoluteTime? }

    private func handleSink(_ c: NWConnection) {
        incInflight()
        c.stateUpdateHandler = { [weak self] st in
            if case .ready = st { self?.recvAll(c) }
            if case .failed = st { self?.decInflight() }
        }
        c.start(queue: queue)
    }

    private func recvAll(_ c: NWConnection) {
        var acc = Acc()
        func loop() {
            c.receive(minimumIncompleteLength: 1, maximumLength: 64*1024) { [weak self] data,_,done,err in
                guard let self = self else { return }
                if let err = err { self.finishSink(c, &acc, reason: "Error: \(err.localizedDescription)"); return }
                if let d = data, !d.isEmpty {
                    if acc.start == nil { acc.start = CFAbsoluteTimeGetCurrent() }
                    acc.total += d.count
                }
                if done { self.finishSink(c, &acc, reason: "EOF"); return }
                loop()
            }
        }
        loop()
    }

    private func finishSink(_ c: NWConnection, _ acc: inout Acc, reason: String) {
        acc.end = CFAbsoluteTimeGetCurrent()
        c.cancel()
        let dur = max(0.000_001, (acc.end ?? .init()) - (acc.start ?? .init()))
        let mbps = (Double(acc.total) / 1_000_000.0) / dur
        let rec = TransferRecord(
            when: Date(),
            peer: "\(iface.ipDisplay):\(sinkPort.rawValue) [recv, \(reason)]",
            bytes: acc.total,
            duration: dur,
            mbps: mbps
        )
        let deliver = onRecord
        DispatchQueue.main.async { deliver(rec) }
        decInflight()
    }

    private func startSource() {
        guard sourceListener == nil else { return }
        do {
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            params.requiredLocalEndpoint = .hostPort(host: .ipv6(iface.ipAddr), port: sourcePort)

            let l = try NWListener(using: params)
            sourceListener = l

            l.stateUpdateHandler = { [weak self] st in
                guard let self else { return }
                DispatchQueue.main.async {
                    switch st {
                    case .ready:
                        self.isListening = true
                        self.status = "Listening (sink: \(self.sinkPort.rawValue), source: \(self.sourcePort.rawValue))"
                    case .waiting(let e):
                        self.status = "Waiting: \(e.localizedDescription)"
                    case .failed(let e):
                        self.status = "Failed: \(e.localizedDescription)"
                        self.sourceListener?.cancel(); self.sourceListener = nil
                    case .cancelled:
                        self.status = "Stopped"
                        self.sourceListener = nil
                    default: break
                    }
                }
            }

            l.newConnectionHandler = { [weak self] conn in
                self?.handleSource(conn)
            }

            l.start(queue: queue)
        } catch {
            DispatchQueue.main.async { self.status = "Source error: \(error.localizedDescription)" }
        }
    }

    private func handleSource(_ c: NWConnection) {
        incInflight()

        let chunk = Data(repeating: 0, count: 64 * 1024)
        let totalBytes = 64 * 1024 * 1024
        var sent = 0
        let t0 = CFAbsoluteTimeGetCurrent()

        func sendNext() {
            let remaining = totalBytes - sent
            if remaining <= 0 {
                c.send(content: nil,
                       contentContext: .finalMessage,
                       isComplete: true,
                       completion: .contentProcessed { [weak self] err in
                    guard let self = self else { return }
                    let t1 = CFAbsoluteTimeGetCurrent()
                    let dur = max(0.000_001, t1 - t0)
                    let mbps = (Double(totalBytes) / 1_000_000.0) / dur
                    var peer = "\(self.iface.ipDisplay):\(self.sourcePort.rawValue) [send]"
                    let ep = c.endpoint
                    if case let .hostPort(h, p) = ep {
                        peer += " → \(h.debugDescription):\(p.rawValue)"
                    }
                    let rec = TransferRecord(
                        when: Date(),
                        peer: peer,
                        bytes: totalBytes,
                        duration: dur,
                        mbps: mbps
                    )
                    let deliver = self.onRecord
                    DispatchQueue.main.async { deliver(rec) }
                    c.cancel()
                    self.decInflight()
                })
                return
            }

            let sz = min(chunk.count, remaining)
            c.send(content: sz == chunk.count ? chunk : chunk.prefix(sz),
                   completion: .contentProcessed { [weak self] err in
                guard let self = self else { return }
                if let err = err {
                    let t1 = CFAbsoluteTimeGetCurrent()
                    let dur = max(0.000_001, t1 - t0)
                    let mbps = (Double(sent) / 1_000_000.0) / dur
                    var peer = "\(self.iface.ipDisplay):\(self.sourcePort.rawValue) [send]"
                    let ep = c.endpoint
                    if case let .hostPort(h, p) = ep {
                        peer += " → \(h.debugDescription):\(p.rawValue)"
                    }
                    let rec = TransferRecord(when: Date(), peer: peer, bytes: sent, duration: dur, mbps: mbps)
                    let deliver = self.onRecord
                    DispatchQueue.main.async { deliver(rec) }
                    c.cancel()
                    self.decInflight()
                    return
                }
                sent += sz
                sendNext()
            })
        }

        c.stateUpdateHandler = { st in
            if case .ready = st { sendNext() }
        }
        c.start(queue: queue)
    }
}
