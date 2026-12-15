import AppKit
import CoreGraphics
import Foundation

let serviceLabel = "local.walk-reminder"
let appDisplayName = "Walk Reminder"

struct ReminderConfig: Codable, Equatable {
    var showOnJoin = false
    var showOnEnd = true
    var showDuringCall = true
    var showDuringScreenSharing = false
    var frequencyMinutes = 30
    var bannerTitle = "Walk reminder"
    var bannerDescription = "Take a short walk if you can."
    var bannerColorHex = "#34C759"
    var overlayDurationSeconds = 7
    var soundEnabled = true
    var soundName = "Glass"

    enum CodingKeys: String, CodingKey {
        case showOnJoin
        case showOnEnd
        case showDuringCall
        case showDuringScreenSharing
        case frequencyMinutes
        case bannerTitle
        case bannerDescription
        case bannerColorHex
        case overlayDurationSeconds
        case soundEnabled
        case soundName
    }

    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        showOnJoin = try container.decodeIfPresent(Bool.self, forKey: .showOnJoin) ?? false
        showOnEnd = try container.decodeIfPresent(Bool.self, forKey: .showOnEnd) ?? true
        showDuringCall = try container.decodeIfPresent(Bool.self, forKey: .showDuringCall) ?? true
        showDuringScreenSharing = try container.decodeIfPresent(Bool.self, forKey: .showDuringScreenSharing) ?? false
        frequencyMinutes = try container.decodeIfPresent(Int.self, forKey: .frequencyMinutes) ?? 30
        bannerTitle = try container.decodeIfPresent(String.self, forKey: .bannerTitle) ?? "Walk reminder"
        bannerDescription = try container.decodeIfPresent(String.self, forKey: .bannerDescription) ?? "Take a short walk if you can."
        bannerColorHex = try container.decodeIfPresent(String.self, forKey: .bannerColorHex) ?? "#34C759"
        overlayDurationSeconds = try container.decodeIfPresent(Int.self, forKey: .overlayDurationSeconds) ?? 7
        soundEnabled = try container.decodeIfPresent(Bool.self, forKey: .soundEnabled) ?? true
        soundName = try container.decodeIfPresent(String.self, forKey: .soundName) ?? "Glass"
    }
}

enum ConfigStore {
    static var appSupportDirectory: URL {
        FileManager.default
            .homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Walk Reminder", isDirectory: true)
    }

    static var configURL: URL {
        appSupportDirectory.appendingPathComponent("config.json")
    }

    static func load() -> ReminderConfig {
        guard let data = try? Data(contentsOf: configURL),
              let config = try? JSONDecoder().decode(ReminderConfig.self, from: data) else {
            return ReminderConfig()
        }
        return config
    }

    static func save(_ config: ReminderConfig) {
        do {
            try FileManager.default.createDirectory(at: appSupportDirectory, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(config)
            try data.write(to: configURL, options: .atomic)
        } catch {
            showAlert(title: "Could not save settings", message: error.localizedDescription)
        }
    }
}

struct Options {
    var agent = false
    var debug = false
    var once = false
    var installAgent = false
    var uninstallAgent = false
    var testNotification = false
    var testOverlay = false
    var overlay = false
    var selfTest = false
    var speak = false
    var pollInterval: TimeInterval = 5
    var endGrace: TimeInterval = 10
    var overlayDuration: TimeInterval = 7
    var overlayTitle = "Walk reminder"
    var overlayBody = "Take a short walk if you can."
    var overlayColorHex = "#34C759"
    var overlaySoundName: String?
}

struct WebexWindow: Hashable {
    let owner: String
    let title: String
    let pid: Int
    let layer: Int
    let x: Int
    let y: Int
    let width: Int
    let height: Int

    var hasTitle: Bool {
        !title.isEmpty
    }

    var area: Int {
        width * height
    }
}

struct Snapshot {
    let allWebexWindows: [WebexWindow]
    let activeWindows: [WebexWindow]
    let sharingWindows: [WebexWindow]
    let logReason: String?
    let activeLogCallIds: [String]
    let endedLogCallIds: [String]

    var isCallActive: Bool {
        !activeWindows.isEmpty
    }

    var isSharingScreen: Bool {
        !sharingWindows.isEmpty
    }
}

struct RunningAppInfo {
    let name: String
    let bundleIdentifier: String
    let pid: Int
}

final class ReminderState {
    var inCall = false
    var lastActiveSeenAt: Date?
    var lastBannerShownAt: Date?
    var stretchAnchorAt: Date?
    var stretchReminderPausedForSharing = false
    var pendingEndReminderAfterSharing = false
    var activeCallIds: Set<String> = []
}

final class WebexLogMonitor {
    private let paths = [
        "\(NSHomeDirectory())/Library/Logs/SparkMacDesktop/current_log.txt",
        "\(NSHomeDirectory())/Library/Logs/SparkMacDesktop/current_log1.txt",
        "\(NSHomeDirectory())/Library/Logs/SparkMacDesktop/AppLifeCycle/current_log.txt"
    ]

    private var offsets: [String: UInt64] = [:]
    private var genericActive = false
    private var genericActiveExpiresAt: Date?
    private(set) var activeCallIds: Set<String> = []
    private var activeCallLastSeenAt: [String: Date] = [:]
    private var recentlyEndedCallIds: [String: Date] = [:]
    private var pendingEndedCallIds: Set<String> = []
    private(set) var isSharing = false
    private var sharingExpiresAt: Date?
    private(set) var lastReason: String?
    private var lastSignalAt: Date?
    private let activeCallTTL: TimeInterval = 5 * 60
    private let genericActiveTTL: TimeInterval = 90
    private let endedCallSuppressionTTL: TimeInterval = 30 * 60
    private let sharingHeartbeatTTL: TimeInterval = 2 * 60
    private let sharingAfterCallEndGrace: TimeInterval = 45
    private let lineDateFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    var isActive: Bool {
        !activeCallIds.isEmpty
    }

    init() {
        for path in paths {
            let size = fileSize(path)
            let replayBytes: UInt64 = 2_000_000
            let start = size > replayBytes ? size - replayBytes : 0
            if let text = read(path: path, from: start) {
                process(text: text, source: path, emitEvents: false)
            }
            offsets[path] = size
        }
        pruneStaleSignals(now: Date())
    }

    func poll() {
        for path in paths {
            let size = fileSize(path)
            let currentOffset = offsets[path] ?? size
            let start = size < currentOffset ? 0 : currentOffset

            if start < size, let text = read(path: path, from: start) {
                process(text: text, source: path, emitEvents: true)
            }

            offsets[path] = size
        }
        pruneStaleSignals(now: Date())
    }

    func drainEndedCallIds() -> [String] {
        let callIds = pendingEndedCallIds.sorted()
        pendingEndedCallIds.removeAll()
        return callIds
    }

    private func fileSize(_ path: String) -> UInt64 {
        let attributes = try? FileManager.default.attributesOfItem(atPath: path)
        if let size = attributes?[.size] as? UInt64 {
            return size
        }
        if let size = attributes?[.size] as? NSNumber {
            return size.uint64Value
        }
        return 0
    }

    private func read(path: String, from offset: UInt64) -> String? {
        guard let handle = FileHandle(forReadingAtPath: path) else {
            return nil
        }

        do {
            try handle.seek(toOffset: offset)
            let data = handle.readDataToEndOfFile()
            try handle.close()
            guard !data.isEmpty else {
                return nil
            }
            return String(decoding: data, as: UTF8.self)
        } catch {
            return nil
        }
    }

    private func process(text: String, source: String, emitEvents: Bool) {
        for line in text.components(separatedBy: .newlines) where !line.isEmpty {
            process(line: line, source: source, emitEvents: emitEvents)
        }
    }

    private func process(line: String, source: String, emitEvents: Bool) {
        let signalDate = date(from: line)
        let callId = extractCallId(from: line)

        if let callId, isCallSpecificEndLine(line) {
            guard shouldApplySignal(at: signalDate) else {
                return
            }
            markCallEnded(callId, source: source, signalDate: signalDate, emitEvent: emitEvents)
            return
        }

        if let callId, isCallSpecificActiveLine(line) {
            guard shouldApplySignal(at: signalDate) else {
                return
            }
            markCallActive(callId, source: source, signalDate: signalDate)
        }

        if isMeetingEndLine(line) {
            guard shouldApplySignal(at: signalDate) else {
                return
            }
            let endedAt = signalDate ?? Date()
            if emitEvents {
                pendingEndedCallIds.formUnion(activeCallIds)
            }
            markKnownCallsEnded(at: endedAt)
            genericActive = false
            genericActiveExpiresAt = nil
            activeCallIds.removeAll()
            activeCallLastSeenAt.removeAll()
            preserveSharingAfterCallEnd(at: endedAt)
            lastReason = "log:end:\(shortSource(source))"
            lastSignalAt = endedAt
            return
        }

        if isMeetingActiveLine(line) {
            guard shouldApplySignal(at: signalDate) else {
                return
            }
            genericActive = true
            genericActiveExpiresAt = (signalDate ?? Date()).addingTimeInterval(genericActiveTTL)
            lastReason = "log:active:\(shortSource(source))"
            lastSignalAt = signalDate ?? Date()
        }

        if isSharingStartLine(line) {
            guard shouldApplySignal(at: signalDate) else {
                return
            }
            isSharing = true
            sharingExpiresAt = nil
            lastReason = "log:sharing-start:\(shortSource(source))"
            lastSignalAt = signalDate ?? Date()
        } else if isSharingStopLine(line) {
            guard shouldApplySignal(at: signalDate) else {
                return
            }
            isSharing = false
            sharingExpiresAt = nil
            lastReason = "log:sharing-stop:\(shortSource(source))"
            lastSignalAt = signalDate ?? Date()
        } else if isSharingHeartbeatLine(line) {
            guard shouldApplySignal(at: signalDate) else {
                return
            }
            isSharing = true
            sharingExpiresAt = (signalDate ?? Date()).addingTimeInterval(sharingHeartbeatTTL)
            lastReason = "log:sharing-active:\(shortSource(source))"
            lastSignalAt = signalDate ?? Date()
        }
    }

    private func date(from line: String) -> Date? {
        guard let firstToken = line.split(separator: " ", maxSplits: 1).first else {
            return nil
        }
        return lineDateFormatter.date(from: String(firstToken))
    }

    private func shouldApplySignal(at date: Date?) -> Bool {
        guard let date, let lastSignalAt else {
            return true
        }
        return date >= lastSignalAt
    }

    private func markCallActive(_ callId: String, source: String, signalDate: Date?) {
        let seenAt = signalDate ?? Date()
        pruneRecentlyEnded(now: seenAt)
        if let endedAt = recentlyEndedCallIds[callId],
           seenAt <= endedAt.addingTimeInterval(endedCallSuppressionTTL) {
            return
        }

        activeCallIds.insert(callId)
        activeCallLastSeenAt[callId] = seenAt
        lastReason = "log:active:\(shortSource(source))"
        lastSignalAt = seenAt
    }

    private func markCallEnded(_ callId: String, source: String, signalDate: Date?, emitEvent: Bool) {
        let seenAt = signalDate ?? Date()
        let wasActive = activeCallIds.remove(callId) != nil
        activeCallLastSeenAt.removeValue(forKey: callId)
        let shouldEmitEnd = wasActive
        if shouldEmitEnd {
            if emitEvent {
                pendingEndedCallIds.insert(callId)
            }
            recentlyEndedCallIds[callId] = seenAt
            genericActive = false
            genericActiveExpiresAt = nil
        }

        if activeCallIds.isEmpty {
            preserveSharingAfterCallEnd(at: seenAt)
        }

        lastReason = "log:end:\(shortSource(source))"
        lastSignalAt = seenAt
    }

    private func preserveSharingAfterCallEnd(at date: Date) {
        if isSharing {
            sharingExpiresAt = date.addingTimeInterval(sharingAfterCallEndGrace)
        } else {
            sharingExpiresAt = nil
        }
    }

    private func markKnownCallsEnded(at date: Date) {
        for callId in activeCallIds {
            recentlyEndedCallIds[callId] = date
        }
    }

    private func pruneStaleSignals(now: Date) {
        pruneRecentlyEnded(now: now)

        if let expiresAt = genericActiveExpiresAt, expiresAt <= now {
            genericActive = false
            genericActiveExpiresAt = nil
        }

        if let expiresAt = sharingExpiresAt, expiresAt <= now {
            isSharing = false
            sharingExpiresAt = nil
        }

        let staleCallIds = activeCallLastSeenAt.compactMap { callId, seenAt in
            now.timeIntervalSince(seenAt) > activeCallTTL ? callId : nil
        }

        for callId in staleCallIds {
            activeCallIds.remove(callId)
            activeCallLastSeenAt.removeValue(forKey: callId)
        }

        if activeCallIds.isEmpty && !genericActive && sharingExpiresAt == nil {
            isSharing = false
        }
    }

    private func pruneRecentlyEnded(now: Date) {
        recentlyEndedCallIds = recentlyEndedCallIds.filter { _, endedAt in
            now.timeIntervalSince(endedAt) <= endedCallSuppressionTTL
        }
    }

    private func extractCallId(from line: String) -> String? {
        let keywordRanges = ["callId", "call id", "callid", "call:"].compactMap {
            line.range(of: $0, options: .caseInsensitive)
        }
        guard let keywordRange = keywordRanges.sorted(by: { $0.lowerBound < $1.lowerBound }).first else {
            return nil
        }

        let suffix = String(line[keywordRange.lowerBound...])
        guard let idRange = suffix.range(
            of: #"[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}"#,
            options: .regularExpression
        ) else {
            return nil
        }

        let callId = String(suffix[idRange]).lowercased()
        if callId == "00000000-0000-0000-0000-000000000000" {
            return nil
        }
        return callId
    }

    private func isCallSpecificActiveLine(_ line: String) -> Bool {
        // A paired Desk meeting becomes joinable before the user joins it. Webex
        // also starts a display timer at that point, so availability is not proof
        // that the user is actually in the call.
        if isJoinAvailabilityLine(line) {
            return false
        }

        return isConnectedMediaCallLine(line)
            || isJoinedPairedDeviceCallLine(line)
            || line.contains("processCallConnectedEvent::CallConnected")
    }

    private func isJoinAvailabilityLine(_ line: String) -> Bool {
        line.localizedCaseInsensitiveContains("Invite Call")
            || line.contains("CloudberryInvite")
            || line.contains("SparkInvite")
            || ((line.contains("canJoin: 1") || line.contains("canJoin :1"))
                && (line.contains("isScheduledMeeting: 1") || line.contains("isScheduledMeeting :1")))
    }

    private func isConnectedMediaCallLine(_ line: String) -> Bool {
        (line.contains("connected: 1") || line.contains("connected :1") || line.contains("connected = 1"))
            && !line.contains("connected: 0")
            && !line.contains("connected :0")
            && !line.contains("connected = 0")
    }

    private func isJoinedPairedDeviceCallLine(_ line: String) -> Bool {
        line.contains("isPairedCall: 1")
            && (line.contains("joinedOnThisDevice: 1") || line.contains("locusJoined: 1"))
    }

    private func isCallSpecificEndLine(_ line: String) -> Bool {
        line.contains("active :0 canJoin: 0")
            || line.contains("active: 0 canJoin: 0")
            || line.localizedCaseInsensitiveContains("CallDisconnected")
            || line.localizedCaseInsensitiveContains("CallTerminated")
    }

    private func isMeetingActiveLine(_ line: String) -> Bool {
        line.contains("isCallJoined::joining 0 joined 1")
            || line.contains("couldShowMultitask::isActiveCall: 1")
            || line.contains("processCallConnectedEvent::CallConnected")
            || line.contains("New status: ongoingCall")
    }

    private func isMeetingEndLine(_ line: String) -> Bool {
        line.contains("onAllCallWindowsClosed")
            || line.localizedCaseInsensitiveContains("CallDisconnected")
            || line.localizedCaseInsensitiveContains("CallEnded")
            || line.localizedCaseInsensitiveContains("Call Ended")
    }

    private func isSharingStartLine(_ line: String) -> Bool {
        line.contains("isSharing = 1")
            || line.contains("isSharing: 1")
            || line.localizedCaseInsensitiveContains("isSharing: true")
            || line.localizedCaseInsensitiveContains("isSharing = true")
            || line.contains("showLocalSharingInMeeting = 1")
            || line.localizedCaseInsensitiveContains("local sharing started")
            || line.localizedCaseInsensitiveContains("share started")
            || line.localizedCaseInsensitiveContains("start screen share")
            || line.localizedCaseInsensitiveContains("sharing screen")
            || isDeskContentShareStartLine(line)
    }

    private func isSharingHeartbeatLine(_ line: String) -> Bool {
        line.contains("vdiSwitchShare: 1")
            || line.contains(#""presenter":true"#)
            || line.contains(#""type":"PRESENTER""#)
            || isDeskContentShareHeartbeatLine(line)
    }

    private func isSharingStopLine(_ line: String) -> Bool {
        line.contains("isSharing = 0")
            || line.contains("isSharing: 0")
            || line.localizedCaseInsensitiveContains("isSharing: false")
            || line.localizedCaseInsensitiveContains("isSharing = false")
            || line.contains("showLocalSharingInMeeting = 0")
            || line.localizedCaseInsensitiveContains("local sharing stopped")
            || line.localizedCaseInsensitiveContains("stop screen share")
            || line.localizedCaseInsensitiveContains("sharing stopped")
            || isDeskContentShareStopLine(line)
    }

    private func isDeskContentShareStartLine(_ line: String) -> Bool {
        let hasShareInstance = line.contains(#""shareInstanceId""#)
        let hasGrantedFloor = line.contains(#""disposition":"GRANTED""#)
        let hasReleasedFloor = line.contains(#""disposition":"RELEASED""#)
        let hasContentResource = line.contains(#""resourceType":"APPLICATION_OR_WINDOW""#)
            || line.contains(#""resourceType":"DESKTOP""#)
            || line.contains(#""resourceType":"APPLICATION""#)

        return hasShareInstance && !hasReleasedFloor && (hasGrantedFloor || hasContentResource)
    }

    private func isDeskContentShareHeartbeatLine(_ line: String) -> Bool {
        line.contains(#""shareInstanceId""#)
            && line.contains(#""floor":{"#)
            && !line.contains(#""disposition":"RELEASED""#)
    }

    private func isDeskContentShareStopLine(_ line: String) -> Bool {
        line.contains(#""shareInstanceId""#)
            && line.contains(#""disposition":"RELEASED""#)
    }

    private func shortSource(_ source: String) -> String {
        URL(fileURLWithPath: source).lastPathComponent
    }

}

let activeTitleFragments = [
    "call",
    "calling",
    "connected",
    "incoming",
    "meeting",
    "personal room",
    "waiting room",
    "lobby",
    "conference"
]

let sharingTitleFragments = [
    "stop sharing",
    "you're sharing",
    "you are sharing",
    "sharing screen",
    "sharing your screen",
    "share screen",
    "screen share",
    "screen sharing",
    "desktop is being shared"
]

let ignoredTitleFragments = [
    "settings",
    "preferences",
    "about webex",
    "messages",
    "contacts",
    "calendar",
    "spaces"
]

func parseOptions() -> Options {
    var options = Options()
    var args = Array(CommandLine.arguments.dropFirst())

    while !args.isEmpty {
        let arg = args.removeFirst()
        switch arg {
        case "--agent":
            options.agent = true
        case "--debug":
            options.debug = true
        case "--once":
            options.once = true
        case "--install-agent":
            options.installAgent = true
        case "--uninstall-agent":
            options.uninstallAgent = true
        case "--test-notification":
            options.testNotification = true
        case "--test-overlay":
            options.testOverlay = true
        case "--overlay":
            options.overlay = true
        case "--self-test":
            options.selfTest = true
        case "--speak":
            options.speak = true
        case "--interval":
            if let value = args.first, let seconds = TimeInterval(value) {
                options.pollInterval = max(1, seconds)
                args.removeFirst()
            }
        case "--end-grace-seconds":
            if let value = args.first, let seconds = TimeInterval(value) {
                options.endGrace = max(0, seconds)
                args.removeFirst()
            }
        case "--overlay-duration":
            if let value = args.first, let seconds = TimeInterval(value) {
                options.overlayDuration = max(1, seconds)
                args.removeFirst()
            }
        case "--overlay-title":
            if let value = args.first {
                options.overlayTitle = value
                args.removeFirst()
            }
        case "--overlay-body":
            if let value = args.first {
                options.overlayBody = value
                args.removeFirst()
            }
        case "--overlay-color":
            if let value = args.first {
                options.overlayColorHex = value
                args.removeFirst()
            }
        case "--overlay-sound":
            if let value = args.first {
                options.overlaySoundName = value
                args.removeFirst()
            }
        case "--help", "-h":
            print("""
            Usage:
              walk-reminder                 Open settings UI
              walk-reminder --agent         Run background detector
              walk-reminder --install-agent Install and start background service
              walk-reminder --uninstall-agent Stop and remove background service
              walk-reminder --test-overlay  Show test overlay
              walk-reminder --once --debug  Print one detection snapshot
            """)
            exit(0)
        default:
            print("Ignoring unknown argument: \(arg)")
        }
    }

    return options
}

func runningWebexApps() -> [RunningAppInfo] {
    NSWorkspace.shared.runningApplications.compactMap { app in
        let name = app.localizedName ?? ""
        let bundleID = app.bundleIdentifier ?? ""
        let normalizedName = name.lowercased()
        let normalizedBundleID = bundleID.lowercased()
        let looksLikeWebex = normalizedName.contains("webex")
            || normalizedBundleID.contains("webex")
            || normalizedBundleID.contains("spark")

        guard looksLikeWebex else {
            return nil
        }

        return RunningAppInfo(name: name, bundleIdentifier: bundleID, pid: Int(app.processIdentifier))
    }
}

func runningWebexPIDs() -> Set<Int> {
    Set(runningWebexApps().map(\.pid))
}

func intValue(_ value: Any?) -> Int {
    if let value = value as? Int {
        return value
    }

    if let value = value as? Double {
        return Int(value.rounded())
    }

    if let value = value as? CGFloat {
        return Int(value.rounded())
    }

    return 0
}

func visibleWebexWindows() -> [WebexWindow] {
    let webexPIDs = runningWebexPIDs()
    guard let windowInfo = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
        return []
    }

    return windowInfo.compactMap { info in
        let owner = (info[kCGWindowOwnerName as String] as? String) ?? ""
        let title = ((info[kCGWindowName as String] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let pid = (info[kCGWindowOwnerPID as String] as? Int) ?? -1
        let layer = (info[kCGWindowLayer as String] as? Int) ?? 0
        let bounds = (info[kCGWindowBounds as String] as? [String: Any]) ?? [:]
        let x = intValue(bounds["X"])
        let y = intValue(bounds["Y"])
        let width = intValue(bounds["Width"])
        let height = intValue(bounds["Height"])

        let isWebexOwner = owner.localizedCaseInsensitiveContains("webex") || webexPIDs.contains(pid)
        guard isWebexOwner, layer == 0 else {
            return nil
        }

        return WebexWindow(owner: owner, title: title, pid: pid, layer: layer, x: x, y: y, width: width, height: height)
    }
}

func containsAny(_ title: String, fragments: [String]) -> Bool {
    let normalized = title.lowercased()
    return fragments.contains { normalized.contains($0) }
}

func looksIgnored(_ window: WebexWindow) -> Bool {
    containsAny(window.title, fragments: ignoredTitleFragments)
}

func looksLikeActiveCallOrMeeting(_ window: WebexWindow) -> Bool {
    !looksIgnored(window) && containsAny(window.title, fragments: activeTitleFragments)
}

func looksLikeScreenSharing(_ window: WebexWindow) -> Bool {
    !looksIgnored(window) && containsAny(window.title, fragments: sharingTitleFragments)
}

func syntheticWindow(owner: String, title: String) -> WebexWindow {
    WebexWindow(owner: owner, title: title, pid: 0, layer: 0, x: 0, y: 0, width: 1280, height: 720)
}

func testWindow(title: String) -> WebexWindow {
    syntheticWindow(owner: "WalkReminderSelfTest", title: title)
}

func takeSnapshot(logMonitor: WebexLogMonitor?) -> Snapshot {
    let windows = visibleWebexWindows()
    var activeWindows = windows.filter(looksLikeActiveCallOrMeeting)
    var sharingWindows = windows.filter(looksLikeScreenSharing)
    var logReason: String?
    var activeLogCallIds: [String] = []
    var endedLogCallIds: [String] = []

    if let logMonitor {
        if logMonitor.isActive {
            activeWindows.append(syntheticWindow(owner: "WebexLog", title: logMonitor.lastReason ?? "Webex log active call"))
        }
        if logMonitor.isSharing {
            sharingWindows.append(syntheticWindow(owner: "WebexLog", title: logMonitor.lastReason ?? "Webex log screen sharing"))
        }
        logReason = logMonitor.lastReason
        activeLogCallIds = logMonitor.activeCallIds.sorted()
        endedLogCallIds = logMonitor.drainEndedCallIds()
    }

    return Snapshot(
        allWebexWindows: windows,
        activeWindows: activeWindows,
        sharingWindows: sharingWindows,
        logReason: logReason,
        activeLogCallIds: activeLogCallIds,
        endedLogCallIds: endedLogCallIds
    )
}

func simulatedSnapshot(active: Bool, sharing: Bool) -> Snapshot {
    let activeWindows = active ? [testWindow(title: "Self-test Webex Meeting")] : []
    let sharingWindows = sharing ? [testWindow(title: "Self-test Stop sharing")] : []

    return Snapshot(
        allWebexWindows: activeWindows + sharingWindows,
        activeWindows: activeWindows,
        sharingWindows: sharingWindows,
        logReason: nil,
        activeLogCallIds: active ? ["self-test-call"] : [],
        endedLogCallIds: []
    )
}

func shellEscapeForAppleScript(_ value: String) -> String {
    value
        .replacingOccurrences(of: "\\", with: "\\\\")
        .replacingOccurrences(of: "\"", with: "\\\"")
}

@discardableResult
func run(_ path: String, _ args: [String]) -> Int32 {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: path)
    process.arguments = args
    if let null = FileHandle(forWritingAtPath: "/dev/null") {
        process.standardOutput = null
        process.standardError = null
    }

    do {
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus
    } catch {
        return -1
    }
}

func launch(_ path: String, _ args: [String]) {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: path)
    process.arguments = args

    do {
        try process.run()
    } catch {
        showNotification(title: "Walk reminder error", body: "Could not show overlay banner.", speak: false)
    }
}

func showBanner(config: ReminderConfig) {
    let executable = Bundle.main.executablePath ?? CommandLine.arguments[0]
    var args = [
        "--overlay",
        "--overlay-title", config.bannerTitle,
        "--overlay-body", config.bannerDescription,
        "--overlay-color", config.bannerColorHex,
        "--overlay-duration", "\(config.overlayDurationSeconds)"
    ]

    if config.soundEnabled {
        args.append(contentsOf: ["--overlay-sound", config.soundName])
    }

    launch(executable, args)
}

func showNotification(title: String, body: String, speak: Bool) {
    let script = """
    display notification "\(shellEscapeForAppleScript(body))" with title "\(shellEscapeForAppleScript(title))" sound name "Glass"
    """

    _ = run("/usr/bin/osascript", ["-e", script])

    if speak {
        _ = run("/usr/bin/say", [body])
    }
}

func color(from hex: String, fallback: NSColor = .systemGreen) -> NSColor {
    var value = hex.trimmingCharacters(in: .whitespacesAndNewlines)
    if value.hasPrefix("#") {
        value.removeFirst()
    }

    guard value.count == 6, let intValue = Int(value, radix: 16) else {
        return fallback
    }

    let red = CGFloat((intValue >> 16) & 0xff) / 255
    let green = CGFloat((intValue >> 8) & 0xff) / 255
    let blue = CGFloat(intValue & 0xff) / 255
    return NSColor(calibratedRed: red, green: green, blue: blue, alpha: 1)
}

func hex(from color: NSColor) -> String {
    let rgb = color.usingColorSpace(.sRGB) ?? color
    let red = Int(round(rgb.redComponent * 255))
    let green = Int(round(rgb.greenComponent * 255))
    let blue = Int(round(rgb.blueComponent * 255))
    return String(format: "#%02X%02X%02X", red, green, blue)
}

func soundDirectories() -> [URL] {
    [
        URL(fileURLWithPath: "\(NSHomeDirectory())/Library/Sounds", isDirectory: true),
        URL(fileURLWithPath: "/Library/Sounds", isDirectory: true),
        URL(fileURLWithPath: "/System/Library/Sounds", isDirectory: true)
    ]
}

func availableSoundNames() -> [String] {
    let fallback = [
        "Basso", "Blow", "Bottle", "Frog", "Funk", "Glass", "Hero",
        "Morse", "Ping", "Pop", "Purr", "Sosumi", "Submarine", "Tink"
    ]
    var names = Set(fallback)
    let extensions = Set(["aiff", "aif", "wav", "mp3", "m4a", "caf"])

    for directory in soundDirectories() {
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            continue
        }

        for url in urls where extensions.contains(url.pathExtension.lowercased()) {
            names.insert(url.deletingPathExtension().lastPathComponent)
        }
    }

    return names.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
}

func soundURL(named name: String) -> URL? {
    let extensions = ["aiff", "aif", "wav", "mp3", "m4a", "caf"]

    for directory in soundDirectories() {
        for pathExtension in extensions {
            let url = directory
                .appendingPathComponent(name)
                .appendingPathExtension(pathExtension)

            if FileManager.default.fileExists(atPath: url.path) {
                return url
            }
        }
    }

    return nil
}

var retainedOverlaySound: NSSound?

func playBannerSound(named name: String) {
    let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedName.isEmpty else {
        return
    }

    if let sound = NSSound(named: NSSound.Name(trimmedName)) {
        retainedOverlaySound = sound
        sound.play()
        return
    }

    if let url = soundURL(named: trimmedName),
       let sound = NSSound(contentsOf: url, byReference: true) {
        retainedOverlaySound = sound
        sound.play()
    }
}

func runOverlay(title: String, body: String, colorHex: String, duration: TimeInterval, soundName: String?) {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)

    guard let screen = NSScreen.main ?? NSScreen.screens.first else {
        return
    }

    let accentColor = color(from: colorHex)
    let visibleFrame = screen.visibleFrame
    let panelWidth = min(max(visibleFrame.width - 40, 340), 660)
    let panelHeight: CGFloat = 126
    let panelX = visibleFrame.midX - panelWidth / 2
    let panelY = visibleFrame.maxY - panelHeight - 30

    let panel = NSPanel(
        contentRect: NSRect(x: panelX, y: panelY, width: panelWidth, height: panelHeight),
        styleMask: [.borderless, .nonactivatingPanel],
        backing: .buffered,
        defer: false
    )

    panel.level = .statusBar
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
    panel.backgroundColor = .clear
    panel.isOpaque = false
    panel.hasShadow = true
    panel.ignoresMouseEvents = true
    panel.alphaValue = 0

    let visualEffect = NSVisualEffectView(frame: panel.contentView?.bounds ?? .zero)
    visualEffect.translatesAutoresizingMaskIntoConstraints = false
    visualEffect.material = .hudWindow
    visualEffect.blendingMode = .behindWindow
    visualEffect.state = .active
    visualEffect.wantsLayer = true
    visualEffect.layer?.cornerRadius = 18
    visualEffect.layer?.masksToBounds = true

    let accent = NSView()
    accent.translatesAutoresizingMaskIntoConstraints = false
    accent.wantsLayer = true
    accent.layer?.backgroundColor = accentColor.cgColor
    accent.layer?.cornerRadius = 3

    let dot = NSView()
    dot.translatesAutoresizingMaskIntoConstraints = false
    dot.wantsLayer = true
    dot.layer?.backgroundColor = accentColor.withAlphaComponent(0.35).cgColor
    dot.layer?.cornerRadius = 18

    let titleLabel = NSTextField(labelWithString: title)
    titleLabel.translatesAutoresizingMaskIntoConstraints = false
    titleLabel.font = .systemFont(ofSize: 18, weight: .semibold)
    titleLabel.textColor = .white
    titleLabel.lineBreakMode = .byTruncatingTail
    titleLabel.maximumNumberOfLines = 1

    let bodyLabel = NSTextField(wrappingLabelWithString: body)
    bodyLabel.translatesAutoresizingMaskIntoConstraints = false
    bodyLabel.font = .systemFont(ofSize: 14, weight: .regular)
    bodyLabel.textColor = NSColor.white.withAlphaComponent(0.86)
    bodyLabel.maximumNumberOfLines = 2

    let textStack = NSStackView(views: [titleLabel, bodyLabel])
    textStack.translatesAutoresizingMaskIntoConstraints = false
    textStack.orientation = .vertical
    textStack.spacing = 6
    textStack.alignment = .leading
    textStack.distribution = .fill

    let container = NSView()
    container.translatesAutoresizingMaskIntoConstraints = false
    container.wantsLayer = true
    container.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.38).cgColor
    container.layer?.cornerRadius = 18

    let contentView = NSView()
    panel.contentView = contentView
    contentView.addSubview(visualEffect)
    visualEffect.addSubview(container)
    container.addSubview(accent)
    container.addSubview(dot)
    container.addSubview(textStack)

    NSLayoutConstraint.activate([
        visualEffect.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
        visualEffect.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
        visualEffect.topAnchor.constraint(equalTo: contentView.topAnchor),
        visualEffect.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

        container.leadingAnchor.constraint(equalTo: visualEffect.leadingAnchor),
        container.trailingAnchor.constraint(equalTo: visualEffect.trailingAnchor),
        container.topAnchor.constraint(equalTo: visualEffect.topAnchor),
        container.bottomAnchor.constraint(equalTo: visualEffect.bottomAnchor),

        accent.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 20),
        accent.topAnchor.constraint(equalTo: container.topAnchor, constant: 24),
        accent.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -24),
        accent.widthAnchor.constraint(equalToConstant: 6),

        dot.leadingAnchor.constraint(equalTo: accent.trailingAnchor, constant: 16),
        dot.centerYAnchor.constraint(equalTo: container.centerYAnchor),
        dot.widthAnchor.constraint(equalToConstant: 36),
        dot.heightAnchor.constraint(equalToConstant: 36),

        textStack.leadingAnchor.constraint(equalTo: dot.trailingAnchor, constant: 16),
        textStack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -24),
        textStack.centerYAnchor.constraint(equalTo: container.centerYAnchor)
    ])

    panel.orderFrontRegardless()

    if let soundName {
        playBannerSound(named: soundName)
    }

    NSAnimationContext.runAnimationGroup { context in
        context.duration = 0.18
        panel.animator().alphaValue = 1
    }

    DispatchQueue.main.asyncAfter(deadline: .now() + duration) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.22
            panel.animator().alphaValue = 0
        } completionHandler: {
            app.terminate(nil)
        }
    }

    app.run()
}

func showTestNotification(options: Options) {
    showNotification(
        title: "Walk reminder test",
        body: "If you see this, macOS notifications are working.",
        speak: options.speak
    )
}

func logEvent(_ message: String) {
    let timestamp = ISO8601DateFormatter().string(from: Date())
    print("[\(timestamp)] \(message)")
    fflush(stdout)
}

func activeSource(_ snapshot: Snapshot) -> String {
    if snapshot.activeWindows.contains(where: { $0.owner == "WebexLog" }) {
        return snapshot.logReason ?? "log"
    }
    return "window"
}

func currentSource(_ snapshot: Snapshot) -> String {
    snapshot.logReason ?? activeSource(snapshot)
}

func formatDuration(_ seconds: TimeInterval) -> String {
    let totalSeconds = max(0, Int(seconds.rounded()))
    let minutes = totalSeconds / 60
    let remainder = totalSeconds % 60
    return "\(minutes)m \(remainder)s"
}

func printSnapshot(_ snapshot: Snapshot, state: ReminderState, now: Date, options: Options) {
    let timestamp = ISO8601DateFormatter().string(from: now)
    print("[\(timestamp)] active=\(snapshot.isCallActive) sharing=\(snapshot.isSharingScreen) inCall=\(state.inCall) paused=\(state.stretchReminderPausedForSharing) pendingEnd=\(state.pendingEndReminderAfterSharing)")
    print("  screenRecordingAccess=\(CGPreflightScreenCaptureAccess())")
    print("  logReason=\(snapshot.logReason ?? "none")")
    if !snapshot.activeLogCallIds.isEmpty {
        print("  activeLogCallCount=\(snapshot.activeLogCallIds.count)")
    }
    if !snapshot.endedLogCallIds.isEmpty {
        print("  endedLogCallCount=\(snapshot.endedLogCallIds.count)")
    }

    let apps = runningWebexApps()
    if apps.isEmpty {
        print("  No running Webex-like apps found by NSWorkspace.")
    } else {
        for app in apps {
            print("  app name=\"\(app.name)\" bundle=\"\(app.bundleIdentifier)\" pid=\(app.pid)")
        }
    }

    if let anchor = state.stretchAnchorAt {
        let elapsed = now.timeIntervalSince(anchor)
        let config = ConfigStore.load()
        let anchorDueAt = anchor.addingTimeInterval(bannerInterval(config: config))
        let cooldownDueAt = nextBannerAllowedAt(state: state, config: config) ?? Date.distantPast
        let nextDueAt = max(anchorDueAt, cooldownDueAt)
        let untilNext = nextDueAt.timeIntervalSince(now)
        print("  stretch elapsed=\(formatDuration(elapsed)) nextDueIn=\(formatDuration(untilNext))")
    }
    if let lastBannerShownAt = state.lastBannerShownAt {
        print("  lastBannerShownAt=\(ISO8601DateFormatter().string(from: lastBannerShownAt))")
    }

    if snapshot.allWebexWindows.isEmpty {
        print("  No visible Webex windows found.")
    }

    for window in snapshot.allWebexWindows {
        let activeMark = snapshot.activeWindows.contains(window) ? "active" : "-"
        let sharingMark = snapshot.sharingWindows.contains(window) ? "sharing" : "-"
        print("  \(activeMark),\(sharingMark) owner=\(window.owner) pid=\(window.pid) hasTitle=\(window.hasTitle) bounds=\(window.x),\(window.y) \(window.width)x\(window.height) area=\(window.area)")
    }


    fflush(stdout)
}

func shouldShowPeriodicReminder(snapshot: Snapshot, config: ReminderConfig) -> Bool {
    if snapshot.isSharingScreen {
        return config.showDuringScreenSharing
    }
    return config.showDuringCall
}

func shouldPausePeriodicReminder(snapshot: Snapshot, config: ReminderConfig) -> Bool {
    snapshot.isSharingScreen && config.showDuringCall && !config.showDuringScreenSharing
}

func bannerInterval(config: ReminderConfig) -> TimeInterval {
    TimeInterval(max(1, config.frequencyMinutes) * 60)
}

func nextBannerAllowedAt(state: ReminderState, config: ReminderConfig) -> Date? {
    state.lastBannerShownAt?.addingTimeInterval(bannerInterval(config: config))
}

func canShowTimedBanner(state: ReminderState, now: Date, config: ReminderConfig) -> Bool {
    guard let allowedAt = nextBannerAllowedAt(state: state, config: config) else {
        return true
    }
    return now >= allowedAt
}

func canShowBannerNow(snapshot: Snapshot, config: ReminderConfig) -> Bool {
    !snapshot.isSharingScreen || config.showDuringScreenSharing
}

@discardableResult
func showTimedBanner(kind: String, snapshot: Snapshot, state: ReminderState, now: Date, config: ReminderConfig) -> Bool {
    guard canShowTimedBanner(state: state, now: now, config: config) else {
        let allowedAt = nextBannerAllowedAt(state: state, config: config) ?? now
        logEvent("\(kind) skipped because cooldown is active nextAllowedAt=\(ISO8601DateFormatter().string(from: allowedAt)) source=\(currentSource(snapshot))")
        return false
    }

    guard canShowBannerNow(snapshot: snapshot, config: config) else {
        logEvent("\(kind) skipped because screen sharing is active source=\(currentSource(snapshot))")
        return false
    }

    logEvent("showing \(kind) source=\(currentSource(snapshot))")
    showBanner(config: config)
    state.lastBannerShownAt = now
    return true
}

func showJoinReminderIfAllowed(snapshot: Snapshot, state: ReminderState, now: Date, config: ReminderConfig) {
    guard config.showOnJoin else {
        return
    }
    _ = showTimedBanner(kind: "join reminder", snapshot: snapshot, state: state, now: now, config: config)
}

func showEndReminderOrDefer(snapshot: Snapshot, state: ReminderState, now: Date, config: ReminderConfig) {
    guard config.showOnEnd else {
        state.pendingEndReminderAfterSharing = false
        return
    }

    guard !snapshot.isCallActive else {
        logEvent("end reminder skipped because call is still active source=\(currentSource(snapshot))")
        state.pendingEndReminderAfterSharing = false
        return
    }

    guard canShowTimedBanner(state: state, now: now, config: config) else {
        let allowedAt = nextBannerAllowedAt(state: state, config: config) ?? now
        logEvent("end reminder skipped because cooldown is active nextAllowedAt=\(ISO8601DateFormatter().string(from: allowedAt)) source=\(currentSource(snapshot))")
        state.pendingEndReminderAfterSharing = false
        return
    }

    if canShowBannerNow(snapshot: snapshot, config: config) {
        _ = showTimedBanner(kind: "end reminder", snapshot: snapshot, state: state, now: now, config: config)
    } else {
        state.pendingEndReminderAfterSharing = true
        logEvent("end reminder deferred because screen sharing is active source=\(currentSource(snapshot))")
    }
}

func clearActiveCallState(_ state: ReminderState) {
    state.inCall = false
    state.lastActiveSeenAt = nil
    state.stretchAnchorAt = nil
    state.stretchReminderPausedForSharing = false
    state.activeCallIds.removeAll()
}

func updateState(snapshot: Snapshot, state: ReminderState, now: Date, config: ReminderConfig, options: Options) {
    if !config.showOnEnd {
        state.pendingEndReminderAfterSharing = false
    } else if state.pendingEndReminderAfterSharing && canShowBannerNow(snapshot: snapshot, config: config) {
        let shown = showTimedBanner(kind: "deferred end reminder", snapshot: snapshot, state: state, now: now, config: config)
        if shown || !canShowTimedBanner(state: state, now: now, config: config) {
            state.pendingEndReminderAfterSharing = false
        }
    }

    if !snapshot.endedLogCallIds.isEmpty {
        logEvent("call ended count=\(snapshot.endedLogCallIds.count) source=\(currentSource(snapshot))")
        showEndReminderOrDefer(snapshot: snapshot, state: state, now: now, config: config)

        if !snapshot.isCallActive {
            clearActiveCallState(state)
            return
        }
    }

    if snapshot.isCallActive {
        let currentLogCallIds = Set(snapshot.activeLogCallIds)
        let newlyActiveLogCallIds = currentLogCallIds.subtracting(state.activeCallIds)

        state.lastActiveSeenAt = now

        if !state.inCall {
            state.inCall = true
            state.stretchAnchorAt = now
            state.stretchReminderPausedForSharing = false
            state.activeCallIds = currentLogCallIds
            logEvent("call detected active=true sharing=\(snapshot.isSharingScreen) source=\(activeSource(snapshot))")

            showJoinReminderIfAllowed(snapshot: snapshot, state: state, now: now, config: config)
            return
        }

        if !newlyActiveLogCallIds.isEmpty {
            state.activeCallIds.formUnion(newlyActiveLogCallIds)
            state.stretchAnchorAt = now
            state.stretchReminderPausedForSharing = false
            logEvent("new call detected count=\(newlyActiveLogCallIds.count) source=\(activeSource(snapshot))")

            showJoinReminderIfAllowed(snapshot: snapshot, state: state, now: now, config: config)
            return
        }

        if !currentLogCallIds.isEmpty {
            state.activeCallIds = currentLogCallIds
        }

        guard let anchor = state.stretchAnchorAt else {
            state.stretchAnchorAt = now
            state.stretchReminderPausedForSharing = false
            return
        }

        let stretchInterval = TimeInterval(max(1, config.frequencyMinutes) * 60)
        let anchorDueAt = anchor.addingTimeInterval(stretchInterval)
        let cooldownDueAt = nextBannerAllowedAt(state: state, config: config) ?? Date.distantPast
        let reminderDue = now >= max(anchorDueAt, cooldownDueAt)

        if state.stretchReminderPausedForSharing {
            if shouldShowPeriodicReminder(snapshot: snapshot, config: config),
               canShowTimedBanner(state: state, now: now, config: config) {
                logEvent("paused stretch reminder released source=\(currentSource(snapshot))")
                if showTimedBanner(kind: "stretch reminder", snapshot: snapshot, state: state, now: now, config: config) {
                    state.stretchAnchorAt = now
                    state.stretchReminderPausedForSharing = false
                }
            }
            return
        }

        if reminderDue {
            if shouldPausePeriodicReminder(snapshot: snapshot, config: config) {
                state.stretchReminderPausedForSharing = true
                logEvent("stretch reminder paused because screen sharing is active source=\(currentSource(snapshot))")
            } else if shouldShowPeriodicReminder(snapshot: snapshot, config: config) {
                if showTimedBanner(kind: "stretch reminder", snapshot: snapshot, state: state, now: now, config: config) {
                    state.stretchAnchorAt = now
                }
            }
        }

        return
    }

    guard state.inCall else {
        return
    }

    let lastActive = state.lastActiveSeenAt ?? now
    if now.timeIntervalSince(lastActive) >= options.endGrace {
        logEvent("call ended source=\(currentSource(snapshot))")
        showEndReminderOrDefer(snapshot: snapshot, state: state, now: now, config: config)
        clearActiveCallState(state)
    }
}

func runAgent(options: Options) {
    let state = ReminderState()
    let logMonitor = WebexLogMonitor()
    logEvent("walk-reminder agent started")

    repeat {
        autoreleasepool {
            let now = Date()
            let config = ConfigStore.load()
            logMonitor.poll()
            let snapshot = takeSnapshot(logMonitor: logMonitor)

            if options.debug || options.once {
                printSnapshot(snapshot, state: state, now: now, options: options)
            }

            updateState(snapshot: snapshot, state: state, now: now, config: config, options: options)
        }

        if options.once {
            break
        }

        Thread.sleep(forTimeInterval: options.pollInterval)
    } while true
}

func runSelfTest(options: Options) {
    var config = ConfigStore.load()
    config.showOnJoin = false
    config.showOnEnd = true
    config.showDuringCall = true
    config.showDuringScreenSharing = false
    config.frequencyMinutes = 30
    config.bannerTitle = "Walk reminder self-test"
    config.bannerDescription = "This is a simulated reminder."
    config.overlayDurationSeconds = 2

    let state = ReminderState()
    let base = Date()

    let steps: [(String, Snapshot, TimeInterval)] = [
        ("Call starts", simulatedSnapshot(active: true, sharing: false), 0),
        ("30-minute reminder becomes due while sharing", simulatedSnapshot(active: true, sharing: true), 30 * 60),
        ("Sharing stops, paused reminder should show", simulatedSnapshot(active: true, sharing: false), 30 * 60 + 5),
        ("Call disappears", simulatedSnapshot(active: false, sharing: false), 30 * 60 + 10),
        ("End grace expires, ended reminder should be skipped by cooldown", simulatedSnapshot(active: false, sharing: false), 30 * 60 + 10 + options.endGrace)
    ]

    for (label, snapshot, offset) in steps {
        let now = base.addingTimeInterval(offset)
        print("SELF TEST: \(label)")
        printSnapshot(snapshot, state: state, now: now, options: options)
        updateState(snapshot: snapshot, state: state, now: now, config: config, options: options)
    }
}

func showAlert(title: String, message: String) {
    DispatchQueue.main.async {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.runModal()
    }
}

func userID() -> String {
    "\(getuid())"
}

func launchAgentPlistURL() -> URL {
    FileManager.default
        .homeDirectoryForCurrentUser
        .appendingPathComponent("Library/LaunchAgents/\(serviceLabel).plist")
}

func currentExecutablePath() -> String {
    Bundle.main.executablePath ?? CommandLine.arguments[0]
}

func launchAgentPlist() -> [String: Any] {
    [
        "Label": serviceLabel,
        "ProgramArguments": [
            currentExecutablePath(),
            "--agent"
        ],
        "RunAtLoad": true,
        "KeepAlive": true,
        "StandardOutPath": "\(NSHomeDirectory())/Library/Logs/walk-reminder.log",
        "StandardErrorPath": "\(NSHomeDirectory())/Library/Logs/walk-reminder.err.log"
    ]
}

@discardableResult
func writeLaunchAgentPlist() -> Bool {
    do {
        try FileManager.default.createDirectory(
            at: launchAgentPlistURL().deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs", isDirectory: true),
            withIntermediateDirectories: true
        )

        let data = try PropertyListSerialization.data(
            fromPropertyList: launchAgentPlist(),
            format: .xml,
            options: 0
        )
        try data.write(to: launchAgentPlistURL(), options: .atomic)
        return true
    } catch {
        logEvent("failed to write LaunchAgent plist: \(error.localizedDescription)")
        return false
    }
}

func launchctl(_ arguments: [String]) -> Int32 {
    run("/bin/launchctl", arguments)
}

func isServiceRunning() -> Bool {
    launchctl(["print", "gui/\(userID())/\(serviceLabel)"]) == 0
}

func startService() {
    let plist = launchAgentPlistURL().path
    _ = launchctl(["bootout", "gui/\(userID())/\(serviceLabel)"])
    for _ in 0..<20 {
        if !isServiceRunning() {
            break
        }
        Thread.sleep(forTimeInterval: 0.25)
    }

    guard writeLaunchAgentPlist() else {
        return
    }

    if launchctl(["bootstrap", "gui/\(userID())", plist]) == 0 {
        _ = launchctl(["enable", "gui/\(userID())/\(serviceLabel)"])
    }
}

func stopService() {
    _ = launchctl(["bootout", "gui/\(userID())/\(serviceLabel)"])
}

func uninstallService() {
    stopService()
    try? FileManager.default.removeItem(at: launchAgentPlistURL())
}

final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let window: NSWindow
    private let statusLabel = NSTextField(labelWithString: "")
    private let showOnJoin = NSButton(checkboxWithTitle: "Show when call or meeting starts", target: nil, action: nil)
    private let showOnEnd = NSButton(checkboxWithTitle: "Show when call or meeting ends", target: nil, action: nil)
    private let showDuringCall = NSButton(checkboxWithTitle: "Show periodically during calls", target: nil, action: nil)
    private let showDuringScreenSharing = NSButton(checkboxWithTitle: "Show periodically while sharing screen", target: nil, action: nil)
    private let frequencyField = NSTextField(string: "")
    private let frequencyStepper = NSStepper()
    private let titleField = NSTextField(string: "")
    private let descriptionField = NSTextField(string: "")
    private let colorWell = NSColorWell()
    private let soundEnabled = NSButton(checkboxWithTitle: "Play sound with banner", target: nil, action: nil)
    private let soundPopup = NSPopUpButton()
    private let soundPreviewButton = NSButton(title: "Preview Sound", target: nil, action: nil)
    private let saveButton = NSButton(title: "Save Settings", target: nil, action: nil)
    private let startButton = NSButton(title: "Start Service", target: nil, action: nil)
    private let stopButton = NSButton(title: "Stop Service", target: nil, action: nil)
    private let testButton = NSButton(title: "Test Banner", target: nil, action: nil)
    private var timer: Timer?

    override init() {
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 660, height: 660),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        super.init()
        window.title = appDisplayName
        window.center()
        window.delegate = self
        window.minSize = NSSize(width: 620, height: 620)
        buildUI()
        loadConfig()
        refreshStatus()
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            self?.refreshStatus()
        }
    }

    func show() {
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        window.orderOut(nil)
        return false
    }

    private func buildUI() {
        let root = NSStackView()
        root.translatesAutoresizingMaskIntoConstraints = false
        root.orientation = .vertical
        root.spacing = 18
        root.alignment = .leading

        let header = NSStackView()
        header.orientation = .horizontal
        header.spacing = 16
        header.alignment = .centerY

        let iconView = NSImageView()
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.image = NSImage(named: "walking") ?? NSImage(named: "WalkReminder")
        iconView.widthAnchor.constraint(equalToConstant: 72).isActive = true
        iconView.heightAnchor.constraint(equalToConstant: 72).isActive = true

        let title = NSTextField(labelWithString: "Walk Reminder")
        title.font = .systemFont(ofSize: 28, weight: .bold)
        title.textColor = .labelColor

        let subtitle = NSTextField(wrappingLabelWithString: "Configure when Webex walk reminders appear and how the overlay looks.")
        subtitle.font = .systemFont(ofSize: 13)
        subtitle.textColor = .secondaryLabelColor

        let titleStack = NSStackView(views: [title, subtitle])
        titleStack.orientation = .vertical
        titleStack.spacing = 4
        titleStack.alignment = .leading

        header.addArrangedSubview(iconView)
        header.addArrangedSubview(titleStack)

        statusLabel.font = .systemFont(ofSize: 13, weight: .medium)

        let triggerBox = section(title: "Reminder Triggers", views: [
            showOnJoin,
            showOnEnd,
            showDuringCall,
            showDuringScreenSharing
        ])

        frequencyField.alignment = .center
        frequencyField.widthAnchor.constraint(equalToConstant: 58).isActive = true
        frequencyStepper.minValue = 1
        frequencyStepper.maxValue = 240
        frequencyStepper.increment = 1
        frequencyStepper.target = self
        frequencyStepper.action = #selector(stepperChanged)

        let frequencyLabel = NSTextField(labelWithString: "Minutes between periodic banners")
        frequencyLabel.font = .systemFont(ofSize: 13)
        let frequencyRow = NSStackView(views: [frequencyField, frequencyStepper, frequencyLabel])
        frequencyRow.orientation = .horizontal
        frequencyRow.spacing = 10
        frequencyRow.alignment = .centerY

        titleField.placeholderString = "Banner title"
        descriptionField.placeholderString = "Banner description"
        colorWell.widthAnchor.constraint(equalToConstant: 72).isActive = true

        let colorLabel = NSTextField(labelWithString: "Banner color")
        let colorRow = NSStackView(views: [colorWell, colorLabel])
        colorRow.orientation = .horizontal
        colorRow.spacing = 10
        colorRow.alignment = .centerY

        soundEnabled.target = self
        soundEnabled.action = #selector(soundEnabledChanged)
        soundPopup.widthAnchor.constraint(equalToConstant: 180).isActive = true
        soundPreviewButton.bezelStyle = .rounded
        soundPreviewButton.target = self
        soundPreviewButton.action = #selector(previewSoundClicked)

        let soundRow = NSStackView(views: [soundEnabled, soundPopup, soundPreviewButton])
        soundRow.orientation = .horizontal
        soundRow.spacing = 10
        soundRow.alignment = .centerY

        let messageBox = section(title: "Banner", views: [
            labeledField("Title", field: titleField),
            labeledField("Description", field: descriptionField),
            frequencyRow,
            colorRow,
            soundRow
        ])

        saveButton.bezelStyle = .rounded
        saveButton.target = self
        saveButton.action = #selector(saveClicked)
        startButton.bezelStyle = .rounded
        startButton.target = self
        startButton.action = #selector(startClicked)
        stopButton.bezelStyle = .rounded
        stopButton.target = self
        stopButton.action = #selector(stopClicked)
        testButton.bezelStyle = .rounded
        testButton.target = self
        testButton.action = #selector(testClicked)

        let buttons = NSStackView(views: [saveButton, startButton, stopButton, testButton])
        buttons.orientation = .horizontal
        buttons.spacing = 10

        let battery = NSTextField(wrappingLabelWithString: "Battery impact: very low. The agent polls local Webex state/logs every few seconds, does no network calls, and only draws UI when a banner appears.")
        battery.font = .systemFont(ofSize: 12)
        battery.textColor = .secondaryLabelColor

        root.addArrangedSubview(header)
        root.addArrangedSubview(statusLabel)
        root.addArrangedSubview(triggerBox)
        root.addArrangedSubview(messageBox)
        root.addArrangedSubview(buttons)
        root.addArrangedSubview(battery)

        window.contentView = NSView()
        window.contentView?.addSubview(root)

        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: window.contentView!.leadingAnchor, constant: 24),
            root.trailingAnchor.constraint(equalTo: window.contentView!.trailingAnchor, constant: -24),
            root.topAnchor.constraint(equalTo: window.contentView!.topAnchor, constant: 24),
            root.bottomAnchor.constraint(lessThanOrEqualTo: window.contentView!.bottomAnchor, constant: -24)
        ])
    }

    private func section(title: String, views: [NSView]) -> NSBox {
        let box = NSBox()
        box.title = title
        box.boxType = .primary
        box.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView(views: views)
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.orientation = .vertical
        stack.spacing = 10
        stack.alignment = .leading

        box.contentView = NSView()
        box.contentView?.addSubview(stack)

        NSLayoutConstraint.activate([
            box.widthAnchor.constraint(equalToConstant: 612),
            stack.leadingAnchor.constraint(equalTo: box.contentView!.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: box.contentView!.trailingAnchor, constant: -12),
            stack.topAnchor.constraint(equalTo: box.contentView!.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: box.contentView!.bottomAnchor, constant: -12)
        ])

        return box
    }

    private func labeledField(_ label: String, field: NSTextField) -> NSStackView {
        let labelView = NSTextField(labelWithString: label)
        labelView.widthAnchor.constraint(equalToConstant: 86).isActive = true
        field.widthAnchor.constraint(equalToConstant: 470).isActive = true

        let row = NSStackView(views: [labelView, field])
        row.orientation = .horizontal
        row.spacing = 10
        row.alignment = .centerY
        return row
    }

    private func loadConfig() {
        let config = ConfigStore.load()
        showOnJoin.state = config.showOnJoin ? .on : .off
        showOnEnd.state = config.showOnEnd ? .on : .off
        showDuringCall.state = config.showDuringCall ? .on : .off
        showDuringScreenSharing.state = config.showDuringScreenSharing ? .on : .off
        frequencyField.stringValue = "\(config.frequencyMinutes)"
        frequencyStepper.integerValue = config.frequencyMinutes
        titleField.stringValue = config.bannerTitle
        descriptionField.stringValue = config.bannerDescription
        colorWell.color = color(from: config.bannerColorHex)
        soundEnabled.state = config.soundEnabled ? .on : .off
        loadSoundChoices(selectedName: config.soundName)
        updateSoundControls()
    }

    private func currentConfig() -> ReminderConfig {
        var config = ConfigStore.load()
        config.showOnJoin = showOnJoin.state == .on
        config.showOnEnd = showOnEnd.state == .on
        config.showDuringCall = showDuringCall.state == .on
        config.showDuringScreenSharing = showDuringScreenSharing.state == .on
        config.frequencyMinutes = max(1, frequencyField.integerValue)
        config.bannerTitle = titleField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Walk reminder" : titleField.stringValue
        config.bannerDescription = descriptionField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Take a short walk if you can." : descriptionField.stringValue
        config.bannerColorHex = hex(from: colorWell.color)
        config.soundEnabled = soundEnabled.state == .on
        config.soundName = soundPopup.selectedItem?.title ?? "Glass"
        return config
    }

    private func loadSoundChoices(selectedName: String) {
        let soundNames = availableSoundNames()
        soundPopup.removeAllItems()
        soundPopup.addItems(withTitles: soundNames)

        if !selectedName.isEmpty && !soundNames.contains(selectedName) {
            soundPopup.addItem(withTitle: selectedName)
        }

        soundPopup.selectItem(withTitle: selectedName)
        if soundPopup.selectedItem == nil {
            soundPopup.selectItem(withTitle: "Glass")
        }
    }

    private func updateSoundControls() {
        let enabled = soundEnabled.state == .on
        soundPopup.isEnabled = enabled
        soundPreviewButton.isEnabled = enabled
    }

    private func refreshStatus() {
        let running = isServiceRunning()
        statusLabel.stringValue = running ? "Service: Running" : "Service: Stopped"
        statusLabel.textColor = running ? .systemGreen : .systemRed
        startButton.isEnabled = !running
        stopButton.isEnabled = running
    }

    @objc private func stepperChanged() {
        frequencyField.integerValue = frequencyStepper.integerValue
    }

    @objc private func soundEnabledChanged() {
        updateSoundControls()
    }

    @objc private func previewSoundClicked() {
        playBannerSound(named: soundPopup.selectedItem?.title ?? "Glass")
    }

    @objc private func saveClicked() {
        ConfigStore.save(currentConfig())
        refreshStatus()
    }

    @objc private func startClicked() {
        ConfigStore.save(currentConfig())
        guard !isServiceRunning() else {
            refreshStatus()
            return
        }
        startService()
        refreshStatus()
    }

    @objc private func stopClicked() {
        stopService()
        refreshStatus()
    }

    @objc private func testClicked() {
        ConfigStore.save(currentConfig())
        showBanner(config: currentConfig())
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var controller: SettingsWindowController?
    private var statusItem: NSStatusItem?
    private let statusMenu = NSMenu()
    private let showWindowOnLaunch: Bool
    private let agentOptions: Options?
    private var agentStarted = false

    init(showWindowOnLaunch: Bool, agentOptions: Options? = nil) {
        self.showWindowOnLaunch = showWindowOnLaunch
        self.agentOptions = agentOptions
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(showWindowOnLaunch ? .regular : .accessory)
        setupStatusItem()

        if let agentOptions {
            startAgentLoop(options: agentOptions)
        }

        if showWindowOnLaunch {
            openSettings()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettings()
        return true
    }

    func menuWillOpen(_ menu: NSMenu) {
        rebuildStatusMenu()
    }

    private func setupStatusItem() {
        statusMenu.delegate = self
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem?.menu = statusMenu

        if let button = statusItem?.button {
            if let image = NSImage(named: "walking")?.copy() as? NSImage {
                image.size = NSSize(width: 18, height: 18)
                button.image = image
                button.imagePosition = .imageOnly
            } else if let image = NSImage(systemSymbolName: "figure.walk", accessibilityDescription: appDisplayName) {
                button.image = image
                button.imagePosition = .imageOnly
            } else {
                button.title = "Walk"
            }
            button.toolTip = appDisplayName
        }

        rebuildStatusMenu()
    }

    private func rebuildStatusMenu() {
        statusMenu.removeAllItems()

        let running = isServiceRunning()
        let status = NSMenuItem(title: running ? "Service: Running" : "Service: Stopped", action: nil, keyEquivalent: "")
        status.isEnabled = false
        statusMenu.addItem(status)
        statusMenu.addItem(.separator())

        addMenuItem(title: "Open Settings", action: #selector(openSettings))
        addMenuItem(title: "Test Banner", action: #selector(testBannerFromMenu))
        statusMenu.addItem(.separator())
        addMenuItem(title: "Start Service", action: #selector(startServiceFromMenu), enabled: !running)
        addMenuItem(title: "Stop Service", action: #selector(stopServiceFromMenu), enabled: running)

        if agentOptions == nil {
            statusMenu.addItem(.separator())
            addMenuItem(title: "Quit Settings App", action: #selector(quitFromMenu))
        }
    }

    private func addMenuItem(title: String, action: Selector, enabled: Bool = true) {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.isEnabled = enabled
        statusMenu.addItem(item)
    }

    private func startAgentLoop(options: Options) {
        guard !agentStarted else {
            return
        }

        agentStarted = true
        DispatchQueue.global(qos: .utility).async {
            runAgent(options: options)
        }
    }

    @objc private func openSettings() {
        if controller == nil {
            controller = SettingsWindowController()
        }
        controller?.show()
    }

    @objc private func testBannerFromMenu() {
        showBanner(config: ConfigStore.load())
    }

    @objc private func startServiceFromMenu() {
        startService()
        rebuildStatusMenu()
    }

    @objc private func stopServiceFromMenu() {
        stopService()
        rebuildStatusMenu()
    }

    @objc private func quitFromMenu() {
        NSApp.terminate(nil)
    }
}

func runGUI(showWindowOnLaunch: Bool = true, agentOptions: Options? = nil) {
    let app = NSApplication.shared
    let delegate = AppDelegate(showWindowOnLaunch: showWindowOnLaunch, agentOptions: agentOptions)
    app.delegate = delegate
    app.run()
}

let options = parseOptions()

if options.installAgent {
    startService()
    exit(isServiceRunning() ? 0 : 1)
}

if options.uninstallAgent {
    uninstallService()
    exit(0)
}

if options.overlay {
    runOverlay(
        title: options.overlayTitle,
        body: options.overlayBody,
        colorHex: options.overlayColorHex,
        duration: options.overlayDuration,
        soundName: options.overlaySoundName
    )
    exit(0)
}

if options.testOverlay {
    let config = ConfigStore.load()
    runOverlay(
        title: config.bannerTitle,
        body: config.bannerDescription,
        colorHex: config.bannerColorHex,
        duration: TimeInterval(config.overlayDurationSeconds),
        soundName: config.soundEnabled ? config.soundName : nil
    )
    exit(0)
}

if options.testNotification {
    showTestNotification(options: options)
    exit(0)
}

if options.selfTest {
    runSelfTest(options: options)
    exit(0)
}

if options.agent {
    runGUI(showWindowOnLaunch: false, agentOptions: options)
    exit(0)
}

if options.debug || options.once {
    runAgent(options: options)
    exit(0)
}

runGUI()
