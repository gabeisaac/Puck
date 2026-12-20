import Foundation
import Network

enum LinkPhase: Equatable, Sendable {
    case idle
    case connecting
    case live
    case failed(String)
}

/// One TCP session to a Puck companion. Events are lines. The pairing code is the first line.
final class RemoteLink: @unchecked Sendable {
    var onPhase: ((LinkPhase) -> Void)?

    private let queue = DispatchQueue(label: "puck.link")
    private var connection: NWConnection?
    private var buffer = Data()
    private var wanted = false
    private var authed = false
    private var authRejected = false
    private var host = ""
    private var port: UInt16 = 4777
    private var code = ""
    private var pending: [String] = []
    private var pendingDX = 0
    private var pendingDY = 0
    private var moveScheduled = false
    private var attempt = 0
    private var generation = 0

    func start(host: String, port: UInt16, code: String) {
        queue.async {
            let same = self.wanted && self.authed && self.host == host && self.port == port && self.code == code
            if same { return }
            self.stopLocked()
            self.wanted = true
            self.host = host
            self.port = port
            self.code = code
            self.attempt = 0
            self.openLocked()
        }
    }

    func stop() {
        queue.async {
            self.wanted = false
            self.stopLocked()
            self.emit(.idle)
        }
    }

    func move(dx: Int, dy: Int) {
        guard dx != 0 || dy != 0 else { return }
        queue.async {
            self.pendingDX += dx
            self.pendingDY += dy
            guard !self.moveScheduled else { return }
            self.moveScheduled = true
            self.queue.asyncAfter(deadline: .now() + 0.016) {
                self.flushMoveLocked()
            }
        }
    }

    func button(_ name: String, down: Bool) {
        queue.async {
            self.flushMoveLocked()
            self.sendLocked("BTN \(name) \(down ? "down" : "up")")
        }
    }

    func click(_ name: String) {
        queue.async {
            self.flushMoveLocked()
            self.sendLocked("CLICK \(name)")
        }
    }

    func key(_ name: String, down: Bool) {
        queue.async {
            self.flushMoveLocked()
            self.sendLocked("KEY \(name) \(down ? "down" : "up")")
        }
    }

    func text(_ value: String) {
        queue.async {
            self.flushMoveLocked()
            var part = ""
            for character in value {
                if character == "\n" || character == "\r" {
                    if !part.isEmpty {
                        self.sendLocked("TEXT \(part)")
                        part = ""
                    }
                    self.sendLocked("KEY return down")
                    self.sendLocked("KEY return up")
                } else {
                    part.append(character)
                }
            }
            if !part.isEmpty {
                self.sendLocked("TEXT \(part)")
            }
        }
    }

    func scroll(dx: Int, dy: Int) {
        guard dx != 0 || dy != 0 else { return }
        queue.async {
            self.flushMoveLocked()
            self.sendLocked("SCROLL \(dx) \(dy)")
        }
    }

    private func flushMoveLocked() {
        moveScheduled = false
        let dx = pendingDX
        let dy = pendingDY
        pendingDX = 0
        pendingDY = 0
        guard dx != 0 || dy != 0 else { return }
        sendLocked("MOVE \(dx) \(dy)")
    }

    private func openLocked() {
        guard wanted else { return }
        generation += 1
        let token = generation
        authed = false
        authRejected = false
        buffer.removeAll()
        pending.removeAll()
        emit(.connecting)
        let endpoint = NWEndpoint.Host(host)
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            emit(.failed("That port is not valid."))
            return
        }
        let connection = NWConnection(host: endpoint, port: nwPort, using: .tcp)
        self.connection = connection
        connection.stateUpdateHandler = { [weak self] state in
            self?.queue.async {
                guard let self, self.generation == token else { return }
                self.handle(state, token: token)
            }
        }
        connection.start(queue: queue)
    }

    private func handle(_ state: NWConnection.State, token: Int) {
        guard generation == token else { return }
        switch state {
        case .ready:
            sendRaw("AUTH \(code)")
            receive(on: connection, token: token)
        case .failed(let error):
            fail(describe(error), token: token)
        case .waiting(let error):
            fail(describe(error), token: token)
        case .cancelled:
            break
        default:
            break
        }
    }

    private func receive(on connection: NWConnection?, token: Int) {
        connection?.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, isComplete, error in
            self?.queue.async {
                guard let self, self.generation == token, self.wanted else { return }
                if let data, !data.isEmpty {
                    self.buffer.append(data)
                    self.drain(token: token)
                }
                if let error {
                    self.fail(self.describe(error), token: token)
                    return
                }
                if isComplete {
                    if !self.authRejected {
                        self.fail("The computer closed the connection.", token: token)
                    }
                    return
                }
                self.receive(on: connection, token: token)
            }
        }
    }

    private func drain(token: Int) {
        while let newline = buffer.firstIndex(of: 10) {
            let line = buffer.prefix(upTo: newline)
            buffer.removeSubrange(...newline)
            let text = String(data: line, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !text.isEmpty else { continue }
            if text == "OK", !authed {
                authed = true
                emit(.live)
                let queued = pending
                pending.removeAll()
                for line in queued {
                    sendRaw(line)
                }
                schedulePing(token: token)
            } else if text.hasPrefix("ERR") {
                let reason = text.dropFirst(3).trimmingCharacters(in: .whitespaces)
                if reason == "bad code" {
                    authRejected = true
                    wanted = false
                    generation += 1
                    connection?.cancel()
                    emit(.failed("That code does not match."))
                }
            }
        }
    }

    private func schedulePing(token: Int) {
        queue.asyncAfter(deadline: .now() + 8) { [weak self] in
            guard let self, self.generation == token, self.wanted, self.authed else { return }
            self.sendRaw("PING")
            self.schedulePing(token: token)
        }
    }

    private func sendLocked(_ line: String) {
        guard !line.contains("\n") else { return }
        if authed {
            sendRaw(line)
        } else if wanted {
            if pending.count < 80 {
                pending.append(line)
            }
        }
    }

    private func sendRaw(_ line: String) {
        guard let data = (line + "\n").data(using: .utf8) else { return }
        connection?.send(content: data, completion: .contentProcessed { _ in })
    }

    private func fail(_ message: String, token: Int) {
        guard wanted, generation == token else { return }
        generation += 1
        authed = false
        connection?.cancel()
        connection = nil
        emit(.failed(message))
        attempt += 1
        let delay = min(1.2 + Double(attempt) * 0.4, 6)
        queue.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.wanted else { return }
            self.openLocked()
        }
    }

    private func stopLocked() {
        authed = false
        authRejected = false
        connection?.cancel()
        connection = nil
        pending.removeAll()
        pendingDX = 0
        pendingDY = 0
        buffer.removeAll()
    }

    private func emit(_ phase: LinkPhase) {
        let callback = onPhase
        DispatchQueue.main.async {
            callback?(phase)
        }
    }

    private func describe(_ error: NWError) -> String {
        let raw = String(describing: error)
        if raw.localizedCaseInsensitiveContains("local network") || raw.contains("EPERM") {
            return "Allow Puck on the local network in Settings."
        }
        switch error {
        case .posix(let code):
            switch code {
            case .ECONNREFUSED:
                return "Puck is not running on that computer."
            case .ETIMEDOUT, .ENETUNREACH, .EHOSTUNREACH, .ENETDOWN:
                return "The phone cannot reach that address."
            case .ECONNRESET:
                return "The computer closed the connection."
            default:
                return "Could not connect."
            }
        case .dns:
            return "That address could not be found."
        default:
            return "Could not connect."
        }
    }
}
