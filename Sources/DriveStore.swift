import AppKit
import Combine
import Foundation
import UniformTypeIdentifiers

final class DriveStore: ObservableObject {
    enum ReportFormat {
        case text
        case json
    }

    @Published var drives: [DriveInfo] = []
    @Published var selectedDriveID: String?
    @Published var isLoading = false
    @Published var operationDriveID: String?
    @Published var statusMessage = "正在读取外置硬盘…"
    @Published var isError = false
    @Published var selectedDetailSection = "概览"
    @Published var lastRefreshed: Date?
    /// Latest block-storage counters per drive, refreshed by the live I/O timer.
    @Published var liveStatistics: [String: IOStatistics] = [:]
    /// Recent read/write throughput per drive (newest last).
    @Published var throughputHistory: [String: [ThroughputSample]] = [:]

    /// View state kept here rather than in `@State` so the app builds with the Command Line Tools alone.
    @Published var revealedSerialDriveIDs: Set<String> = []
    @Published var expandedVolumeIDs: Set<String> = []
    @Published var propertySearch = ""
    @Published var collapsedPropertyGroupIDs: Set<String> = []
    /// Temperatures recorded at each scan, newest last.
    @Published var temperatureHistory: [String: [Double]] = [:]

    static let temperatureHistoryLength = 120
    static let backgroundRefreshInterval: TimeInterval = 60

    static let includeSerialKey = "includeSerialInReport"
    static let throughputHistoryLength = 60
    static let throughputInterval: TimeInterval = 1

    private var observers: [NSObjectProtocol] = []
    private var refreshWorkItem: DispatchWorkItem?
    private var needsRefreshAfterLoad = false
    private var keepStatusOnNextRefresh = false
    private var throughputTimer: Timer?
    private var backgroundRefreshTimer: Timer?
    private var incompleteRetries = 0
    private var lastSamples: [String: (date: Date, stats: IOStatistics)] = [:]

    private var includeSerialInReport: Bool {
        UserDefaults.standard.bool(forKey: Self.includeSerialKey)
    }

    var selectedDrive: DriveInfo? {
        drives.first { $0.id == selectedDriveID }
    }

    var mountedVolumeTotal: Int {
        drives.reduce(0) { $0 + $1.mountedVolumeCount }
    }

    var worstHealth: HealthLevel? {
        drives.map(\.health.level).max()
    }

    init() {
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification, NSWorkspace.didRenameVolumeNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.scheduleRefresh()
            })
        }
        let timer = Timer(timeInterval: Self.throughputInterval, repeats: true) { [weak self] _ in
            self?.sampleThroughput()
        }
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        throughputTimer = timer

        // Re-read S.M.A.R.T. periodically so temperature and counters stay current.
        let refreshTimer = Timer(timeInterval: Self.backgroundRefreshInterval, repeats: true) { [weak self] _ in
            guard let self, !self.drives.isEmpty, self.operationDriveID == nil, !self.isError else { return }
            self.refresh()
        }
        refreshTimer.tolerance = 5
        RunLoop.main.add(refreshTimer, forMode: .common)
        backgroundRefreshTimer = refreshTimer
    }

    deinit {
        throughputTimer?.invalidate()
        backgroundRefreshTimer?.invalidate()
        observers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
    }

    private func recordTemperatures(_ drives: [DriveInfo]) {
        var history = temperatureHistory.filter { key, _ in drives.contains { $0.id == key } }
        for drive in drives {
            guard let temperature = drive.smart.temperatureCelsius else { continue }
            var samples = history[drive.id] ?? []
            samples.append(Double(temperature))
            if samples.count > Self.temperatureHistoryLength {
                samples.removeFirst(samples.count - Self.temperatureHistoryLength)
            }
            history[drive.id] = samples
        }
        temperatureHistory = history
    }

    func togglePropertyGroup(_ group: RawPropertyGroup) {
        if collapsedPropertyGroupIDs.remove(group.id) == nil { collapsedPropertyGroupIDs.insert(group.id) }
    }

    func setAllPropertyGroups(of drive: DriveInfo, collapsed: Bool) {
        let ids = Set(drive.rawGroups.map(\.id))
        if collapsed { collapsedPropertyGroupIDs.formUnion(ids) } else { collapsedPropertyGroupIDs.subtract(ids) }
    }

    func copyAllProperties(of drive: DriveInfo) {
        let reveal = revealedSerialDriveIDs.contains(drive.id)
        let text = drive.rawGroups.map { group in
            "## \(group.title)  (\(group.source))\n" + group.properties.map {
                "\($0.key) = \($0.isSensitive && !reveal ? "已隐藏" : $0.value)"
            }.joined(separator: "\n")
        }.joined(separator: "\n\n")
        copy(text, label: "全部 \(drive.rawGroups.reduce(0) { $0 + $1.properties.count }) 项属性")
    }

    func toggleSerialVisibility(for drive: DriveInfo) {
        if revealedSerialDriveIDs.remove(drive.id) == nil { revealedSerialDriveIDs.insert(drive.id) }
    }

    func toggleExpanded(_ volume: VolumeInfo) {
        if expandedVolumeIDs.remove(volume.id) == nil { expandedVolumeIDs.insert(volume.id) }
    }

    func statistics(for drive: DriveInfo) -> IOStatistics? {
        liveStatistics[drive.id] ?? drive.ioStatistics
    }

    func latestThroughput(for drive: DriveInfo) -> ThroughputSample? {
        throughputHistory[drive.id]?.last
    }

    /// Polls the IOKit counters (cheap, no subprocess) and turns the deltas into read/write speeds.
    private func sampleThroughput() {
        guard !drives.isEmpty else { return }
        let now = Date()
        var history = throughputHistory
        var statistics = liveStatistics
        for drive in drives {
            guard let current = IORegistryProbe.statistics(bsdName: drive.id) else { continue }
            statistics[drive.id] = current
            if let previous = lastSamples[drive.id] {
                let elapsed = now.timeIntervalSince(previous.date)
                // Counters reset when a drive is reattached; skip that sample instead of showing a negative speed.
                if elapsed > 0, current.bytesRead >= previous.stats.bytesRead, current.bytesWritten >= previous.stats.bytesWritten {
                    let sample = ThroughputSample(
                        date: now,
                        readBytesPerSecond: Double(current.bytesRead - previous.stats.bytesRead) / elapsed,
                        writeBytesPerSecond: Double(current.bytesWritten - previous.stats.bytesWritten) / elapsed
                    )
                    var samples = history[drive.id] ?? []
                    samples.append(sample)
                    if samples.count > Self.throughputHistoryLength {
                        samples.removeFirst(samples.count - Self.throughputHistoryLength)
                    }
                    history[drive.id] = samples
                }
            }
            lastSamples[drive.id] = (now, current)
        }
        let connected = Set(drives.map(\.id))
        lastSamples = lastSamples.filter { connected.contains($0.key) }
        history = history.filter { connected.contains($0.key) }
        statistics = statistics.filter { connected.contains($0.key) }
        if history != throughputHistory { throughputHistory = history }
        if statistics != liveStatistics { liveStatistics = statistics }
    }

    func refresh() {
        // A mount/unmount notification can arrive while a scan is still running; remember it
        // instead of dropping it, otherwise the list can show a stale state until the next event.
        guard !isLoading else {
            needsRefreshAfterLoad = true
            return
        }
        isLoading = true
        needsRefreshAfterLoad = false
        if drives.isEmpty { statusMessage = "正在读取外置硬盘…" }

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let outcome = Result { try DiskService.scanExternalDrives() }
            DispatchQueue.main.async {
                guard let self else { return }
                self.isLoading = false
                switch outcome {
                case .success(let result):
                    self.drives = result
                    self.lastRefreshed = Date()
                    self.recordTemperatures(result)
                    if result.contains(where: { !$0.isInfoComplete }), self.incompleteRetries < 3 {
                        // Some details were missing; try again shortly rather than waiting for the next background refresh.
                        self.incompleteRetries += 1
                        self.scheduleRefresh(delay: 3)
                    } else if result.allSatisfy(\.isInfoComplete) {
                        self.incompleteRetries = 0
                    }
                    if self.selectedDriveID == nil || !result.contains(where: { $0.id == self.selectedDriveID }) {
                        self.selectedDriveID = result.first?.id
                    }
                    if self.keepStatusOnNextRefresh {
                        self.keepStatusOnNextRefresh = false
                    } else if self.operationDriveID == nil {
                        self.isError = false
                        self.statusMessage = result.isEmpty ? "未检测到外置硬盘" : "已读取 \(result.count) 个外置硬盘"
                    }
                case .failure(let error):
                    self.isError = true
                    self.statusMessage = error.localizedDescription
                }
                if self.needsRefreshAfterLoad {
                    self.scheduleRefresh(delay: 0.2)
                }
            }
        }
    }

    func open(_ volume: VolumeInfo) {
        guard let mountPoint = volume.mountPoint else { return }
        NSWorkspace.shared.open(URL(fileURLWithPath: mountPoint, isDirectory: true))
    }

    func isBusy(_ drive: DriveInfo) -> Bool {
        guard let operationDriveID else { return false }
        return operationDriveID == drive.id || drive.volumes.contains { $0.id == operationDriveID }
    }

    func copyReport(for drive: DriveInfo) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(reportDrive(drive).reportText(includeSerialNumber: includeSerialInReport), forType: .string)
        isError = false
        statusMessage = "\(drive.model) 的完整报告已复制"
    }

    func exportReport(for drive: DriveInfo, format: ReportFormat) {
        let panel = NSSavePanel()
        let stamp = DateFormatter.fileStampFormatter.string(from: Date())
        let baseName = "DiskThings-\(drive.model)-\(stamp)"
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        switch format {
        case .text:
            panel.allowedContentTypes = [.plainText]
            panel.nameFieldStringValue = baseName + ".txt"
        case .json:
            panel.allowedContentTypes = [.json]
            panel.nameFieldStringValue = baseName + ".json"
        }
        panel.canCreateDirectories = true
        panel.title = "导出磁盘报告"

        guard panel.runModal() == .OK, let url = panel.url else { return }
        let data: Data
        switch format {
        case .text: data = Data(reportDrive(drive).reportText(includeSerialNumber: includeSerialInReport).utf8)
        case .json: data = reportDrive(drive).reportJSON(includeSerialNumber: includeSerialInReport)
        }
        do {
            try data.write(to: url, options: .atomic)
            isError = false
            statusMessage = "报告已导出到 \(url.lastPathComponent)"
        } catch {
            isError = true
            statusMessage = "导出失败: \(error.localizedDescription)"
        }
    }

    /// The drive with its I/O counters replaced by the latest live sample, so reports are current.
    private func reportDrive(_ drive: DriveInfo) -> DriveInfo {
        var drive = drive
        drive.ioStatistics = statistics(for: drive)
        return drive
    }

    func copy(_ text: String, label: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        isError = false
        statusMessage = "已复制\(label)"
    }

    func mount(_ volume: VolumeInfo) {
        perform("正在挂载 \(volume.name)…", driveID: volume.id, arguments: ["mount", "/dev/\(volume.id)"])
    }

    func unmount(_ volume: VolumeInfo) {
        perform("正在卸载 \(volume.name)…", driveID: volume.id, arguments: ["unmount", "/dev/\(volume.id)"])
    }

    func mountAll(_ drive: DriveInfo) {
        perform("正在挂载 \(drive.model) 的所有卷…", driveID: drive.id, arguments: ["mountDisk", "/dev/\(drive.id)"])
    }

    func unmount(_ drive: DriveInfo) {
        perform("正在卸载 \(drive.model)…", driveID: drive.id, arguments: ["unmountDisk", "/dev/\(drive.id)"])
    }

    func eject(_ drive: DriveInfo) {
        perform("正在安全推出 \(drive.model)…", driveID: drive.id, arguments: ["eject", "/dev/\(drive.id)"])
    }

    /// Ejects every ejectable external drive one after another and reports which ones refused.
    func ejectAll() {
        let targets = drives.filter(\.isEjectable)
        guard operationDriveID == nil, !targets.isEmpty else { return }
        operationDriveID = targets[0].id
        statusMessage = "正在推出全部 \(targets.count) 个外置硬盘…"
        isError = false

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var failures: [String] = []
            for drive in targets {
                DispatchQueue.main.async { self?.operationDriveID = drive.id }
                do {
                    _ = try DiskService.runChecked(["eject", "/dev/\(drive.id)"])
                } catch {
                    failures.append("\(drive.model): \(error.localizedDescription)")
                }
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.operationDriveID = nil
                if failures.isEmpty {
                    self.isError = false
                    self.statusMessage = "已安全推出 \(targets.count) 个外置硬盘"
                } else {
                    self.isError = true
                    self.statusMessage = "\(failures.count) 个硬盘未能推出 — " + failures.joined(separator: "；")
                }
                self.keepStatusOnNextRefresh = true
                self.scheduleRefresh(delay: 0.35)
            }
        }
    }

    private func perform(_ message: String, driveID: String, arguments: [String]) {
        guard operationDriveID == nil else { return }
        operationDriveID = driveID
        statusMessage = message
        isError = false

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                let output = try DiskService.runChecked(arguments)
                DispatchQueue.main.async {
                    self?.operationDriveID = nil
                    self?.statusMessage = output.isEmpty ? "操作完成" : output
                    self?.keepStatusOnNextRefresh = true
                    self?.scheduleRefresh(delay: 0.35)
                }
            } catch {
                DispatchQueue.main.async {
                    self?.operationDriveID = nil
                    self?.isError = true
                    self?.statusMessage = error.localizedDescription
                    self?.keepStatusOnNextRefresh = true
                    self?.scheduleRefresh(delay: 0.8)
                }
            }
        }
    }

    private func scheduleRefresh(delay: TimeInterval = 0.5) {
        refreshWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.refresh() }
        refreshWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }
}
