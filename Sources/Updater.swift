// Updates from the GitHub releases of the project, without Sparkle.
// A release tagged "build-N" with a "HandyBar.zip" attachment is a new version. HandyBar checks
// the SHA-256 digest GitHub publishes for the attachment, then accepts the app inside only if it is
// signed by the same certificate as the running copy, replaces itself and restarts.

import AppKit
import CryptoKit
import Security

let updateRepository = "florentchevallier/HandyBar"
let updateAssetName = "HandyBar.zip"

struct ReleaseInfo: Equatable {
    let build: Int
    let pageURL: URL
    let assetURL: URL?
    let assetDigest: String?   // lowercase hexadecimal SHA-256

    var installable: Bool { assetURL != nil && assetDigest != nil }
}

/// "build-18" gives 18; any other tag gives nil.
func buildNumber(fromTag tag: String) -> Int? {
    let prefix = "build-"
    guard tag.hasPrefix(prefix), let number = Int(tag.dropFirst(prefix.count)), number > 0 else { return nil }
    return number
}

/// Reads the answer of GET /repos/{owner}/{repo}/releases/latest.
func parseLatestRelease(_ data: Data) -> ReleaseInfo? {
    guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
          let tag = json["tag_name"] as? String, let build = buildNumber(fromTag: tag),
          let page = (json["html_url"] as? String).flatMap(URL.init(string:)) else { return nil }
    let assets = json["assets"] as? [[String: Any]] ?? []
    let asset = assets.first { ($0["name"] as? String) == updateAssetName }
    let url = (asset?["browser_download_url"] as? String).flatMap(URL.init(string:))
    var digest: String? = nil
    if let value = asset?["digest"] as? String, value.hasPrefix("sha256:") {
        digest = String(value.dropFirst("sha256:".count)).lowercased()
    }
    return ReleaseInfo(build: build, pageURL: page, assetURL: url, assetDigest: digest)
}

func sha256Hex(of data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

/// True when the app at `url` has a valid signature that satisfies the designated requirement
/// of the running code, i.e. it is signed by the same certificate with the same identifier.
/// An ad-hoc signed copy has a requirement tied to its own hash: no other build can satisfy it.
func isSignedLikeRunningCode(_ url: URL) -> Bool {
    var running: SecCode?
    guard SecCodeCopySelf(SecCSFlags(), &running) == errSecSuccess, let me = running else { return false }
    var runningStatic: SecStaticCode?
    guard SecCodeCopyStaticCode(me, SecCSFlags(), &runningStatic) == errSecSuccess,
          let mine = runningStatic else { return false }
    var requirement: SecRequirement?
    guard SecCodeCopyDesignatedRequirement(mine, SecCSFlags(), &requirement) == errSecSuccess,
          let required = requirement else { return false }
    var candidate: SecStaticCode?
    guard SecStaticCodeCreateWithPath(url as CFURL, SecCSFlags(), &candidate) == errSecSuccess,
          let other = candidate else { return false }
    return SecStaticCodeCheckValidity(other, SecCSFlags(), required) == errSecSuccess
}

enum UpdateError: Error {
    case download, digest, unzip, missingApp, identifier, notNewer, signature

    var message: String {
        switch self {
        case .download: return "The download failed."
        case .digest: return "The downloaded file does not match the digest published by GitHub."
        case .unzip: return "The downloaded archive could not be opened."
        case .missingApp: return "The archive does not contain HandyBar.app."
        case .identifier: return "The downloaded app is not HandyBar."
        case .notNewer: return "The downloaded app is not newer than this one."
        case .signature: return "The downloaded app is not signed with the same certificate as this copy."
        }
    }
}

final class Updater {
    let currentBuild: Int
    private(set) var available: ReleaseInfo?
    private var busy = false
    private var timer: Timer?
    var onAvailable: ((ReleaseInfo?) -> Void)?
    var onBusy: ((Bool) -> Void)?
    var onRestart: (() -> Void)?

    init() {
        currentBuild = Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") ?? 0
    }

    /// Silent check at launch, then once a day.
    func start() {
        check(interactive: false)
        timer = commonTimer(after: 24 * 60 * 60, repeats: true) { [weak self] _ in
            self?.check(interactive: false)
        }
    }

    /// The menu command: install a known update, or check now and say what was found.
    func menuAction() {
        if let release = available { offer(release) } else { check(interactive: true) }
    }

    private var appURL: URL { Bundle.main.bundleURL }

    /// Why this copy cannot replace itself, if it cannot.
    private var installBlocker: String? {
        if appURL.pathExtension != "app" {
            return "HandyBar is running from Terminal, not from HandyBar.app."
        }
        if appURL.path.contains("/AppTranslocation/") {
            return "macOS runs this copy from a temporary location. Move HandyBar.app to Applications, open it from there, then try again."
        }
        if !FileManager.default.isWritableFile(atPath: appURL.deletingLastPathComponent().path) {
            return "HandyBar cannot write to the folder that contains it."
        }
        return nil
    }

    func check(interactive: Bool) {
        guard !busy, let url = URL(string: "https://api.github.com/repos/\(updateRepository)/releases/latest") else { return }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("HandyBar/\(currentBuild)", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: request) { data, response, error in
            let status = (response as? HTTPURLResponse)?.statusCode
            DispatchQueue.main.async {
                self.received(data: data, status: status, error: error, interactive: interactive)
            }
        }.resume()
    }

    private func received(data: Data?, status: Int?, error: Error?, interactive: Bool) {
        if status == 404 {
            if interactive { inform("No release has been published yet.") }
            return
        }
        guard error == nil, status == 200, let data = data, let release = parseLatestRelease(data) else {
            say("Update check failed.")
            if interactive { inform("Could not check for updates. Try again later.") }
            return
        }
        if release.build > currentBuild {
            available = release
            onAvailable?(release)
            say("Build \(release.build) is available.")
            if interactive { offer(release) }
        } else {
            available = nil
            onAvailable?(nil)
            if interactive { inform("HandyBar is up to date (build \(currentBuild)).") }
        }
    }

    private func offer(_ release: ReleaseInfo) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "HandyBar build \(release.build) is available"
        if let blocker = installBlocker ?? (release.installable ? nil : "This release has no HandyBar.zip with a published digest.") {
            alert.informativeText = "You have build \(currentBuild). \(blocker) You can download it from the release page."
            alert.addButton(withTitle: "Open Release Page")
            alert.addButton(withTitle: "Later")
            if alert.runModal() == .alertFirstButtonReturn { NSWorkspace.shared.open(release.pageURL) }
            return
        }
        alert.informativeText = "You have build \(currentBuild). HandyBar will download the new version, check that it is signed like this copy, replace it and restart."
        alert.addButton(withTitle: "Install and Restart")
        alert.addButton(withTitle: "Release Notes")
        alert.addButton(withTitle: "Later")
        switch alert.runModal() {
        case .alertFirstButtonReturn: install(release)
        case .alertSecondButtonReturn: NSWorkspace.shared.open(release.pageURL)
        default: break
        }
    }

    private func install(_ release: ReleaseInfo) {
        guard !busy, let assetURL = release.assetURL, let digest = release.assetDigest else { return }
        busy = true
        onBusy?(true)
        say("Downloading build \(release.build)…")
        URLSession.shared.dataTask(with: assetURL) { data, response, _ in
            let ok = (response as? HTTPURLResponse)?.statusCode == 200
            DispatchQueue.global(qos: .userInitiated).async {
                let result = Result { () throws -> URL in
                    guard ok, let data = data else { throw UpdateError.download }
                    return try self.prepare(data, digest: digest)
                }
                DispatchQueue.main.async { self.finish(result, release: release) }
            }
        }.resume()
    }

    /// Checks the archive and the app inside it; returns the verified app, next to the current one.
    private func prepare(_ data: Data, digest: String) throws -> URL {
        guard sha256Hex(of: data) == digest else { throw UpdateError.digest }
        let files = FileManager.default
        // A folder on the same volume as the app, so the final replacement is a simple swap.
        let folder = try files.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                   appropriateFor: appURL, create: true)
        let archive = folder.appendingPathComponent(updateAssetName)
        try data.write(to: archive)
        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        unzip.arguments = ["-x", "-k", archive.path, folder.path]
        try unzip.run()
        unzip.waitUntilExit()
        guard unzip.terminationStatus == 0 else { throw UpdateError.unzip }
        let app = folder.appendingPathComponent("HandyBar.app")
        guard files.fileExists(atPath: app.path), let bundle = Bundle(url: app) else { throw UpdateError.missingApp }
        guard bundle.bundleIdentifier == Bundle.main.bundleIdentifier else { throw UpdateError.identifier }
        let build = Int(bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") ?? 0
        guard build > currentBuild else { throw UpdateError.notNewer }
        guard isSignedLikeRunningCode(app) else { throw UpdateError.signature }
        return app
    }

    private func finish(_ result: Result<URL, Error>, release: ReleaseInfo) {
        busy = false
        onBusy?(false)
        do {
            let newApp = try result.get()
            _ = try FileManager.default.replaceItemAt(appURL, withItemAt: newApp)
            say("Installed build \(release.build), restarting.")
            // Reopen once this copy has quit, so the two never run together.
            let relaunch = Process()
            relaunch.executableURL = URL(fileURLWithPath: "/bin/sh")
            relaunch.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\"", appURL.path]
            try relaunch.run()
            onRestart?()
        } catch {
            let message = (error as? UpdateError)?.message ?? error.localizedDescription
            say("Update failed: \(message)")
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = "The update was not installed"
            alert.informativeText = "\(message) This copy is unchanged. You can download build \(release.build) from the release page."
            alert.addButton(withTitle: "Open Release Page")
            alert.addButton(withTitle: "Close")
            if alert.runModal() == .alertFirstButtonReturn { NSWorkspace.shared.open(release.pageURL) }
        }
    }

    private func inform(_ text: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = text
        alert.runModal()
    }
}
