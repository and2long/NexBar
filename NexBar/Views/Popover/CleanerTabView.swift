import AppKit
import SwiftUI

private enum CleanerListFilter: String, CaseIterable, Identifiable {
    case all = "全部"
    case safe = "安全清理"
    case caution = "按需清理"

    var id: String { rawValue }
}

struct DiskCleanerWindowView: View {
    let monitor: SystemMonitor
    let cleanerStore: DiskCleanerStore
    let settings: AppSettings

    @State private var selectedFilter: CleanerListFilter = .all
    @State private var isConfirmingDelete = false
    @State private var hoveredCandidateID: String?

    var body: some View {
        HStack(spacing: 0) {
            sidebarPanel
                .frame(width: 236)
                .background(Color(nsColor: .underPageBackgroundColor).opacity(0.6))

            Divider()

            mainWorkspacePanel
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 820, idealWidth: 920, minHeight: 540, idealHeight: 620)
    }

    // MARK: - Left Sidebar (Compact & Scroll-Free)

    private var sidebarPanel: some View {
        VStack(alignment: .leading, spacing: 18) {
            diskOverviewCard

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("扫描范围")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(settings.enabledRuleGroups.count)/\(CleanupRuleGroup.allCases.count)")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                        .monospacedDigit()
                }
                .padding(.horizontal, 4)

                VStack(spacing: 2) {
                    ForEach(CleanupRuleGroup.allCases) { group in
                        compactRuleRow(for: group)
                    }
                }
            }

            Spacer(minLength: 0)
        }
        .padding(16)
    }

    private var diskOverviewCard: some View {
        let usedRatio = monitor.disk.usedRatio
        let accentColor: Color = usedRatio > 0.90 ? .red : (usedRatio > 0.82 ? .orange : .accentColor)

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Label("系统磁盘", systemImage: "internaldrive")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(ByteRateFormatter.percentString(usedRatio))
                    .font(.system(size: 11.5, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(accentColor)
            }

            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(ByteRateFormatter.byteCount(monitor.disk.availableBytes))
                    .font(.system(size: 22, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize()
                    .foregroundStyle(usedRatio > 0.88 ? accentColor : .primary)
                Text("可用")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.primary.opacity(0.10))
                    Capsule()
                        .fill(accentColor)
                        .frame(width: max(4, geo.size.width * CGFloat(usedRatio)))
                }
            }
            .frame(height: 6)

            Text("已用 \(ByteRateFormatter.byteCount(monitor.disk.usedBytes)) / \(ByteRateFormatter.byteCount(monitor.disk.totalBytes))")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .lineLimit(1)
        }
        .padding(14)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
    }

    private func compactRuleRow(for group: CleanupRuleGroup) -> some View {
        let isOn = Binding(
            get: { settings.isRuleGroupEnabled(group) },
            set: { settings.setRuleGroup(group, enabled: $0) }
        )

        return Toggle(isOn: isOn) {
            HStack(spacing: 7) {
                Image(systemName: iconName(for: group))
                    .font(.system(size: 11.5))
                    .foregroundStyle(isOn.wrappedValue ? groupColor(for: group) : .secondary)
                    .frame(width: 15)
                Text(group.title)
                    .font(.system(size: 12.5))
                    .lineLimit(1)
            }
        }
        .toggleStyle(.checkbox)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .help(group.subtitle)
    }

    // MARK: - Right Main Workspace (Header + Clean List + Bottom Action Bar)

    private var mainWorkspacePanel: some View {
        VStack(spacing: 0) {
            topFilterBar
            Divider()

            if isConfirmingDelete {
                deleteConfirmBanner
                Divider()
            }

            if let result = cleanerStore.lastResult {
                resultBanner(result)
                Divider()
            }

            contentArea

            Divider()
            bottomActionBar
        }
    }

    private var topFilterBar: some View {
        HStack(spacing: 12) {
            Picker("", selection: $selectedFilter) {
                Text("全部 (\(cleanerStore.safeCandidates.count + cleanerStore.cautionCandidates.count))")
                    .tag(CleanerListFilter.all)
                Text("安全清理 (\(cleanerStore.safeCandidates.count))")
                    .tag(CleanerListFilter.safe)
                Text("按需清理 (\(cleanerStore.cautionCandidates.count))")
                    .tag(CleanerListFilter.caution)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()

            Spacer()

            if !cleanerStore.safeCandidates.isEmpty {
                Button(cleanerStore.allSafeSelected ? "取消全选安全项" : "全选安全项") {
                    cleanerStore.setAllSafeSelected(!cleanerStore.allSafeSelected)
                }
                .buttonStyle(.link)
                .font(.system(size: 12))
                .fixedSize()
                .disabled(cleanerStore.isScanning || cleanerStore.isCleaning)
            }

            Button {
                isConfirmingDelete = false
                cleanerStore.scan()
            } label: {
                Label(
                    cleanerStore.lastScannedAt == nil ? "开始扫描" : "重新扫描",
                    systemImage: "arrow.clockwise"
                )
            }
            .controlSize(.regular)
            .fixedSize()
            .disabled(
                cleanerStore.isScanning
                    || cleanerStore.isCleaning
                    || settings.enabledRuleGroups.isEmpty
            )
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    private var bottomActionBar: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                if !cleanerStore.selectedCandidates.isEmpty && cleanerStore.selectedSizeBytes > 0 {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("预计释放")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        Text(ByteRateFormatter.byteCount(cleanerStore.selectedSizeBytes))
                            .font(.system(size: 20, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .lineLimit(1)
                            .fixedSize()
                    }

                    let selectedCount = cleanerStore.selectedCandidates.count
                    let cautionNote = cleanerStore.selectedCautionCount > 0
                        ? "（含 \(cleanerStore.selectedCautionCount) 项按需清理）"
                        : ""
                    Text("已选 \(selectedCount) 项\(cautionNote)")
                        .font(.system(size: 11))
                        .foregroundStyle(cleanerStore.selectedCautionCount > 0 ? .orange : .secondary)
                        .lineLimit(1)
                } else if cleanerStore.isScanning {
                    Text("正在扫描磁盘空间占用...")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else if cleanerStore.lastScannedAt == nil {
                    Text("点击右上角「开始扫描」分析开发者空间占用")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else {
                    Text("暂未选择清理项")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer()

            Button {
                isConfirmingDelete = true
            } label: {
                let count = cleanerStore.selectedCandidates.count
                Text(count > 0 ? "清理所选 (\(count))" : "清理所选")
                    .padding(.horizontal, 8)
            }
            .buttonStyle(.borderedProminent)
            .tint(cleanerStore.selectedCautionCount > 0 ? .orange : .accentColor)
            .controlSize(.large)
            .fixedSize()
            .disabled(
                cleanerStore.selectedCandidates.isEmpty
                    || cleanerStore.isScanning
                    || cleanerStore.isCleaning
            )
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var deleteConfirmBanner: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 16))
                .foregroundStyle(cleanerStore.selectedCautionCount > 0 ? .red : .orange)

            VStack(alignment: .leading, spacing: 2) {
                Text(
                    "确认永久清理 \(cleanerStore.selectedCandidates.count) 项，预计释放 \(ByteRateFormatter.byteCount(cleanerStore.selectedSizeBytes))？"
                )
                .font(.system(size: 12.5, weight: .semibold))

                if cleanerStore.selectedCautionCount > 0 {
                    Text("包含 \(cleanerStore.selectedCautionCount) 项按需清理项（模拟器、SDK 或虚拟磁盘），删除后需重新下载或重建。")
                        .font(.system(size: 11))
                        .foregroundStyle(.red)
                } else {
                    Text("清理前将自动复检符号链接、挂载点与 Git 跟踪状态。")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            Button("取消") {
                isConfirmingDelete = false
            }
            .fixedSize()

            Button("确认清理", role: .destructive) {
                isConfirmingDelete = false
                cleanerStore.cleanSelected()
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .fixedSize()
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background((cleanerStore.selectedCautionCount > 0 ? Color.red : Color.orange).opacity(0.10))
    }

    private func resultBanner(_ result: CleanupExecutionResult) -> some View {
        HStack(spacing: 10) {
            Image(systemName: result.failures.isEmpty ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .font(.system(size: 15))
                .foregroundStyle(result.failures.isEmpty ? .green : .orange)

            let summaryText = result.reclaimedBytes > 0
                ? "已清理 \(result.deletedCount) 项，实际释放 \(ByteRateFormatter.byteCount(result.reclaimedBytes))"
                : "已处理 \(result.deletedCount) 项，无额外可释放空间"
            Text(summaryText)
                .font(.system(size: 12, weight: .medium))

            if !result.failures.isEmpty {
                Text("· \(result.failures.count) 项跳过：\(result.failures.first?.reason ?? "")")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 9)
        .background((result.failures.isEmpty ? Color.green : Color.orange).opacity(0.10))
    }

    // MARK: - List Area (Grouped Native Sections, Airy Rows)

    @ViewBuilder
    private var contentArea: some View {
        if cleanerStore.isScanning {
            VStack(spacing: 12) {
                ProgressView()
                    .controlSize(.large)
                Text("正在扫描开发者缓存与大体积目录...")
                    .font(.system(size: 13.5, weight: .medium))
                Text("自动跳过符号链接与虚拟挂载点")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if cleanerStore.isCleaning {
            VStack(spacing: 12) {
                ProgressView()
                    .controlSize(.large)
                Text("正在清理所选项目...")
                    .font(.system(size: 13.5, weight: .medium))
                Text("CLI 清理（如 iOS 模拟器运行时 / pnpm）可能需要数秒")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if cleanerStore.lastScannedAt == nil {
            VStack(spacing: 10) {
                Image(systemName: "externaldrive.badge.checkmark")
                    .font(.system(size: 36))
                    .foregroundStyle(.tertiary)
                Text("准备就绪")
                    .font(.system(size: 14, weight: .semibold))
                Text("在左侧选择扫描范围后，点击「开始扫描」即可查看各目录空间占用。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if visibleSafeCandidates.isEmpty && visibleCautionCandidates.isEmpty && cleanerStore.protectedCandidates.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: "checkmark.seal")
                    .font(.system(size: 34))
                    .foregroundStyle(.green)
                Text("当前分类下没有超过 10 MB 的可清理项")
                    .font(.system(size: 13.5, weight: .medium))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if !cleanerStore.warnings.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(cleanerStore.warnings, id: \.self) { warning in
                                Text("• \(warning)")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.orange)
                            }
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                    }

                    if !visibleSafeCandidates.isEmpty {
                        groupedSection(
                            title: "可安全清理",
                            subtitle: "纯缓存与构建产物，删后自动重建",
                            totalSize: cleanerStore.totalSafeSizeBytes,
                            tint: .primary,
                            items: visibleSafeCandidates
                        )
                    }

                    if !visibleCautionCandidates.isEmpty {
                        groupedSection(
                            title: "按需清理 · 需手动确认",
                            subtitle: "模拟器、多版本 SDK、归档与虚拟磁盘，默认不勾选",
                            totalSize: cleanerStore.totalCautionSizeBytes,
                            tint: .orange,
                            items: visibleCautionCandidates
                        )
                    }

                    if selectedFilter == .all && !cleanerStore.protectedCandidates.isEmpty {
                        groupedSection(
                            title: "安全护栏已跳过",
                            subtitle: "检测到符号链接、挂载点或 Git 已跟踪文件",
                            totalSize: nil,
                            tint: .secondary,
                            items: cleanerStore.protectedCandidates
                        )
                    }
                }
                .padding(20)
            }
        }
    }

    private var visibleSafeCandidates: [CleanupCandidate] {
        switch selectedFilter {
        case .all, .safe:
            return cleanerStore.safeCandidates
        case .caution:
            return []
        }
    }

    private var visibleCautionCandidates: [CleanupCandidate] {
        switch selectedFilter {
        case .all, .caution:
            return cleanerStore.cautionCandidates
        case .safe:
            return []
        }
    }

    private func groupedSection(
        title: String,
        subtitle: String,
        totalSize: Int64?,
        tint: Color,
        items: [CleanupCandidate]
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(title) (\(items.count))")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(tint)
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                Spacer()
                if let totalSize {
                    Text(ByteRateFormatter.byteCount(totalSize))
                        .font(.system(size: 12, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 4)

            VStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    candidateRow(item)
                    if index < items.count - 1 {
                        Divider()
                            .padding(.leading, 44)
                            .opacity(0.6)
                    }
                }
            }
            .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 10))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.75)
            )
        }
    }

    private func candidateRow(_ item: CleanupCandidate) -> some View {
        let isHovered = hoveredCandidateID == item.id

        return HStack(alignment: .center, spacing: 12) {
            if item.isSelectable {
                Image(systemName: item.isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 16))
                    .foregroundStyle(
                        item.isSelected
                            ? (item.riskLevel == .caution ? Color.orange : Color.accentColor)
                            : Color.secondary.opacity(0.65)
                    )
                    .frame(width: 20)
            } else {
                Image(systemName: "shield.lefthalf.filled")
                    .font(.system(size: 15))
                    .foregroundStyle(.orange)
                    .frame(width: 20)
                    .help(item.safetyStatus.protectionReason ?? "已保护")
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 7) {
                    Text(item.category.displayTitle)
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(1)

                    Text(item.category.badgeText)
                        .font(.system(size: 10, weight: .medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(
                            (item.riskLevel == .caution ? Color.orange : Color.primary).opacity(0.08),
                            in: Capsule()
                        )
                        .foregroundStyle(item.riskLevel == .caution ? Color.orange : Color.secondary)

                    if item.action.isCLI {
                        Image(systemName: "terminal")
                            .font(.system(size: 10))
                            .foregroundStyle(.tertiary)
                            .help("将通过命令行执行：\(item.action.commandSummary ?? "")")
                    }
                }

                HStack(spacing: 6) {
                    Text(item.displayPath ?? AppSettings.abbreviateHomePath(item.url.path))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                if let reason = item.safetyStatus.protectionReason {
                    Text("已保护：\(reason)")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.orange)
                        .lineLimit(1)
                } else if item.riskLevel == .caution, let impact = item.impactNote {
                    Text(impact)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 12)

            Text(ByteRateFormatter.byteCount(item.sizeBytes))
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(item.isSelectable ? .primary : .secondary)
                .lineLimit(1)
                .fixedSize()

            if FileManager.default.fileExists(atPath: item.url.path) {
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([item.url])
                } label: {
                    Image(systemName: "folder")
                        .font(.system(size: 12))
                        .foregroundStyle(isHovered ? .primary : .secondary)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.borderless)
                .help("在访达中显示")
            } else {
                Spacer().frame(width: 24)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(
            isHovered ? Color.primary.opacity(0.04) : Color.clear
        )
        .contentShape(Rectangle())
        .onHover { hovering in
            hoveredCandidateID = hovering ? item.id : (hoveredCandidateID == item.id ? nil : hoveredCandidateID)
        }
        .onTapGesture {
            if item.isSelectable {
                cleanerStore.toggleSelection(for: item.id)
            }
        }
        .help(item.impactNote ?? "")
    }

    // MARK: - Styling Helpers

    private func iconName(for group: CleanupRuleGroup) -> String {
        switch group {
        case .xcodeAndiOS:
            return "hammer"
        case .androidAndGradle:
            return "cpu"
        case .flutterAndDart:
            return "bird"
        case .nodeAndPackages:
            return "shippingbox"
        case .dockerAndColima:
            return "cube"
        case .devCaches:
            return "folder.badge.gearshape"
        }
    }

    private func groupColor(for group: CleanupRuleGroup) -> Color {
        switch group {
        case .xcodeAndiOS:
            return .blue
        case .androidAndGradle:
            return .green
        case .flutterAndDart:
            return .teal
        case .nodeAndPackages:
            return .purple
        case .dockerAndColima:
            return .indigo
        case .devCaches:
            return .secondary
        }
    }
}
