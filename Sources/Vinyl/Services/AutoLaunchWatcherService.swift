import CoreFoundation
import Darwin
import Foundation

enum AutoLaunchWatcherService {
    private static let agentLabel = "com.armank.vinyl.watcher"

    private static var launchAgentURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents", isDirectory: true)
            .appendingPathComponent("\(agentLabel).plist")
    }

    static func postDarwinNotification(_ name: String) {
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(),
            CFNotificationName(name as CFString),
            nil,
            nil,
            true
        )
    }

    static func sync(enabled: Bool) {
        let watcherURL = Bundle.main.bundleURL
            .appendingPathComponent("Contents/MacOS/iVinylWatcher")
        let isPackagedApp = Bundle.main.bundlePath.hasSuffix(".app")
            && FileManager.default.isExecutableFile(atPath: watcherURL.path)

        guard isPackagedApp else { return }

        let plistURL = launchAgentURL
        let watcherPath = watcherURL.path
        let uid = String(getuid())
        let domainTarget = "gui/\(uid)"
        let serviceTarget = "\(domainTarget)/\(agentLabel)"

        Task.detached(priority: .utility) {
            let fm = FileManager.default

            if !enabled {
                _ = runLaunchctl(["bootout", serviceTarget])
                try? fm.removeItem(at: plistURL)
                return
            }

            let desiredPlist: [String: Any] = [
                "Label": agentLabel,
                "ProgramArguments": [watcherPath],
                "RunAtLoad": true,
                "KeepAlive": true,
                "ProcessType": "Background",
                "ThrottleInterval": 2
            ]

            var needsWriteAndReload = true
            if let existingData = try? Data(contentsOf: plistURL),
               let existing = try? PropertyListSerialization.propertyList(from: existingData, format: nil) as? [String: Any],
               let args = existing["ProgramArguments"] as? [String],
               args == [watcherPath],
               (existing["RunAtLoad"] as? Bool) == true,
               (existing["KeepAlive"] as? Bool) == true {
                if runLaunchctl(["print", serviceTarget]) == 0 {
                    needsWriteAndReload = false
                }
            }

            guard needsWriteAndReload else { return }

            let dir = plistURL.deletingLastPathComponent()
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            if let plistData = try? PropertyListSerialization.data(fromPropertyList: desiredPlist, format: .xml, options: 0) {
                try? plistData.write(to: plistURL, options: .atomic)
            }

            _ = runLaunchctl(["bootout", serviceTarget])
            _ = runLaunchctl(["bootstrap", domainTarget, plistURL.path])
        }
    }

    @discardableResult
    private static func runLaunchctl(_ arguments: [String]) -> Int32 {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        proc.arguments = arguments
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            proc.waitUntilExit()
            return proc.terminationStatus
        } catch {
            return -1
        }
    }
}
