import AppKit
import SwiftUI

/// Every property DiskThings could read for a drive, grouped by source and searchable.
struct AllPropertiesView: View {
    let drive: DriveInfo
    @ObservedObject var store: DriveStore

    private var revealSensitive: Bool { store.revealedSerialDriveIDs.contains(drive.id) }

    private var totalCount: Int { drive.rawGroups.reduce(0) { $0 + $1.properties.count } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            toolbar
            sourceOverview
            let visibleGroups = drive.rawGroups.compactMap { group -> (RawPropertyGroup, [RawProperty])? in
                let matches = group.filtered(by: store.propertySearch)
                return matches.isEmpty ? nil : (group, matches)
            }
            if visibleGroups.isEmpty {
                Text("没有匹配“\(store.propertySearch)”的属性")
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 20)
            }
            ForEach(visibleGroups, id: \.0.id) { group, matches in
                groupCard(group, matches: matches)
            }
        }
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("搜索属性名或值", text: $store.propertySearch)
                    .textFieldStyle(.plain)
                if !store.propertySearch.isEmpty {
                    Button { store.propertySearch = "" } label: {
                        Image(systemName: "xmark.circle.fill").accessibilityLabel("清除搜索")
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(nsColor: .separatorColor), lineWidth: 1))
            .frame(maxWidth: 320)

            Text("\(drive.rawGroups.count) 个来源 · \(totalCount) 项")
                .font(.caption)
                .foregroundStyle(.secondary)

            Spacer()

            Button {
                store.toggleSerialVisibility(for: drive)
            } label: {
                Label(revealSensitive ? "隐藏序列号" : "显示序列号", systemImage: revealSensitive ? "eye.slash" : "eye")
            }
            Button("全部展开") { store.setAllPropertyGroups(of: drive, collapsed: false) }
            Button("全部收起") { store.setAllPropertyGroups(of: drive, collapsed: true) }
            Button {
                store.copyAllProperties(of: drive)
            } label: {
                Image(systemName: "doc.on.doc").accessibilityLabel("复制全部属性")
            }
            .help("以文本复制全部属性")
        }
        .controlSize(.small)
    }

    /// How many properties each source contributed, as one proportional bar.
    private var sourceOverview: some View {
        let palette: [Color] = [.blue, .teal, .purple, .orange, .pink, .indigo, .green, .brown, .mint, .cyan, .yellow]
        let segments = drive.rawGroups.enumerated().map { index, group in
            (group, palette[index % palette.count])
        }
        return VStack(alignment: .leading, spacing: 8) {
            Text("属性来源分布").font(.subheadline.weight(.semibold))
            GeometryReader { proxy in
                HStack(spacing: 1) {
                    ForEach(segments, id: \.0.id) { group, color in
                        Rectangle()
                            .fill(color.opacity(0.8))
                            .frame(width: max(2, proxy.size.width * Double(group.properties.count) / Double(max(totalCount, 1))))
                            .help("\(group.title) · \(group.properties.count) 项")
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 3))
            }
            .frame(height: 12)
            FlowingLegend(items: segments.map { ($0.1, "\($0.0.title) \($0.0.properties.count)") })
        }
        .card()
    }

    private func groupCard(_ group: RawPropertyGroup, matches: [RawProperty]) -> some View {
        // A search always shows its matches, even inside collapsed groups.
        let collapsed = store.collapsedPropertyGroupIDs.contains(group.id) && store.propertySearch.isEmpty
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                store.togglePropertyGroup(group)
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .rotationEffect(.degrees(collapsed ? 0 : 90))
                        .frame(width: 12)
                    Image(systemName: icon(for: group))
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 18)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(group.title).font(.callout.weight(.semibold))
                        Text(group.source).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(matches.count == group.properties.count ? "\(group.properties.count) 项" : "\(matches.count) / \(group.properties.count) 项")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(12)

            if !collapsed {
                Divider()
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(matches.enumerated()), id: \.element.id) { index, property in
                        row(property)
                            .background(index.isMultiple(of: 2) ? Color.clear : Color(nsColor: .separatorColor).opacity(0.12))
                    }
                }
            }
        }
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color(nsColor: .separatorColor), lineWidth: 1))
    }

    private func row(_ property: RawProperty) -> some View {
        let hidden = property.isSensitive && !revealSensitive
        return HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(property.key)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .frame(width: 300, alignment: .leading)
                .textSelection(.enabled)
            HStack(spacing: 4) {
                if property.isSensitive {
                    Image(systemName: "lock.fill").font(.caption2).foregroundStyle(.orange)
                }
                Text(hidden ? "已隐藏" : property.value)
                    .font(.caption.monospaced())
                    .foregroundStyle(hidden ? .secondary : .primary)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
    }

    private func icon(for group: RawPropertyGroup) -> String {
        if group.id.hasPrefix("smart") { return "heart.text.square" }
        if group.id.hasPrefix("volume") { return "internaldrive" }
        if group.id.hasPrefix("container") { return "shippingbox" }
        if group.id.hasPrefix("list") { return "rectangle.split.3x1" }
        if group.id.hasPrefix("ioreg") { return "cpu" }
        return "externaldrive"
    }
}
