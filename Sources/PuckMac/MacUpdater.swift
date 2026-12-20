import AppKit
import Foundation

enum MacUpdateError: LocalizedError {
    case unreachable
    case noMacDownload
    case needsApplicationsFolder
    case couldNotInstall

    var errorDescription: String? {
        switch self {
        case .unreachable:
            return "Could not check for updates. Try again."
        case .noMacDownload:
            return "The latest release has no Mac download."
        case .needsApplicationsFolder:
            return "Move Puck to the Applications folder, then check again."
        case .couldNotInstall:
            return "The download could not be installed."
        }
    }
}

struct AppRelease: Equatable {
    var version: String
    var assetURL: URL
}

enum AppUpdate {
    static let macAssetName = "Puck-mac.zip"
    static let metadataURL = URL(string: "https://api.github.com/repos/gabeisaac/Puck/releases/latest")!

    static func isNewer(_ remote: String, than current: String) -> Bool {
        guard let remoteParts = components(remote), let currentParts = components(current) else { return false }
        let count = max(remoteParts.count, currentParts.count)
        for index in 0..<count {
            let remotePart = index < remoteParts.count ? remoteParts[index] : 0
            let currentPart = index < currentParts.count ? currentParts[index] : 0
            if remotePart != currentPart { return remotePart > currentPart }
        }
        return false
    }

    static func sameVersion(_ left: String, _ right: String) -> Bool {
        guard let leftParts = components(left), let rightParts = components(right) else { return false }
        let count = max(leftParts.count, rightParts.count)
        for index in 0..<count {
            let leftPart = index < leftParts.count ? leftParts[index] : 0
            let rightPart = index < rightParts.count ? rightParts[index] : 0
            if leftPart != rightPart { return false }
        }
        return true
    }

    static func allowsMetadataHost(_ host: String) -> Bool {
        host.lowercased() == "api.github.com"
    }

    static func allowsDownloadHost(_ host: String) -> Bool {
        switch host.lowercased() {
        case "github.com", "release-assets.githubusercontent.com", "objects.githubusercontent.com":
            return true
        default:
            return false
        }
    }

    static func macRelease(from data: Data) throws -> AppRelease {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw MacUpdateError.unreachable
        }
        if (root["draft"] as? Bool) == true || (root["prerelease"] as? Bool) == true {
            throw MacUpdateError.noMacDownload
        }
        guard let tag = (root["tag_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              components(tag) != nil else {
            throw MacUpdateError.unreachable
        }
        let version = tag.first == "v" || tag.first == "V" ? String(tag.dropFirst()) : tag
        guard let assets = root["assets"] as? [[String: Any]] else {
            throw MacUpdateError.noMacDownload
        }
        for asset in assets {
            guard (asset["name"] as? String) == macAssetName,
                  let raw = asset["browser_download_url"] as? String,
                  let url = acceptedAssetURL(raw, tag: tag) else {
                continue
            }
            return AppRelease(version: version, assetURL: url)
        }
        throw MacUpdateError.noMacDownload
    }

    static func components(_ version: String) -> [Int]? {
        var text = version.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.first == "v" || text.first == "V" { text.removeFirst() }
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...4).contains(parts.count) else { return nil }
        var numbers: [Int] = []
        for part in parts {
            guard !part.isEmpty, part.allSatisfy(\.isNumber), let value = Int(part) else { return nil }
            if part.count > 1, part.hasPrefix("0") { return nil }
            numbers.append(value)
        }
        return numbers
    }

    static func acceptedAssetURL(_ raw: String, tag: String) -> URL? {
        guard let url = URL(string: raw),
              url.scheme == "https",
              url.host?.lowercased() == "github.com",
              url.user == nil,
              url.password == nil,
              url.query == nil else {
            return nil
        }
        let parts = url.path.split(separator: "/").map(String.init)
        guard parts.count == 6,
              parts[0] == "gabeisaac",
              parts[1] == "Puck",
              parts[2] == "releases",
              parts[3] == "download",
              parts[4] == tag,
              parts[5] == macAssetName else {
            return nil
        }
        return url
    }
}

final class MacUpdater {
    static let shared = MacUpdater()

    private(set) var offer: AppRelease?
    private(set) var installing = false
    var onChange: (() -> Void)?

    private let session: URLSession
    private let redirectGate = UpdateRedirectGate()
    private var timer: Timer?
    private var lastCheck: Date?
    private var lastSucceeded = false

    private init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 120
        session = URLSession(configuration: configuration, delegate: redirectGate, delegateQueue: nil)
    }

    func start() {
        guard timer == nil else { return }
        checkQuietly()
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            DispatchQueue.main.async {
                self?.checkIfDue()
            }
        }
    }

    func confirmAndInstall() {
        guard !installing, let release = offer else { return }
        let alert = NSAlert()
        alert.messageText = "Install Puck \(release.version)?"
        alert.informativeText = "Puck downloads it, installs it, and restarts. macOS may ask again for permission to control this Mac."
        alert.addButton(withTitle: "Install")
        alert.addButton(withTitle: "Cancel")
        alert.alertStyle = .informational
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        install(release)
    }

    private func checkIfDue() {
        guard !installing else { return }
        let wait: TimeInterval = lastSucceeded ? 24 * 60 * 60 : 60 * 60
        if let lastCheck, Date().timeIntervalSince(lastCheck) < wait { return }
        checkQuietly()
    }

    private func checkQuietly() {
        lastCheck = Date()
        Task {
            do {
                let release = try await fetchRelease()
                lastSucceeded = true
                let current = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
                offer = AppUpdate.isNewer(release.version, than: current) ? release : nil
            } catch {
                lastSucceeded = false
            }
            DispatchQueue.main.async { self.onChange?() }
        }
    }

    private func install(_ release: AppRelease) {
        installing = true
        onChange?()
        Task {
            do {
                let zip = try await download(release.assetURL)
                let app = try unpack(zip: zip, expectedVersion: release.version)
                try launchReplacement(app)
                DispatchQueue.main.async { NSApp.terminate(nil) }
            } catch {
                DispatchQueue.main.async {
                    self.installing = false
                    let alert = NSAlert()
                    alert.messageText = (error as? LocalizedError)?.errorDescription ?? MacUpdateError.couldNotInstall.localizedDescription
                    alert.addButton(withTitle: "OK")
                    alert.runModal()
                    self.onChange?()
                }
            }
        }
    }

    private func fetchRelease() async throws -> AppRelease {
        var request = URLRequest(url: AppUpdate.metadataURL)
        request.setValue("Puck", forHTTPHeaderField: "User-Agent")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse,
              http.statusCode == 200,
              let host = http.url?.host,
              AppUpdate.allowsMetadataHost(host) else {
            throw MacUpdateError.unreachable
        }
        return try AppUpdate.macRelease(from: data)
    }

    private func download(_ url: URL) async throws -> URL {
        var request = URLRequest(url: url)
        request.setValue("Puck", forHTTPHeaderField: "User-Agent")
        let (file, response) = try await session.download(for: request)
        guard let http = response as? HTTPURLResponse,
              http.statusCode == 200,
              let host = http.url?.host,
              AppUpdate.allowsDownloadHost(host) else {
            throw MacUpdateError.couldNotInstall
        }
        let kept = FileManager.default.temporaryDirectory.appendingPathComponent("Puck-update-\(UUID().uuidString).zip")
        try FileManager.default.moveItem(at: file, to: kept)
        let size = (try? FileManager.default.attributesOfItem(atPath: kept.path)[.size] as? Int) ?? 0
        guard size > 20_000, size < 100_000_000 else { throw MacUpdateError.couldNotInstall }
        return kept
    }

    private func unpack(zip: URL, expectedVersion: String) throws -> URL {
        let destination = Bundle.main.bundleURL
        if destination.path.contains("/AppTranslocation/") || !FileManager.default.isWritableFile(atPath: destination.deletingLastPathComponent().path) {
            throw MacUpdateError.needsApplicationsFolder
        }
        let unpacked = FileManager.default.temporaryDirectory.appendingPathComponent("Puck-update-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: unpacked, withIntermediateDirectories: true)
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-xk", zip.path, unpacked.path]
        try ditto.run()
        ditto.waitUntilExit()
        guard ditto.terminationStatus == 0 else { throw MacUpdateError.couldNotInstall }
        let app = unpacked.appendingPathComponent("Puck.app")
        let executable = app.appendingPathComponent("Contents/MacOS/Puck")
        guard FileManager.default.fileExists(atPath: executable.path) else { throw MacUpdateError.couldNotInstall }
        guard let plist = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")),
              plist["CFBundleIdentifier"] as? String == "com.gabeisaac.Puck",
              let found = plist["CFBundleShortVersionString"] as? String,
              AppUpdate.sameVersion(found, expectedVersion) else {
            throw MacUpdateError.couldNotInstall
        }
        return app
    }

    private func launchReplacement(_ app: URL) throws {
        let destination = Bundle.main.bundleURL
        let script = """
        #!/bin/sh
        pid="$1"
        source="$2"
        dest="$3"
        i=0
        while /bin/kill -0 "$pid" 2>/dev/null; do
          i=$((i + 1))
          if [ "$i" -gt 300 ]; then
            exit 1
          fi
          /bin/sleep 0.2
        done
        /bin/rm -rf "$dest"
        /usr/bin/ditto "$source" "$dest" || exit 1
        /usr/bin/xattr -dr com.apple.quarantine "$dest" 2>/dev/null || true
        /usr/bin/open "$dest"
        """
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Puck-update-\(UUID().uuidString).sh")
        try script.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [url.path, String(ProcessInfo.processInfo.processIdentifier), app.path, destination.path]
        try process.run()
    }
}

private final class UpdateRedirectGate: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        guard let url = request.url,
              url.scheme == "https",
              let host = url.host,
              AppUpdate.allowsMetadataHost(host) || AppUpdate.allowsDownloadHost(host) else {
            return nil
        }
        return request
    }
}
