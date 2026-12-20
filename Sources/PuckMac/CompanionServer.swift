import Foundation
import Network

enum PairingCode {
    static let alphabet = Array("23456789abcdefghjkmnpqrstuvwxyz")

    static var current: String {
        let url = fileURL
        if let existing = try? String(contentsOf: url, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !existing.isEmpty {
            return existing
        }
        let code = String((0..<8).map { _ in alphabet.randomElement() ?? "a" })
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data(code.utf8).write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        return code
    }

    private static var fileURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Puck", isDirectory: true)
            .appendingPathComponent("code")
    }
}

enum LocalAddresses {
    static func current() -> [String] {
        var found: [String] = []
        var pointer: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&pointer) == 0, let first = pointer else { return [] }
        defer { freeifaddrs(first) }
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let interface = cursor {
            defer { cursor = interface.pointee.ifa_next }
            guard let address = interface.pointee.ifa_addr, address.pointee.sa_family == UInt8(AF_INET) else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let length = socklen_t(address.pointee.sa_len)
            guard getnameinfo(address, length, &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let ip = String(cString: host)
            let name = String(cString: interface.pointee.ifa_name)
            if ip == "127.0.0.1" { continue }
            if name.hasPrefix("en") || ip.hasPrefix("100.") {
                if !found.contains(ip) { found.append(ip) }
            }
        }
        return found
    }
}

/// The same line protocol the iPhone speaks to the Linux companion.
final class CompanionServer {
    static let shared = CompanionServer()
    static let port: UInt16 = 4777

    private let queue = DispatchQueue(label: "puck.mac.server")
    private let input = MacInput()
    private var listener: NWListener?
    private var active: NWConnection?
    private let code = PairingCode.current

    private(set) var listening = false
    private(set) var problem: String?
    var onChange: (() -> Void)?

    func start() {
        queue.async {
            do {
                let listener = try NWListener(using: .tcp, on: NWEndpoint.Port(rawValue: Self.port)!)
                listener.stateUpdateHandler = { [weak self] state in
                    self?.queue.async { self?.handle(state) }
                }
                listener.newConnectionHandler = { [weak self] connection in
                    self?.queue.async { self?.accept(connection) }
                }
                listener.start(queue: self.queue)
                self.listener = listener
            } catch {
                self.problem = "Port \(Self.port) is not available."
                self.publish()
            }
        }
    }

    private func handle(_ state: NWListener.State) {
        switch state {
        case .ready:
            listening = true
            problem = nil
        case .failed:
            listening = false
            problem = "Port \(Self.port) is already in use."
        default:
            break
        }
        publish()
    }

    private func accept(_ connection: NWConnection) {
        active?.cancel()
        inputOnMain { $0.releaseAll() }
        active = connection
        let session = Session(code: code)
        connection.stateUpdateHandler = { [weak self] state in
            if case .failed = state {
                self?.queue.async {
                    guard self?.active === connection else { return }
                    self?.finish(connection)
                }
            }
        }
        connection.start(queue: queue)
        receive(connection, session: session, buffer: Data())
    }

    private func receive(_ connection: NWConnection, session: Session, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, isComplete, error in
            self?.queue.async {
                guard let self, self.active === connection else { return }
                var buffer = buffer
                if let data, !data.isEmpty { buffer.append(data) }
                let rejected = self.drain(buffer: &buffer, session: session, connection: connection)
                if rejected || isComplete || error != nil {
                    self.finish(connection)
                    return
                }
                self.receive(connection, session: session, buffer: buffer)
            }
        }
    }

    private func drain(buffer: inout Data, session: Session, connection: NWConnection) -> Bool {
        while let newline = buffer.firstIndex(of: 10) {
            let line = buffer.prefix(upTo: newline)
            buffer.removeSubrange(...newline)
            let text = String(data: line, encoding: .utf8) ?? ""
            session.feed(text)
            for reply in session.out {
                if let data = (reply + "\n").data(using: .utf8) {
                    connection.send(content: data, completion: .contentProcessed { _ in })
                }
            }
            session.out.removeAll()
            if session.rejected { return true }
        }
        return false
    }

    private func finish(_ connection: NWConnection) {
        guard active === connection else { return }
        inputOnMain { $0.releaseAll() }
        connection.cancel()
        active = nil
    }

    private func inputOnMain(_ body: @escaping (MacInput) -> Void) {
        let input = self.input
        DispatchQueue.main.async {
            body(input)
        }
    }

    private func publish() {
        let callback = onChange
        DispatchQueue.main.async { callback?() }
    }
}

private final class Session {
    let code: String
    var authed = false
    var rejected = false
    var out: [String] = []
    private let input: (String) -> Void

    init(code: String) {
        self.code = code
        let performer = CompanionServer.shared
        self.input = { line in performer.perform(line) }
    }

    func feed(_ rawLine: String) {
        var raw = rawLine
        if raw.hasSuffix("\r") { raw.removeLast() }
        if raw.isEmpty { return }
        if raw.count > 2000 {
            out.append("ERR too long")
            return
        }
        if !authed {
            let token = raw.hasPrefix("AUTH ") ? String(raw.dropFirst(5)) : ""
            if !token.isEmpty, codesMatch(token, code) {
                authed = true
                out.append("OK")
            } else {
                rejected = true
                out.append("ERR bad code")
            }
            return
        }
        if raw == "PING" {
            out.append("PONG")
            return
        }
        input(raw)
    }

    private func codesMatch(_ got: String, _ expected: String) -> Bool {
        guard got.count == expected.count, let a = got.data(using: .utf8), let b = expected.data(using: .utf8) else {
            return false
        }
        return a.withUnsafeBytes { left in
            b.withUnsafeBytes { right in
                guard let leftBase = left.baseAddress, let rightBase = right.baseAddress else { return false }
                return memcmp(leftBase, rightBase, left.count) == 0
            }
        }
    }
}

private let buttons: Set<String> = ["left", "right", "middle"]
private let keys: Set<String> = [
    "left", "right", "up", "down", "escape", "return", "space", "backspace", "tab", "delete",
    "pause", "volumeup", "volumedown", "mute", "fullscreen", "ctrl", "alt", "shift", "super"
]

extension CompanionServer {
    fileprivate func perform(_ raw: String) {
        if raw.hasPrefix("TEXT ") {
            let text = String(raw.dropFirst(5))
            DispatchQueue.main.async { self.input.type(text) }
            return
        }
        let parts = raw.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        guard let kind = parts.first else { return }
        switch kind {
        case "MOVE" where parts.count == 3:
            guard let dx = delta(parts[1]), let dy = delta(parts[2]) else { return }
            DispatchQueue.main.async { self.input.move(dx: dx, dy: dy) }
        case "BTN" where parts.count == 3 && buttons.contains(parts[1]) && (parts[2] == "down" || parts[2] == "up"):
            let down = parts[2] == "down"
            DispatchQueue.main.async { self.input.button(parts[1], down: down) }
        case "CLICK" where parts.count == 2 && buttons.contains(parts[1]):
            DispatchQueue.main.async { self.input.click(parts[1]) }
        case "KEY" where parts.count == 3 && keys.contains(parts[1]) && (parts[2] == "down" || parts[2] == "up"):
            let down = parts[2] == "down"
            DispatchQueue.main.async { self.input.key(parts[1], down: down) }
        case "SCROLL" where parts.count == 3:
            guard let dx = delta(parts[1]), let dy = delta(parts[2]) else { return }
            DispatchQueue.main.async { self.input.scroll(dx: dx, dy: dy) }
        default:
            break
        }
    }

    private func delta(_ text: String) -> Int? {
        guard let value = Int(text), (-4000...4000).contains(value) else { return nil }
        return value
    }
}
