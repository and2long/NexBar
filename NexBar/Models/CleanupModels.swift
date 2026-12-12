import Foundation

public nonisolated enum CleanupRiskLevel: String, Sendable, Equatable, Hashable {
    case safe
    case caution

    public var isSafe: Bool { self == .safe }
    public var isCaution: Bool { self == .caution }
}

public nonisolated enum CleanupRuleGroup: String, CaseIterable, Sendable, Identifiable, Hashable {
    case xcodeAndiOS
    case androidAndGradle
    case flutterAndDart
    case nodeAndPackages
    case dockerAndColima
    case devCaches

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .xcodeAndiOS:
            return "Xcode & iOS"
        case .androidAndGradle:
            return "Android & Gradle"
        case .flutterAndDart:
            return "Flutter & Dart"
        case .nodeAndPackages:
            return "Node / 包管理"
        case .dockerAndColima:
            return "Docker / Colima"
        case .devCaches:
            return "通用开发缓存"
        }
    }

    public var subtitle: String {
        switch self {
        case .xcodeAndiOS:
            return "DerivedData、iOS 模拟器运行时与数据、Archives、DeviceSupport"
        case .androidAndGradle:
            return "Gradle 缓存、Android 模拟器 AVD、NDK 与系统镜像"
        case .flutterAndDart:
            return "Flutter 项目缓存（.dart_tool / build）、pub-cache、dartServer、多版本 Flutter"
        case .nodeAndPackages:
            return "npm 缓存、pnpm store"
        case .dockerAndColima:
            return "Colima 虚拟磁盘镜像"
        case .devCaches:
            return "SwiftPM、Go、pip、Playwright、Cypress、JetBrains、Huawei、Chrome 等缓存"
        }
    }
}

public nonisolated enum CleanupAction: Sendable, Equatable, Hashable {
    case removeDirectory
    case clearDirectoryContents
    case removeAVD(iniURL: URL)
    case runCommand(executable: String, arguments: [String], measurePath: URL?)

    public var isCLI: Bool {
        if case .runCommand = self { return true }
        return false
    }

    public var commandSummary: String? {
        guard case let .runCommand(executable, arguments, _) = self else { return nil }
        let toolName = URL(fileURLWithPath: executable).lastPathComponent
        return ([toolName] + arguments).joined(separator: " ")
    }
}

public nonisolated enum CleanupCategory: Sendable, Equatable, Hashable {
    case xcodeDerivedData
    case flutterCache(projectName: String, cacheName: String)
    case developerRule(title: String, badge: String, group: CleanupRuleGroup)

    public var displayTitle: String {
        switch self {
        case .xcodeDerivedData:
            return "Xcode DerivedData"
        case let .flutterCache(projectName, _):
            return projectName
        case let .developerRule(title, _, _):
            return title
        }
    }

    public var badgeText: String {
        switch self {
        case .xcodeDerivedData:
            return "DerivedData"
        case let .flutterCache(_, cacheName):
            return cacheName
        case let .developerRule(_, badge, _):
            return badge
        }
    }

    public var group: CleanupRuleGroup {
        switch self {
        case .xcodeDerivedData:
            return .xcodeAndiOS
        case .flutterCache:
            return .flutterAndDart
        case let .developerRule(_, _, group):
            return group
        }
    }

    public var isXcode: Bool {
        if case .xcodeDerivedData = self { return true }
        return false
    }

    public var requiresGitCheck: Bool {
        if case .flutterCache = self { return true }
        return false
    }
}

public nonisolated enum CleanupSafetyStatus: Sendable, Equatable, Hashable {
    case safe
    case protected(reason: String)

    public var isSafe: Bool {
        if case .safe = self { return true }
        return false
    }

    public var protectionReason: String? {
        if case let .protected(reason) = self { return reason }
        return nil
    }
}

public nonisolated struct CleanupCandidate: Identifiable, Sendable, Equatable, Hashable {
    public let id: String
    public let url: URL
    public let category: CleanupCategory
    public let sizeBytes: Int64
    public let safetyStatus: CleanupSafetyStatus
    public let riskLevel: CleanupRiskLevel
    public let action: CleanupAction
    public let impactNote: String?
    public let displayPath: String?
    public var isSelected: Bool

    public init(
        id: String? = nil,
        url: URL,
        category: CleanupCategory,
        sizeBytes: Int64,
        safetyStatus: CleanupSafetyStatus,
        riskLevel: CleanupRiskLevel = .safe,
        action: CleanupAction = .removeDirectory,
        impactNote: String? = nil,
        displayPath: String? = nil,
        isSelected: Bool? = nil
    ) {
        self.id = id ?? url.path
        self.url = url
        self.category = category
        self.sizeBytes = sizeBytes
        self.safetyStatus = safetyStatus
        self.riskLevel = riskLevel
        self.action = action
        self.impactNote = impactNote
        self.displayPath = displayPath
        self.isSelected = isSelected ?? (safetyStatus.isSafe && riskLevel == .safe)
    }

    public var isSelectable: Bool {
        safetyStatus.isSafe
    }
}

public nonisolated struct CleanupScanConfiguration: Sendable, Equatable {
    public static let defaultMinimumSizeBytes: Int64 = 10 * 1_024 * 1_024

    public let enabledGroups: Set<CleanupRuleGroup>
    public let flutterScanRoots: [URL]
    public let minimumSizeBytes: Int64
    public let includeCLIProviders: Bool

    public init(
        enabledGroups: Set<CleanupRuleGroup> = Set(CleanupRuleGroup.allCases),
        flutterScanRoots: [URL] = [],
        minimumSizeBytes: Int64 = CleanupScanConfiguration.defaultMinimumSizeBytes,
        includeCLIProviders: Bool = true
    ) {
        self.enabledGroups = enabledGroups
        self.flutterScanRoots = flutterScanRoots
        self.minimumSizeBytes = minimumSizeBytes
        self.includeCLIProviders = includeCLIProviders
    }
}

public nonisolated enum DeletionMode: String, CaseIterable, Sendable, Identifiable {
    case permanent
    case trash

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .permanent:
            return "直接永久删除"
        case .trash:
            return "移入废纸篓"
        }
    }

    public var subtitle: String {
        switch self {
        case .permanent:
            return "立即释放磁盘空间（与 clean-build-caches.py 一致）"
        case .trash:
            return "保留恢复机会，清空废纸篓后释放空间"
        }
    }
}

public nonisolated struct CleanupScanReport: Sendable, Equatable {
    public let candidates: [CleanupCandidate]
    public let warnings: [String]
    public let scannedAt: Date

    public init(candidates: [CleanupCandidate], warnings: [String] = [], scannedAt: Date = Date()) {
        self.candidates = candidates
        self.warnings = warnings
        self.scannedAt = scannedAt
    }

    public var safeCandidates: [CleanupCandidate] {
        candidates.filter { $0.safetyStatus.isSafe && $0.riskLevel == .safe }
    }

    public var cautionCandidates: [CleanupCandidate] {
        candidates.filter { $0.safetyStatus.isSafe && $0.riskLevel == .caution }
    }

    public var protectedCandidates: [CleanupCandidate] {
        candidates.filter { !$0.safetyStatus.isSafe }
    }
}

public nonisolated struct CleanupFailure: Sendable, Equatable, Identifiable {
    public var id: String { url.path }
    public let url: URL
    public let reason: String

    public init(url: URL, reason: String) {
        self.url = url
        self.reason = reason
    }
}

public nonisolated struct CleanupExecutionResult: Sendable, Equatable {
    public let deletedCount: Int
    public let reclaimedBytes: Int64
    public let failures: [CleanupFailure]
    public let mode: DeletionMode

    public init(
        deletedCount: Int,
        reclaimedBytes: Int64,
        failures: [CleanupFailure],
        mode: DeletionMode
    ) {
        self.deletedCount = deletedCount
        self.reclaimedBytes = reclaimedBytes
        self.failures = failures
        self.mode = mode
    }
}
