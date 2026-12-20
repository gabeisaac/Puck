import SwiftUI

enum AppAppearance: String, Codable, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }
}

struct Computer: Identifiable, Codable, Equatable {
    var id: UUID
    var name: String
    var host: String
    var port: Int
    var code: String
}

struct AppSettings: Codable, Equatable {
    var appearance: AppAppearance
    var pointerSpeed: Double

    static let initial = AppSettings(appearance: .system, pointerSpeed: PointerSpeed.balanced)
}

private struct SavedState: Codable {
    var computers: [Computer]
    var settings: AppSettings
}

@MainActor
final class PhoneModel: ObservableObject {
    @Published var computers: [Computer] = []
    @Published var settings: AppSettings = .initial
    @Published var interfaceScheme: ColorScheme = .light
    @Published var linkPhase: LinkPhase = .idle

    let link = RemoteLink()
    private var heldKeys: Set<String> = []
    private var heldButtons: Set<String> = []
    private var wheelX: CGFloat = 0
    private var wheelY: CGFloat = 0

    init() {
        link.onPhase = { [weak self] phase in
            DispatchQueue.main.async {
                self?.linkPhase = phase
            }
        }
        load()
        interfaceScheme = Self.scheme(for: settings.appearance)
    }

    func refreshSystemAppearance() {
        guard settings.appearance == .system else { return }
        interfaceScheme = Self.scheme(for: .system)
    }

    func setAppearance(_ appearance: AppAppearance) {
        settings.appearance = appearance
        interfaceScheme = Self.scheme(for: appearance)
        save()
    }

    func setPointerSpeed(_ speed: Double) {
        settings.pointerSpeed = min(PointerSpeed.fast, max(PointerSpeed.slow, speed))
        save()
    }

    func add(_ computer: Computer) {
        computers.append(computer)
        save()
    }

    func update(_ computer: Computer) {
        guard let index = computers.firstIndex(where: { $0.id == computer.id }) else { return }
        computers[index] = computer
        save()
    }

    func remove(_ computer: Computer) {
        computers.removeAll { $0.id == computer.id }
        save()
    }

    func move(_ computer: Computer, by offset: Int) {
        guard let index = computers.firstIndex(where: { $0.id == computer.id }) else { return }
        let next = index + offset
        guard computers.indices.contains(next) else { return }
        computers.swapAt(index, next)
        save()
    }

    func connect(_ computer: Computer) {
        wheelX = 0
        wheelY = 0
        link.start(host: computer.host, port: UInt16(computer.port), code: computer.code)
    }

    func disconnect() {
        releaseHeld()
        link.stop()
    }

    func nudge(dx: CGFloat, dy: CGFloat) {
        let scale = settings.pointerSpeed
        link.move(dx: Int((dx * scale).rounded()), dy: Int((dy * scale).rounded()))
    }

    func scroll(dx: CGFloat, dy: CGFloat) {
        let step: CGFloat = 36
        wheelX += dx
        wheelY += -dy
        var notchesX = 0
        var notchesY = 0
        while wheelX >= step {
            wheelX -= step
            notchesX += 1
        }
        while wheelX <= -step {
            wheelX += step
            notchesX -= 1
        }
        while wheelY >= step {
            wheelY -= step
            notchesY += 1
        }
        while wheelY <= -step {
            wheelY += step
            notchesY -= 1
        }
        link.scroll(dx: notchesX, dy: notchesY)
    }

    func buttonDown(_ name: String) {
        heldButtons.insert(name)
        link.button(name, down: true)
    }

    func buttonUp(_ name: String) {
        guard heldButtons.remove(name) != nil else { return }
        link.button(name, down: false)
    }

    func click(_ name: String) {
        link.click(name)
    }

    func keyDown(_ name: String) {
        heldKeys.insert(name)
        link.key(name, down: true)
    }

    func keyUp(_ name: String) {
        guard heldKeys.remove(name) != nil else { return }
        link.key(name, down: false)
    }

    func keyTap(_ name: String) {
        link.key(name, down: true)
        link.key(name, down: false)
    }

    func type(_ text: String) {
        link.text(text)
    }

    func releaseHeld() {
        for name in heldButtons {
            link.button(name, down: false)
        }
        for name in heldKeys {
            link.key(name, down: false)
        }
        heldButtons.removeAll()
        heldKeys.removeAll()
    }

    var statusText: String {
        switch linkPhase {
        case .idle:
            return "Not connected"
        case .connecting:
            return "Connecting…"
        case .live:
            return "Connected"
        case .failed(let message):
            return message
        }
    }

    private func load() {
        guard let data = try? Data(contentsOf: storeURL),
              let saved = try? JSONDecoder().decode(SavedState.self, from: data) else { return }
        computers = saved.computers
        settings = saved.settings
        settings.pointerSpeed = min(PointerSpeed.fast, max(PointerSpeed.slow, settings.pointerSpeed))
    }

    private func save() {
        let saved = SavedState(computers: computers, settings: settings)
        guard let data = try? JSONEncoder().encode(saved) else { return }
        try? FileManager.default.createDirectory(at: storeURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: storeURL, options: .atomic)
    }

    private var storeURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Puck", isDirectory: true)
            .appendingPathComponent("state.json")
    }

    private static func scheme(for appearance: AppAppearance) -> ColorScheme {
        switch appearance {
        case .light:
            return .light
        case .dark:
            return .dark
        case .system:
            return UIScreen.main.traitCollection.userInterfaceStyle == .dark ? .dark : .light
        }
    }
}

struct DraftProblem: Error {
    var message: String
}

enum PointerSpeed {
    /// A short drag. The left end of the slider.
    static let slow = 1.0
    /// The previous fastest speed. This sits in the middle.
    static let balanced = 4.0
    /// A drag that can cross a large screen. The right end of the slider.
    static let fast = 16.0

    static func position(for speed: Double) -> Double {
        let clamped = min(fast, max(slow, speed))
        return log(clamped / slow) / log(fast / slow)
    }

    static func value(for position: Double) -> Double {
        let t = min(1, max(0, position))
        return slow * pow(fast / slow, t)
    }
}

enum ComputerDraft {
    static func make(name: String, host: String, port: String, code: String, id: UUID = UUID()) -> Result<Computer, DraftProblem> {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var trimmedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        var portText = port.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedCode = code.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedHost.contains("://") {
            return .failure(DraftProblem(message: "Use the address, without http."))
        }
        if let slash = trimmedHost.firstIndex(of: "/") {
            trimmedHost = String(trimmedHost[..<slash])
        }
        if portText.isEmpty, let colon = trimmedHost.lastIndex(of: ":"), !trimmedHost.contains("]") {
            let maybePort = trimmedHost[trimmedHost.index(after: colon)...]
            if Int(maybePort) != nil {
                portText = String(maybePort)
                trimmedHost = String(trimmedHost[..<colon])
            }
        }
        if portText.isEmpty { portText = "4777" }
        guard !trimmedHost.isEmpty, !trimmedHost.contains(" ") else {
            return .failure(DraftProblem(message: "Enter the computer's address."))
        }
        guard let portNumber = Int(portText), (1...65535).contains(portNumber) else {
            return .failure(DraftProblem(message: "Port has to be from 1 to 65535."))
        }
        guard !trimmedCode.isEmpty, !trimmedCode.contains(" ") else {
            return .failure(DraftProblem(message: "Enter the pairing code from that computer."))
        }
        let display = trimmedName.isEmpty ? trimmedHost : trimmedName
        return .success(Computer(id: id, name: display, host: trimmedHost, port: portNumber, code: trimmedCode))
    }
}
