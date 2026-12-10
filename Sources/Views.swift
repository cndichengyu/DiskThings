import AppKit
import SwiftUI

struct ContentView: View {
    @ObservedObject var store: DriveStore

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 230, ideal: 260, max: 310)
        } detail: {
            Group {
                if let drive = store.selectedDrive {
                    DriveDetailView(drive: drive, store: store)
                } else {
                    EmptyDriveView(isLoading: store.isLoading, refresh: store.refresh)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .frame(minWidth: 820, minHeight: 560)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(action: store.refresh) {
                    Image(systemName: "arrow.clockwise")
                }
                .help("刷新磁盘信息")
                .disabled(store.isLoading || store.operationDriveID != nil)
            }
        }
        .onAppear { store.refresh() }
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 9) {
                    Image(systemName: "externaldrive.connected.to.line.below")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                    Text("DiskThings")
                        .font(.title2.weight(.bold))
                }
                Text(store.drives.isEmpty ? "外置存储设备" : "\(store.drives.count) 台设备 · \(store.mountedVolumeTotal) 个卷已挂载")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.top, 18)
            .padding(.bottom, 12)

            Divider()

            List(selection: $store.selectedDriveID) {
                Section("外置硬盘") {
                    ForEach(store.drives) { drive in
                        DriveRow(drive: drive, isBusy: store.isBusy(drive))
                            .tag(drive.id)
                    }
                }
            }
            .listStyle(.sidebar)

            Divider()
            HStack(spacing: 7) {
                Image(systemName: store.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .foregroundStyle(store.isError ? Color.orange : Color.green)
                Text(store.statusMessage)
                    .font(.caption)
                    .lineLimit(2)
                    .help(store.statusMessage)
                Spacer(minLength: 0)
                if store.isLoading {
                    ProgressView().controlSize(.small)
                }
            }
            .padding(12)
        }
    }
}

struct DriveRow: View {
    let drive: DriveInfo
    let isBusy: Bool

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color.accentColor.opacity(0.12))
                    .frame(width: 36, height: 36)
                Image(systemName: drive.isSolidState ? "externaldrive.fill" : "externaldrive")
                    .foregroundStyle(Color.accentColor)
                    .font(.system(size: 18, weight: .medium))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(drive.model)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                Text("\(ByteCountFormatter.string(fromByteCount: drive.capacity, countStyle: .file)) · \(drive.busProtocol)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            if isBusy {
                ProgressView().controlSize(.small)
            } else if drive.health.level >= .warning {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(drive.health.level.color)
                    .help(drive.health.issues.first?.message ?? drive.health.level.title)
            } else {
                Circle()
                    .fill(drive.mountedVolumeCount > 0 ? Color.green : Color.secondary.opacity(0.4))
                    .frame(width: 7, height: 7)
            }
        }
        .padding(.vertical, 4)
    }
}

struct DriveDetailView: View {
    private enum DetailSection: String, CaseIterable, Identifiable {
        case overview = "概览"
        case health = "健康"
        case connection = "连接与 I/O"
        case volumes = "卷"
        case properties = "全部属性"

        var id: String { rawValue }
    }

    let drive: DriveInfo
    @ObservedObject var store: DriveStore
    private var showSerialNumber: Bool { store.revealedSerialDriveIDs.contains(drive.id) }

    private var isBusy: Bool { store.isBusy(drive) }
    private var selectedSection: DetailSection {
        DetailSection(rawValue: store.selectedDetailSection) ?? .overview
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                header
                sectionPicker
                switch selectedSection {
                case .overview:
                    capacitySection
                    healthSummary
                    LiveThroughputCard(sample: store.latestThroughput(for: drive), history: store.throughputHistory[drive.id] ?? [], compact: true)
                    informationSection
                case .health:
                    healthSection
                case .connection:
                    connectionSection
                case .volumes:
                    volumesSection
                case .properties:
                    AllPropertiesView(drive: drive, store: store)
                }
            }
            .padding(28)
            .frame(maxWidth: 920, alignment: .leading)
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 18) {
            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color(nsColor: .controlBackgroundColor))
                    .frame(width: 76, height: 76)
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color(nsColor: .separatorColor), lineWidth: 1))
                Image(systemName: drive.isSolidState ? "externaldrive.fill" : "externaldrive")
                    .font(.system(size: 38, weight: .medium))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(Color.accentColor)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(drive.model)
                    .font(.system(size: 26, weight: .bold))
                    .lineLimit(2)
                HStack(spacing: 8) {
                    StatusPill(text: drive.busProtocol, color: .blue)
                    if let speed = drive.hardware.usbLinkSpeedBitsPerSecond, speed > 0 {
                        StatusPill(text: HardwareInfo.formatBitRate(speed), color: .purple)
                    } else if let generation = drive.hardware.pcieLinkGeneration {
                        StatusPill(text: "PCIe \(generation).0" + (drive.hardware.pcieLinkWidth.map { " x\($0)" } ?? ""), color: .purple)
                    }
                    if let transport = drive.hardware.transport, transport.hasPrefix("UAS") || transport.hasPrefix("BOT") {
                        StatusPill(text: String(transport.prefix(3)), color: transport.hasPrefix("UAS") ? .teal : .orange)
                    }
                    StatusPill(text: drive.isSolidState ? "固态硬盘" : "机械硬盘", color: drive.isSolidState ? .green : .orange)
                    StatusPill(text: "磁盘 \(drive.id.replacingOccurrences(of: "disk", with: ""))", color: .secondary)
                }
            }

            Spacer()

            HStack(spacing: 10) {
                Menu {
                    Button("复制报告") { store.copyReport(for: drive) }
                    Divider()
                    Button("导出为文本…") { store.exportReport(for: drive, format: .text) }
                    Button("导出为 JSON…") { store.exportReport(for: drive, format: .json) }
                } label: {
                    Image(systemName: "doc.on.doc")
                }
                .menuStyle(.borderedButton)
                .controlSize(.large)
                .fixedSize()
                .help("复制或导出完整磁盘报告")

                Button {
                    store.eject(drive)
                } label: {
                    Label("安全推出", systemImage: "eject.fill")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(isBusy || !drive.isEjectable)
                .help("卸载所有卷并安全推出这台硬盘")
            }
        }
    }

    private var sectionPicker: some View {
        Picker("详细信息", selection: $store.selectedDetailSection) {
            ForEach(DetailSection.allCases) { section in
                Text(section.rawValue).tag(section.rawValue)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(maxWidth: 560)
    }

    private var capacitySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("存储空间", systemImage: "chart.bar.fill")
                    .font(.headline)
                Spacer()
                Text(ByteCountFormatter.string(fromByteCount: drive.capacity, countStyle: .file))
                    .font(.headline.monospacedDigit())
            }

            if drive.volumes.isEmpty {
                UsageBar(ratio: drive.capacity > 0 ? min(1, max(0, Double(drive.used) / Double(drive.capacity))) : 0)
                    .frame(height: 9)
            } else {
                SegmentedCapacityBar(segments: drive.volumes.enumerated().map { index, volume in
                    SegmentedCapacityBar.Segment(
                        id: volume.id,
                        label: volume.name,
                        bytes: volume.used,
                        color: Self.volumePalette[index % Self.volumePalette.count]
                    )
                }, total: drive.capacity)
            }

            HStack {
                LegendDot(color: Color.accentColor, text: "已使用 \(ByteCountFormatter.string(fromByteCount: drive.used, countStyle: .file))")
                Spacer()
                Text("可用空间以各卷信息为准")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color(nsColor: .separatorColor), lineWidth: 1))
    }

    private var informationSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("设备信息").font(.headline)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 14) {
                InfoField(label: "厂商", value: drive.hardware.vendor ?? "未提供")
                InfoField(label: "产品", value: drive.hardware.product ?? drive.mediaName)
                InfoField(label: "固件版本", value: drive.hardware.firmware ?? "未提供")
                serialField
                InfoField(label: "介质名称", value: drive.mediaName)
                InfoField(label: "介质类型", value: drive.hardware.mediumType.map(mediumTypeName) ?? (drive.isSolidState ? "固态" : "未提供"))
                InfoField(label: "容量（字节）", value: drive.capacity.formatted())
                InfoField(label: "连接接口", value: drive.busProtocol)
                InfoField(label: "分区方案", value: drive.partitionScheme)
                InfoField(label: "S.M.A.R.T.", value: drive.smartStatus)
                InfoField(label: "写入权限", value: drive.isWritable ? "可读写" : "只读")
                InfoField(label: "设备标识", value: "/dev/\(drive.id)")
                InfoField(label: "逻辑块大小", value: drive.blockSize > 0 ? "\(drive.blockSize) 字节" : "未提供")
                InfoField(label: "已挂载卷", value: "\(drive.mountedVolumeCount) / \(drive.volumes.count)")
                InfoField(label: "可安全推出", value: drive.isEjectable ? "支持" : "不支持")
                InfoField(label: "可移除介质", value: drive.isRemovable ? "是" : "否")
                InfoField(label: "分区数量", value: "\(drive.partitions.count)")
            }
            if !drive.deviceTreePath.isEmpty {
                InfoField(label: "设备树路径", value: drive.deviceTreePath)
                    .padding(.top, 2)
            }
        }
    }

    static let volumePalette: [Color] = [.accentColor, .teal, .purple, .orange, .pink, .indigo, .green]

    private var serialField: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("序列号").font(.caption).foregroundStyle(.secondary)
            if let serial = drive.hardware.serialNumber {
                HStack(spacing: 6) {
                    Text(showSerialNumber ? serial : HardwareInfo.masked(serial))
                        .font(.callout.weight(.medium).monospaced())
                        .lineLimit(1)
                        .textSelection(.enabled)
                    Button {
                        store.toggleSerialVisibility(for: drive)
                    } label: {
                        Image(systemName: showSerialNumber ? "eye.slash" : "eye")
                            .accessibilityLabel(showSerialNumber ? "隐藏序列号" : "显示序列号")
                    }
                    .buttonStyle(.borderless)
                    .help(showSerialNumber ? "隐藏序列号" : "显示序列号")
                }
            } else {
                Text("未提供").font(.callout.weight(.medium))
            }
        }
    }

    private func mediumTypeName(_ raw: String) -> String {
        switch raw {
        case "Solid State": return "固态"
        case "Rotational": return "机械（旋转）"
        default: return raw
        }
    }

    private var healthSummary: some View {
        HStack(spacing: 16) {
            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(healthColor.opacity(0.12))
                    .frame(width: 52, height: 52)
                Image(systemName: healthSymbol)
                    .font(.system(size: 25, weight: .semibold))
                    .foregroundStyle(healthColor)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text("硬盘健康")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(drive.health.level.title)
                    .font(.title3.weight(.semibold))
                Text(drive.health.issues.first?.message ?? "S.M.A.R.T. \(drive.smartStatus)")
                    .font(.caption)
                    .foregroundStyle(drive.health.issues.isEmpty ? Color.secondary : drive.health.level.color)
                    .lineLimit(1)
            }
            Spacer()
            SummaryValue(label: "温度", value: drive.smart.temperatureCelsius.map { "\($0) C" } ?? "未提供")
            SummaryValue(label: "通电时间", value: drive.smart.powerOnHours.map { "\($0) 小时" } ?? "未提供")
            SummaryValue(label: "剩余寿命", value: drive.smart.remainingLifePercent.map { "\($0)%" } ?? "未提供")
            Button("查看全部") { store.selectedDetailSection = DetailSection.health.rawValue }
                .buttonStyle(.borderless)
        }
        .padding(16)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color(nsColor: .separatorColor), lineWidth: 1))
    }

    private var healthSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(healthColor.opacity(0.12))
                        .frame(width: 56, height: 56)
                    Image(systemName: healthSymbol)
                        .font(.system(size: 28, weight: .semibold))
                        .foregroundStyle(healthColor)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("健康评估：\(drive.health.level.title)")
                        .font(.title3.weight(.semibold))
                    Text(drive.smart.hasData ? "S.M.A.R.T. \(drive.smartStatus) · NVMe / S.M.A.R.T. 设备统计" : "S.M.A.R.T. \(drive.smartStatus) · 该设备未向 macOS 提供详细健康统计")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if let life = drive.smart.remainingLifePercent {
                    VStack(alignment: .trailing, spacing: 3) {
                        Text("\(life)%")
                            .font(.system(size: 28, weight: .bold, design: .rounded))
                            .foregroundStyle(life < 20 ? Color.orange : Color.green)
                        Text("预计剩余寿命")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(16)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color(nsColor: .separatorColor), lineWidth: 1))

            if !drive.health.issues.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(drive.health.issues, id: \.self) { issue in
                        Label(issue.message, systemImage: issue.level == .critical ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(issue.level.color)
                            .font(.callout)
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(drive.health.level.color.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(drive.health.level.color.opacity(0.35), lineWidth: 1))
            }

            healthGauges
            temperatureCard
            lifetimeCard

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 180), spacing: 12)], spacing: 12) {
                HealthMetricCard(icon: "clock.arrow.circlepath", label: "通电时间", value: powerOnText, detail: powerOnDetail, color: .blue)
                HealthMetricCard(icon: "power", label: "通电次数", value: countText(drive.smart.powerCycles), detail: "累计电源循环", color: .green)
                HealthMetricCard(icon: "bolt.trianglebadge.exclamationmark.fill", label: "异常断电", value: countText(drive.smart.unsafeShutdowns), detail: "累计非正常关机", color: .orange)
                HealthMetricCard(icon: "thermometer.medium", label: "当前温度", value: drive.smart.temperatureCelsius.map { "\($0) C" } ?? "未提供", detail: temperatureDetail, color: temperatureColor)
                HealthMetricCard(icon: "heart.fill", label: "剩余寿命", value: percentText(drive.smart.remainingLifePercent), detail: "已消耗 \(percentText(drive.smart.percentageUsed))", color: lifeColor)
                HealthMetricCard(icon: "shippingbox.fill", label: "备用空间", value: percentText(drive.smart.availableSpare), detail: "阈值 \(percentText(drive.smart.availableSpareThreshold))", color: .teal)
                HealthMetricCard(icon: "arrow.down.circle.fill", label: "累计读取", value: byteText(drive.smart.dataReadBytes), detail: commandDetail(drive.smart.hostReadCommands), color: .blue)
                HealthMetricCard(icon: "arrow.up.circle.fill", label: "累计写入", value: byteText(drive.smart.dataWrittenBytes), detail: commandDetail(drive.smart.hostWriteCommands), color: .indigo)
                HealthMetricCard(icon: "exclamationmark.octagon.fill", label: "介质错误", value: plainNumber(drive.smart.mediaErrors), detail: "硬件介质错误计数", color: errorColor)
                HealthMetricCard(icon: "doc.text.magnifyingglass", label: "错误日志", value: plainNumber(drive.smart.errorLogEntries), detail: "错误信息日志条目", color: .secondary)
                HealthMetricCard(icon: "timer", label: "控制器忙碌", value: minuteText(drive.smart.controllerBusyMinutes), detail: "累计控制器工作时间", color: .mint)
                HealthMetricCard(icon: "memorychip.fill", label: "逻辑块大小", value: drive.blockSize > 0 ? "\(drive.blockSize) B" : "未提供", detail: drive.busProtocol, color: .secondary)
                HealthMetricCard(icon: "calendar", label: "日均写入", value: byteText(drive.smart.averageDailyWriteBytes), detail: "按通电天数平均", color: .purple)
                HealthMetricCard(icon: "arrow.triangle.2.circlepath", label: "全盘写入次数", value: drive.smart.driveWrites(capacity: drive.capacity).map { String(format: "%.1f 次", $0) } ?? "未提供", detail: "累计写入 ÷ 容量", color: .indigo)
                HealthMetricCard(icon: "hourglass", label: "通电折合", value: drive.smart.powerOnHours.map { String(format: "%.1f 年", Double($0) / 8_766) } ?? "未提供", detail: "按 365.25 天计", color: .blue)
            }
        }
    }

    private var healthGauges: some View {
        let smart = drive.smart
        let unsafeRatio: Double? = {
            guard let unsafe = smart.unsafeShutdowns, let cycles = smart.powerCycles, cycles > 0 else { return nil }
            return min(1, Double(unsafe) / Double(cycles))
        }()
        return HStack(spacing: 8) {
            RingGauge(
                value: smart.remainingLifePercent.map { Double($0) / 100 },
                color: lifeColor,
                title: "剩余寿命",
                valueText: percentText(smart.remainingLifePercent),
                detail: "已消耗 \(percentText(smart.percentageUsed))"
            )
            RingGauge(
                value: smart.availableSpare.map { Double($0) / 100 },
                color: .teal,
                title: "备用空间",
                valueText: percentText(smart.availableSpare),
                detail: "阈值 \(percentText(smart.availableSpareThreshold))",
                threshold: smart.availableSpareThreshold.map { Double($0) / 100 }
            )
            RingGauge(
                value: unsafeRatio,
                color: (unsafeRatio ?? 0) > 0.3 ? .orange : .blue,
                title: "异常断电占比",
                valueText: unsafeRatio.map { String(format: "%.0f%%", $0 * 100) } ?? "—",
                detail: "\(plainNumber(smart.unsafeShutdowns)) / \(plainNumber(smart.powerCycles)) 次"
            )
            RingGauge(
                value: smart.controllerBusyMinutes.flatMap { busy in
                    smart.powerOnHours.flatMap { $0 > 0 ? min(1, Double(busy) / Double($0 * 60)) : nil }
                },
                color: .mint,
                title: "控制器忙碌占比",
                valueText: smart.controllerBusyMinutes.flatMap { busy in
                    smart.powerOnHours.flatMap { $0 > 0 ? String(format: "%.1f%%", Double(busy) / Double($0 * 60) * 100) : nil }
                } ?? "—",
                detail: "忙碌 / 通电时间"
            )
        }
        .card()
    }

    private var temperatureCard: some View {
        let history = store.temperatureHistory[drive.id] ?? []
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("温度", systemImage: "thermometer.medium").font(.headline)
                Spacer()
                Text(drive.smart.temperatureCelsius.map { "\($0) °C · \(temperatureDetail)" } ?? "设备未提供")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(temperatureColor)
            }
            ZoneScale(
                value: drive.smart.temperatureCelsius.map(Double.init),
                range: 0...85,
                zones: [.init(upTo: 50, color: .green), .init(upTo: 60, color: .yellow), .init(upTo: 70, color: .orange), .init(upTo: 85, color: .red)],
                ticks: [(0, "0°"), (50, "50°"), (60, "60°"), (70, "70°"), (85, "85°")]
            )
            Text("本次运行的温度记录（每 \(Int(DriveStore.backgroundRefreshInterval)) 秒采样）")
                .font(.caption)
                .foregroundStyle(.secondary)
            SeriesChart(values: history, color: temperatureColor, valueText: { String(format: "%.0f °C", $0) })
                .frame(height: 70)
        }
        .card()
    }

    private var lifetimeCard: some View {
        let smart = drive.smart
        return VStack(alignment: .leading, spacing: 14) {
            Label("累计读写", systemImage: "arrow.left.arrow.right").font(.headline)
            SplitBar(
                leftLabel: "读取", leftValue: Double(smart.dataReadBytes ?? 0), leftText: byteText(smart.dataReadBytes), leftColor: .blue,
                rightLabel: "写入", rightValue: Double(smart.dataWrittenBytes ?? 0), rightText: byteText(smart.dataWrittenBytes), rightColor: .indigo
            )
            SplitBar(
                leftLabel: "读命令", leftValue: Double(smart.hostReadCommands ?? 0), leftText: smart.hostReadCommands.map { $0.formatted() } ?? "未提供", leftColor: .blue.opacity(0.6),
                rightLabel: "写命令", rightValue: Double(smart.hostWriteCommands ?? 0), rightText: smart.hostWriteCommands.map { $0.formatted() } ?? "未提供", rightColor: .indigo.opacity(0.6)
            )
            if let writes = smart.driveWrites(capacity: drive.capacity) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(String(format: "全盘写入 %.1f 次（每格代表写满一次容量）", writes))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 3) {
                        ForEach(0..<min(Int(writes.rounded(.up)), 60), id: \.self) { index in
                            RoundedRectangle(cornerRadius: 2)
                                .fill(Color.indigo.opacity(Double(index) < writes.rounded(.down) ? 0.8 : 0.35))
                                .frame(width: 10, height: 10)
                        }
                        if writes > 60 { Text("…").font(.caption) }
                    }
                }
            }
        }
        .card()
    }

    private var healthColor: Color { drive.health.level.color }
    private var healthSymbol: String { drive.health.level.symbol }

    private var temperatureColor: Color {
        guard let value = drive.smart.temperatureCelsius else { return .secondary }
        return value >= 70 ? .red : value >= 60 ? .orange : value >= 50 ? .yellow : .green
    }

    private var temperatureDetail: String {
        guard let value = drive.smart.temperatureCelsius else { return "设备未提供" }
        return value >= 70 ? "温度过高" : value >= 60 ? "温度偏高" : value >= 50 ? "注意散热" : "温度正常"
    }

    private var lifeColor: Color {
        guard let value = drive.smart.remainingLifePercent else { return .secondary }
        return value < 20 ? .red : value < 50 ? .orange : .green
    }

    private var errorColor: Color {
        (drive.smart.mediaErrors ?? 0) > 0 ? .red : .green
    }

    private var powerOnText: String {
        drive.smart.powerOnHours.map { "\($0) 小时" } ?? "未提供"
    }

    private var powerOnDetail: String {
        guard let hours = drive.smart.powerOnHours else { return "设备未提供" }
        return "约 \(hours / 24) 天 \(hours % 24) 小时"
    }

    private func countText(_ value: UInt64?) -> String {
        value.map { "\($0) 次" } ?? "未提供"
    }

    private func percentText(_ value: UInt64?) -> String {
        value.map { "\($0)%" } ?? "未提供"
    }

    private func plainNumber(_ value: UInt64?) -> String {
        value.map(String.init) ?? "未提供"
    }

    private func minuteText(_ value: UInt64?) -> String {
        value.map { "\($0) 分钟" } ?? "未提供"
    }

    private func byteText(_ value: UInt64?) -> String {
        guard let value else { return "未提供" }
        return ByteCountFormatter.string(fromByteCount: Int64(clamping: value), countStyle: .file)
    }

    private func commandDetail(_ value: UInt64?) -> String {
        guard let value else { return "命令计数未提供" }
        return "\(value.formatted()) 条主机命令"
    }

    private var connectionSection: some View {
        let hardware = drive.hardware
        let stats = store.statistics(for: drive)
        return VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 12) {
                Text("连接").font(.headline)
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 14) {
                    InfoField(label: "总线协议", value: drive.busProtocol)
                    InfoField(label: "物理连接", value: hardware.interconnect ?? "未提供")
                    InfoField(label: "连接位置", value: hardware.interconnectLocation.map { $0 == "External" ? "外置" : $0 == "Internal" ? "内置" : $0 } ?? "未提供")
                    InfoField(label: "传输协议", value: hardware.transport ?? "未提供")
                    if hardware.hasUSB {
                        InfoField(label: "USB 规范", value: hardware.usbVersion ?? "未提供")
                        InfoField(label: "当前链路", value: hardware.usbLinkDescription ?? "未提供")
                        InfoField(label: "VID:PID", value: hardware.usbIDs ?? "未提供")
                        InfoField(label: "供电分配", value: hardware.usbPowerMilliamps.map { "\($0) mA" } ?? "未提供")
                    }
                    if hardware.hasPCIe {
                        InfoField(label: "PCIe 当前链路", value: hardware.pcieLinkDescription ?? "未提供")
                        InfoField(label: "PCIe 最大链路", value: hardware.pcieMaxDescription ?? "未提供")
                    }
                }
                if hardware.hasUSB {
                    connectionScales
                }
                if let hint = connectionHint {
                    Label(hint, systemImage: "lightbulb")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }

            LiveThroughputCard(sample: store.latestThroughput(for: drive), history: store.throughputHistory[drive.id] ?? [], compact: false)

            VStack(alignment: .leading, spacing: 12) {
                Text("本次连接以来的 I/O 统计").font(.headline)
                if let stats {
                    VStack(alignment: .leading, spacing: 14) {
                        SplitBar(
                            leftLabel: "读取", leftValue: Double(stats.bytesRead), leftText: byteText(stats.bytesRead), leftColor: .blue,
                            rightLabel: "写入", rightValue: Double(stats.bytesWritten), rightText: byteText(stats.bytesWritten), rightColor: .indigo
                        )
                        SplitBar(
                            leftLabel: "读操作", leftValue: Double(stats.readOperations), leftText: stats.readOperations.formatted(), leftColor: .blue.opacity(0.6),
                            rightLabel: "写操作", rightValue: Double(stats.writeOperations), rightText: stats.writeOperations.formatted(), rightColor: .indigo.opacity(0.6)
                        )
                        ComparisonBars(items: [
                            .init(label: "读延迟", value: stats.averageReadLatencyMilliseconds ?? 0, text: latencyText(stats.averageReadLatencyMilliseconds), color: .teal),
                            .init(label: "写延迟", value: stats.averageWriteLatencyMilliseconds ?? 0, text: latencyText(stats.averageWriteLatencyMilliseconds), color: .mint)
                        ])
                        ComparisonBars(items: [
                            .init(label: "平均读块", value: stats.readOperations > 0 ? Double(stats.bytesRead) / Double(stats.readOperations) : 0, text: averageBlock(stats.bytesRead, stats.readOperations), color: .blue),
                            .init(label: "平均写块", value: stats.writeOperations > 0 ? Double(stats.bytesWritten) / Double(stats.writeOperations) : 0, text: averageBlock(stats.bytesWritten, stats.writeOperations), color: .indigo)
                        ])
                    }
                    .card()
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 180), spacing: 12)], spacing: 12) {
                        HealthMetricCard(icon: "arrow.down.doc.fill", label: "已读取", value: byteText(stats.bytesRead), detail: "\(stats.readOperations.formatted()) 次读操作", color: .blue)
                        HealthMetricCard(icon: "arrow.up.doc.fill", label: "已写入", value: byteText(stats.bytesWritten), detail: "\(stats.writeOperations.formatted()) 次写操作", color: .indigo)
                        HealthMetricCard(icon: "stopwatch", label: "平均读延迟", value: latencyText(stats.averageReadLatencyMilliseconds), detail: "每次读操作", color: .teal)
                        HealthMetricCard(icon: "stopwatch.fill", label: "平均写延迟", value: latencyText(stats.averageWriteLatencyMilliseconds), detail: "每次写操作", color: .mint)
                        HealthMetricCard(icon: "exclamationmark.triangle.fill", label: "读写错误", value: "\(stats.readErrors) / \(stats.writeErrors)", detail: "读 / 写", color: stats.totalErrors > 0 ? .red : .green)
                        HealthMetricCard(icon: "arrow.clockwise", label: "重试次数", value: "\(stats.readRetries) / \(stats.writeRetries)", detail: "读 / 写", color: (stats.readRetries + stats.writeRetries) > 0 ? .orange : .green)
                    }
                } else {
                    Text("该设备没有提供 I/O 计数器")
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var connectionScales: some View {
        let hardware = drive.hardware
        return VStack(alignment: .leading, spacing: 14) {
            if let speed = hardware.usbLinkSpeedBitsPerSecond, speed > 0 {
                VStack(alignment: .leading, spacing: 2) {
                    Text("链路速率 \(HardwareInfo.formatBitRate(speed))").font(.caption.weight(.semibold))
                    ZoneScale(
                        value: Double(speed),
                        range: 1_000_000...40_000_000_000,
                        zones: [
                            .init(upTo: 480_000_000, color: .red),
                            .init(upTo: 5_000_000_000, color: .orange),
                            .init(upTo: 10_000_000_000, color: .yellow),
                            .init(upTo: 40_000_000_000, color: .green)
                        ],
                        ticks: [(12_000_000, "12M"), (480_000_000, "480M"), (5_000_000_000, "5G"), (10_000_000_000, "10G"), (20_000_000_000, "20G"), (40_000_000_000, "40G")],
                        logarithmic: true
                    )
                }
            }
            if let power = hardware.usbPowerMilliamps {
                VStack(alignment: .leading, spacing: 2) {
                    Text("供电分配 \(power) mA").font(.caption.weight(.semibold))
                    ZoneScale(
                        value: Double(power),
                        range: 0...3_000,
                        zones: [.init(upTo: 500, color: .blue), .init(upTo: 900, color: .teal), .init(upTo: 1_500, color: .green), .init(upTo: 3_000, color: .purple)],
                        ticks: [(0, "0"), (500, "500"), (900, "900"), (1_500, "1.5A"), (3_000, "3A")]
                    )
                }
            }
        }
        .card()
    }

    /// Points out a link that runs slower than the drive could, which is a common and fixable cause of slow transfers.
    private var connectionHint: String? {
        let hardware = drive.hardware
        if let speed = hardware.usbLinkSpeedBitsPerSecond, speed > 0, speed < 1_000_000_000, drive.isSolidState {
            return "当前为 USB 2.0 链路，固态硬盘的速度会被严重限制。请换用 USB 3 / USB-C 数据线或接口。"
        }
        if hardware.transport?.hasPrefix("BOT") == true, (hardware.usbLinkSpeedBitsPerSecond ?? 0) >= 5_000_000_000 {
            return "设备以 BOT 模式工作，未启用 UAS，随机读写性能可能偏低。"
        }
        if let current = hardware.pcieLinkGeneration, let maximum = hardware.pcieMaxLinkGeneration, current < maximum {
            return "PCIe 链路运行在低于设备上限的速率（\(current).0 / \(maximum).0）。"
        }
        if let width = hardware.pcieLinkWidth, let maxWidth = hardware.pcieMaxLinkWidth, width < maxWidth {
            return "PCIe 链路宽度低于设备上限（x\(width) / x\(maxWidth)）。"
        }
        return nil
    }

    private func averageBlock(_ bytes: UInt64, _ operations: UInt64) -> String {
        guard operations > 0 else { return "—" }
        return ByteCountFormatter.string(fromByteCount: Int64(bytes / operations), countStyle: .memory)
    }

    private func latencyText(_ value: Double?) -> String {
        guard let value else { return "未提供" }
        return value < 1 ? String(format: "%.2f ms", value) : String(format: "%.1f ms", value)
    }

    private var volumesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("卷").font(.headline)
                Text("\(drive.volumes.count)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if drive.mountedVolumeCount < drive.volumes.count {
                    Button {
                        store.mountAll(drive)
                    } label: {
                        Label("挂载所有卷", systemImage: "externaldrive.badge.plus")
                    }
                    .disabled(isBusy)
                }
                if drive.mountedVolumeCount > 0 {
                    Button {
                        store.unmount(drive)
                    } label: {
                        Label("卸载所有卷", systemImage: "externaldrive.badge.minus")
                    }
                    .disabled(isBusy)
                }
            }

            if !drive.partitions.isEmpty {
                PartitionLayoutView(partitions: drive.partitions, capacity: drive.capacity)
            }

            if drive.volumes.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "rectangle.dashed")
                        .foregroundStyle(.secondary)
                    Text("没有可识别的文件系统卷")
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 18)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(drive.volumes.enumerated()), id: \.element.id) { index, volume in
                        VolumeRow(volume: volume, isBusy: isBusy, store: store)
                        if index < drive.volumes.count - 1 { Divider().padding(.leading, 52) }
                    }
                }
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color(nsColor: .separatorColor), lineWidth: 1))
            }
        }
    }
}

struct VolumeRow: View {
    let volume: VolumeInfo
    let isBusy: Bool
    @ObservedObject var store: DriveStore
    private var isExpanded: Bool { store.expandedVolumeIDs.contains(volume.id) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            summary
            if isExpanded {
                details
                    .padding(.leading, 66)
                    .padding(.trailing, 14)
                    .padding(.bottom, 14)
            }
        }
    }

    private var summary: some View {
        HStack(spacing: 14) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) { store.toggleExpanded(volume) }
            } label: {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .frame(width: 12)
                    .accessibilityLabel(isExpanded ? "收起卷详情" : "展开卷详情")
            }
            .buttonStyle(.borderless)
            .help(isExpanded ? "收起详情" : "显示卷详情")

            ZStack {
                RoundedRectangle(cornerRadius: 6)
                    .fill((volume.isMounted ? Color.green : Color.secondary).opacity(0.12))
                    .frame(width: 38, height: 38)
                Image(systemName: volume.isMounted ? "internaldrive.fill" : "internaldrive")
                    .foregroundStyle(volume.isMounted ? Color.green : Color.secondary)
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 7) {
                    Text(volume.name).font(.body.weight(.semibold))
                    if volume.encrypted {
                        Image(systemName: volume.details.locked ? "lock.fill" : "lock.open.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .help(volume.details.locked ? "已加密，已锁定" : "已加密，已解锁")
                    }
                }
                Text(volume.isMounted ? (volume.mountPoint ?? "已挂载") : "未挂载")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 4) {
                Text(volume.details.fileSystemName ?? volume.fileSystem)
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                if volume.capacity > 0 {
                    UsageBar(ratio: volume.usageRatio)
                        .frame(width: 120, height: 5)
                    Text("\(ByteCountFormatter.string(fromByteCount: volume.used, countStyle: .file)) / \(ByteCountFormatter.string(fromByteCount: volume.capacity, countStyle: .file))")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                } else {
                    Text("已用 \(ByteCountFormatter.string(fromByteCount: volume.used, countStyle: .file))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 170, alignment: .trailing)

            if volume.isMounted {
                Button { store.open(volume) } label: { Image(systemName: "folder").accessibilityLabel("在访达中打开") }
                    .buttonStyle(.borderless)
                    .help("在访达中打开")
                    .disabled(isBusy)
                Button { store.unmount(volume) } label: { Image(systemName: "eject").accessibilityLabel("卸载此卷") }
                    .buttonStyle(.borderless)
                    .help("卸载此卷")
                    .disabled(isBusy)
            } else {
                Button { store.mount(volume) } label: { Image(systemName: "arrow.up.circle").accessibilityLabel("挂载卷") }
                    .buttonStyle(.borderless)
                    .help("挂载卷")
                    .disabled(isBusy)
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 66)
    }

    private var details: some View {
        let details = volume.details
        func size(_ value: Int64?) -> String {
            value.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "未提供"
        }
        func flag(_ value: Bool?, _ yes: String, _ no: String) -> String {
            value.map { $0 ? yes : no } ?? "未提供"
        }
        let purgeable = max(0, (details.availableForImportantUsage ?? volume.available) - volume.available)
        return HStack(alignment: .top, spacing: 18) {
            VStack(spacing: 10) {
                RingGauge(
                    value: volume.capacity > 0 ? volume.usageRatio : nil,
                    color: volume.usageRatio > 0.9 ? .orange : .accentColor,
                    title: "已使用",
                    valueText: String(format: "%.0f%%", volume.usageRatio * 100),
                    detail: size(volume.used)
                )
                if purgeable > 0 {
                    Text("可清除 \(size(purgeable))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 110)
            detailGrid(details: details, size: size, flag: flag)
        }
    }

    private func detailGrid(details: VolumeDetails, size: @escaping (Int64?) -> String, flag: @escaping (Bool?, String, String) -> String) -> some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 12) {
            InfoField(label: "设备标识", value: "/dev/\(volume.id)")
            InfoField(label: "文件系统", value: details.fileSystemName ?? volume.fileSystem)
            InfoField(label: "可用空间", value: size(volume.available))
            InfoField(label: "可用（含可清除）", value: size(details.availableForImportantUsage))
            InfoField(label: "分配块大小", value: details.allocationBlockSize.map { "\($0) 字节" } ?? "未提供")
            InfoField(label: "最大文件大小", value: size(details.maxFileSize))
            InfoField(label: "大小写", value: flag(details.caseSensitive, "区分", "不区分"))
            InfoField(label: "日志", value: flag(details.journaled, "已启用", "未启用"))
            InfoField(label: "所有权", value: flag(details.ownersEnabled, "已启用", "已忽略"))
            InfoField(label: "文件克隆", value: flag(details.supportsCloning, "支持", "不支持"))
            InfoField(label: "透明压缩", value: flag(details.supportsCompression, "支持", "不支持"))
            InfoField(label: "访问方式", value: flag(details.readOnly, "只读", "可读写"))
            InfoField(label: "加密", value: volume.encrypted ? (details.locked ? "已加密 · 已锁定" : "已加密 · 已解锁") : "未加密")
            InfoField(label: "可启动", value: details.bootable ? "是" : "否")
            if let container = details.containerReference {
                InfoField(label: "APFS 容器", value: "\(container) · 剩余 \(size(details.containerFree))")
            }
            if let sealed = details.sealed {
                InfoField(label: "已封装", value: sealed == "Yes" ? "是" : sealed == "No" ? "否" : sealed)
            }
            if let uuid = details.volumeUUID {
                InfoField(label: "卷 UUID", value: uuid)
            }
            if let uuid = details.diskUUID, uuid != details.volumeUUID {
                InfoField(label: "磁盘 UUID", value: uuid)
            }
        }
    }
}

struct PartitionLayoutView: View {
    let partitions: [PartitionInfo]
    let capacity: Int64

    private static let palette: [Color] = [.blue, .teal, .purple, .orange, .pink, .indigo, .green, .brown]

    private var total: Double {
        Double(max(capacity, partitions.reduce(Int64(0)) { $0 + $1.size }))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("分区布局").font(.subheadline.weight(.semibold))
            GeometryReader { proxy in
                HStack(spacing: 2) {
                    ForEach(Array(partitions.enumerated()), id: \.element.id) { index, partition in
                        RoundedRectangle(cornerRadius: 3)
                            .fill(Self.palette[index % Self.palette.count].opacity(0.75))
                            // Keep tiny partitions such as EFI visible.
                            .frame(width: max(6, proxy.size.width * Double(partition.size) / max(total, 1)))
                            .help("\(partition.id) · \(partition.type) · \(ByteCountFormatter.string(fromByteCount: partition.size, countStyle: .file))")
                    }
                    Spacer(minLength: 0)
                }
            }
            .frame(height: 14)
            FlowingLegend(items: partitions.enumerated().map { index, partition in
                (Self.palette[index % Self.palette.count], "\(partition.name.isEmpty ? partition.id : partition.name) · \(partition.type) · \(ByteCountFormatter.string(fromByteCount: partition.size, countStyle: .file))")
            })
        }
        .padding(14)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color(nsColor: .separatorColor), lineWidth: 1))
    }
}

struct FlowingLegend: View {
    let items: [(Color, String)]

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), alignment: .leading)], alignment: .leading, spacing: 6) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                LegendDot(color: item.0, text: item.1)
            }
        }
    }
}

struct LiveThroughputCard: View {
    let sample: ThroughputSample?
    let history: [ThroughputSample]
    let compact: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 18) {
                Label("实时读写", systemImage: "waveform.path.ecg")
                    .font(.headline)
                Spacer()
                speed(label: "读取", value: sample?.readBytesPerSecond, color: .blue)
                speed(label: "写入", value: sample?.writeBytesPerSecond, color: .orange)
            }
            ThroughputChart(history: history)
                .frame(height: compact ? 44 : 110)
            if !compact {
                Text("每秒采样一次，显示最近 \(DriveStore.throughputHistoryLength) 秒。数据来自 macOS 块存储计数器，包含所有程序的读写。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color(nsColor: .separatorColor), lineWidth: 1))
    }

    private func speed(label: String, value: Double?, color: Color) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value.map(Self.rateText) ?? "—")
                .font(.callout.weight(.semibold).monospacedDigit())
                .frame(minWidth: 86, alignment: .trailing)
        }
    }

    static func rateText(_ bytesPerSecond: Double) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytesPerSecond.rounded()), countStyle: .file) + "/s"
    }
}

struct ThroughputChart: View {
    let history: [ThroughputSample]

    var body: some View {
        GeometryReader { proxy in
            let peak = max(1, history.map { max($0.readBytesPerSecond, $0.writeBytesPerSecond) }.max() ?? 1)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color(nsColor: .separatorColor).opacity(0.18))
                if history.count > 1 {
                    line(\.readBytesPerSecond, peak: peak, size: proxy.size)
                        .stroke(Color.blue, style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
                    line(\.writeBytesPerSecond, peak: peak, size: proxy.size)
                        .stroke(Color.orange, style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
                    Text("峰值 \(LiveThroughputCard.rateText(peak))")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(4)
                } else {
                    Text("正在采样…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .accessibilityElement()
        .accessibilityLabel("最近读写速度曲线")
    }

    private func line(_ value: KeyPath<ThroughputSample, Double>, peak: Double, size: CGSize) -> Path {
        Path { path in
            let slots = Double(max(DriveStore.throughputHistoryLength - 1, 1))
            let offset = Double(DriveStore.throughputHistoryLength - history.count)
            for (index, sample) in history.enumerated() {
                let x = size.width * (offset + Double(index)) / slots
                let y = size.height - 3 - (size.height - 6) * sample[keyPath: value] / peak
                if index == 0 { path.move(to: CGPoint(x: x, y: y)) } else { path.addLine(to: CGPoint(x: x, y: y)) }
            }
        }
    }
}

struct UsageBar: View {
    let ratio: Double

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 3).fill(Color(nsColor: .separatorColor).opacity(0.45))
                RoundedRectangle(cornerRadius: 3)
                    .fill(ratio > 0.9 ? Color.orange : Color.accentColor)
                    .frame(width: proxy.size.width * ratio)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("已使用 \(Int((ratio * 100).rounded()))%")
    }
}

struct SummaryValue: View {
    let label: String
    let value: String

    var body: some View {
        VStack(alignment: .trailing, spacing: 3) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.callout.weight(.semibold))
                .monospacedDigit()
        }
        .frame(minWidth: 76, alignment: .trailing)
    }
}

struct HealthMetricCard: View {
    let icon: String
    let label: String
    let value: String
    let detail: String
    let color: Color

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 6)
                    .fill(color.opacity(0.11))
                    .frame(width: 38, height: 38)
                Image(systemName: icon)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(color)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(value)
                    .font(.body.weight(.semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(13)
        .frame(maxWidth: .infinity, minHeight: 84, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color(nsColor: .separatorColor), lineWidth: 1))
    }
}

struct StatusPill: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.caption.weight(.medium))
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(color.opacity(0.1), in: Capsule())
    }
}

struct InfoField: View {
    let label: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.callout.weight(.medium)).lineLimit(2).textSelection(.enabled)
        }
    }
}

struct LegendDot: View {
    let color: Color
    let text: String

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(text).font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct EmptyDriveView: View {
    let isLoading: Bool
    let refresh: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "externaldrive.badge.questionmark")
                .font(.system(size: 54, weight: .light))
                .foregroundStyle(.secondary)
            Text(isLoading ? "正在读取硬盘" : "未检测到外置硬盘")
                .font(.title2.weight(.semibold))
            if isLoading {
                ProgressView().controlSize(.small)
            } else {
                Button(action: refresh) {
                    Label("重新扫描", systemImage: "arrow.clockwise")
                }
            }
        }
    }
}

struct MenuBarContent: View {
    @ObservedObject var store: DriveStore
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if store.drives.isEmpty {
            Text(store.isLoading ? "正在读取外置硬盘…" : "未检测到外置硬盘")
        } else {
            ForEach(store.drives) { drive in
                Menu(menuTitle(for: drive)) {
                    ForEach(drive.volumes) { volume in
                        if volume.isMounted {
                            Button("打开 \(volume.name)") { store.open(volume) }
                        } else {
                            Button("挂载 \(volume.name)") { store.mount(volume) }
                                .disabled(store.operationDriveID != nil)
                        }
                    }
                    if !drive.volumes.isEmpty { Divider() }
                    Button("复制报告") { store.copyReport(for: drive) }
                    Button("安全推出") { store.eject(drive) }
                        .disabled(store.operationDriveID != nil || !drive.isEjectable)
                }
            }
            Divider()
            Button("推出全部外置硬盘") { store.ejectAll() }
                .disabled(store.operationDriveID != nil || !store.drives.contains(where: \.isEjectable))
        }
        Divider()
        if store.isError || store.operationDriveID != nil {
            Text(store.statusMessage)
            Divider()
        }
        Button("刷新") { store.refresh() }
            .keyboardShortcut("r")
        Button("打开 DiskThings") {
            openWindow(id: DiskThingsApp.mainWindowID)
            NSApp.activate(ignoringOtherApps: true)
        }
        Divider()
        Button("退出 DiskThings") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    private func menuTitle(for drive: DriveInfo) -> String {
        let capacity = ByteCountFormatter.string(fromByteCount: drive.capacity, countStyle: .file)
        let warning = drive.health.level >= .warning ? "⚠️ " : ""
        return "\(warning)\(drive.model) · \(capacity) · \(drive.mountedVolumeCount)/\(drive.volumes.count) 卷"
    }
}

struct SettingsView: View {
    @AppStorage(DiskThingsApp.showMenuBarKey) private var showMenuBarExtra = true
    @AppStorage(DriveStore.includeSerialKey) private var includeSerialInReport = false

    var body: some View {
        Form {
            Toggle("在菜单栏显示 DiskThings", isOn: $showMenuBarExtra)
            Toggle("复制和导出报告时包含序列号", isOn: $includeSerialInReport)
            Text("菜单栏图标可快速打开、挂载卷，以及安全推出单个或全部外置硬盘。序列号默认不写入报告，分享报告前也请检查卷名和路径。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(20)
        .frame(width: 380)
    }
}
