import Darwin
import Foundation

public nonisolated struct DiskCleanerEngine: Sendable {
    public static let flutterCacheNames: [String] = [".dart_tool", "build"]
    public static let skipDirectoryNames: Set<String> = [
        ".git",
        ".gradle",
        ".next",
        ".venv",
        "node_modules",
        "Pods"
    ]

    private static let flutterSDKPattern = #"^\s*sdk:\s*['"]?flutter['"]?\s*(?:#.*)?$"#

    public struct SimulatorRuntimeInfo: Sendable, Equatable {
        public let identifier: String
        public let platformName: String
        public let version: String
        public let build: String
        public let sizeBytes: Int64
        public let deletable: Bool
        public let path: String?

        public var displayTitle: String {
            "\(platformName) \(version) (\(build))"
        }
    }

    private struct StaticDirectoryRule: Sendable {
        let relativePath: String
        let title: String
        let badge: String
        let group: CleanupRuleGroup
        let riskLevel: CleanupRiskLevel
        let action: CleanupAction
        let impactNote: String?
    }

    private struct SubdirectoryExpansionRule: Sendable {
        let parentRelativePath: String
        let badge: String
        let group: CleanupRuleGroup
        let riskLevel: CleanupRiskLevel
        let impactNote: String
        let minimumCount: Int
        let titlePrefix: String?
    }

    private static let devCacheRules: [StaticDirectoryRule] = [
        StaticDirectoryRule(
            relativePath: "Library/Caches/Google",
            title: "Google / Chrome 缓存",
            badge: "Chrome",
            group: .devCaches,
            riskLevel: .safe,
            action: .clearDirectoryContents,
            impactNote: nil
        ),
        StaticDirectoryRule(
            relativePath: "Library/Caches/Huawei",
            title: "Huawei / DevEco 缓存",
            badge: "Huawei",
            group: .devCaches,
            riskLevel: .safe,
            action: .clearDirectoryContents,
            impactNote: nil
        ),
        StaticDirectoryRule(
            relativePath: "Library/Caches/org.swift.swiftpm",
            title: "SwiftPM 缓存",
            badge: "SwiftPM",
            group: .devCaches,
            riskLevel: .safe,
            action: .clearDirectoryContents,
            impactNote: nil
        ),
        StaticDirectoryRule(
            relativePath: "Library/Caches/go-build",
            title: "Go 编译缓存",
            badge: "Go",
            group: .devCaches,
            riskLevel: .safe,
            action: .clearDirectoryContents,
            impactNote: nil
        ),
        StaticDirectoryRule(
            relativePath: "Library/Caches/ms-playwright",
            title: "Playwright 浏览器缓存",
            badge: "Playwright",
            group: .devCaches,
            riskLevel: .safe,
            action: .clearDirectoryContents,
            impactNote: nil
        ),
        StaticDirectoryRule(
            relativePath: "Library/Caches/Cypress",
            title: "Cypress 缓存",
            badge: "Cypress",
            group: .devCaches,
            riskLevel: .safe,
            action: .clearDirectoryContents,
            impactNote: nil
        ),
        StaticDirectoryRule(
            relativePath: "Library/Caches/JetBrains",
            title: "JetBrains 缓存",
            badge: "JetBrains",
            group: .devCaches,
            riskLevel: .safe,
            action: .clearDirectoryContents,
            impactNote: nil
        ),
        StaticDirectoryRule(
            relativePath: "Library/Caches/pip",
            title: "Python pip 缓存",
            badge: "pip",
            group: .devCaches,
            riskLevel: .safe,
            action: .clearDirectoryContents,
            impactNote: nil
        ),
        StaticDirectoryRule(
            relativePath: ".cache",
            title: "通用 CLI 缓存 (~/.cache)",
            badge: "Cache",
            group: .devCaches,
            riskLevel: .safe,
            action: .clearDirectoryContents,
            impactNote: nil
        )
    ]

    public init() {}

    // MARK: - Public Scan & Clean API

    public func scan(
        configuration: CleanupScanConfiguration,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> CleanupScanReport {
        let resolvedHome = Self.canonicalURL(homeDirectory) ?? homeDirectory.standardizedFileURL
        let groups = Array(configuration.enabledGroups)
        guard !groups.isEmpty else {
            return CleanupScanReport(candidates: [], warnings: [])
        }

        let lock = NSLock()
        var collectedCandidates: [CleanupCandidate] = []
        var collectedWarnings: [String] = []

        DispatchQueue.concurrentPerform(iterations: groups.count) { index in
            let group = groups[index]
            var localCandidates: [CleanupCandidate] = []
            var localWarnings: [String] = []

            switch group {
            case .xcodeAndiOS:
                Self.scanXcodeAndiOS(
                    home: resolvedHome,
                    configuration: configuration,
                    candidates: &localCandidates,
                    warnings: &localWarnings
                )
            case .androidAndGradle:
                Self.scanAndroidAndGradle(
                    home: resolvedHome,
                    configuration: configuration,
                    candidates: &localCandidates
                )
            case .flutterAndDart:
                Self.scanFlutterAndDart(
                    home: resolvedHome,
                    configuration: configuration,
                    candidates: &localCandidates,
                    warnings: &localWarnings
                )
            case .nodeAndPackages:
                Self.scanNodeAndPackages(
                    home: resolvedHome,
                    configuration: configuration,
                    candidates: &localCandidates
                )
            case .dockerAndColima:
                Self.scanDockerAndColima(
                    home: resolvedHome,
                    configuration: configuration,
                    candidates: &localCandidates
                )
            case .devCaches:
                Self.scanDevCaches(
                    home: resolvedHome,
                    configuration: configuration,
                    candidates: &localCandidates
                )
            }

            lock.lock()
            collectedCandidates.append(contentsOf: localCandidates)
            collectedWarnings.append(contentsOf: localWarnings)
            lock.unlock()
        }

        // Deduplicate by candidate ID while keeping deterministic order.
        var seenIDs = Set<String>()
        var deduplicated: [CleanupCandidate] = []
        for candidate in collectedCandidates where seenIDs.insert(candidate.id).inserted {
            deduplicated.append(candidate)
        }

        // Sort into sections: Safe -> Caution -> Protected, then by size descending, then path ascending.
        deduplicated.sort { lhs, rhs in
            let lhsRank = Self.sectionRank(for: lhs)
            let rhsRank = Self.sectionRank(for: rhs)
            if lhsRank != rhsRank {
                return lhsRank < rhsRank
            }
            if lhs.sizeBytes != rhs.sizeBytes {
                return lhs.sizeBytes > rhs.sizeBytes
            }
            return lhs.url.path < rhs.url.path
        }

        return CleanupScanReport(
            candidates: deduplicated,
            warnings: collectedWarnings.sorted()
        )
    }

    /// Backwards-compatible scan helper used by legacy callers/tests.
    public func scan(
        includeXcodeDerivedData: Bool,
        includeFlutterCaches: Bool,
        flutterScanRoots: [URL],
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> CleanupScanReport {
        var warnings: [String] = []
        var candidates: [CleanupCandidate] = []
        let resolvedHome = Self.canonicalURL(homeDirectory) ?? homeDirectory.standardizedFileURL

        if includeXcodeDerivedData {
            let derivedDataURL = resolvedHome
                .appendingPathComponent("Library/Developer/Xcode/DerivedData", isDirectory: true)
            if Self.pathExistsViaLstat(derivedDataURL.path) {
                let safety = Self.evaluateSafety(of: derivedDataURL, requiresGitCheck: false)
                let size = safety.isSafe ? Self.directorySize(at: derivedDataURL) : 0
                candidates.append(
                    CleanupCandidate(
                        url: derivedDataURL,
                        category: .xcodeDerivedData,
                        sizeBytes: size,
                        safetyStatus: safety,
                        riskLevel: .safe,
                        action: .clearDirectoryContents
                    )
                )
            }
        }

        if includeFlutterCaches {
            Self.scanFlutterProjects(
                roots: flutterScanRoots,
                minimumSizeBytes: 0,
                candidates: &candidates,
                warnings: &warnings
            )
        }

        candidates.sort { lhs, rhs in
            let lhsRank = Self.sectionRank(for: lhs)
            let rhsRank = Self.sectionRank(for: rhs)
            if lhsRank != rhsRank {
                return lhsRank < rhsRank
            }
            if lhs.sizeBytes != rhs.sizeBytes {
                return lhs.sizeBytes > rhs.sizeBytes
            }
            return lhs.url.path < rhs.url.path
        }

        return CleanupScanReport(candidates: candidates, warnings: warnings)
    }

    public func clean(
        candidates: [CleanupCandidate],
        mode: DeletionMode
    ) -> CleanupExecutionResult {
        var deletedCount = 0
        var reclaimedBytes: Int64 = 0
        var failures: [CleanupFailure] = []

        for item in candidates where item.isSelected {
            switch item.action {
            case .removeDirectory:
                guard Self.pathExistsViaLstat(item.url.path) else {
                    continue
                }
                let safety = Self.evaluateSafety(of: item.url, requiresGitCheck: item.category.requiresGitCheck)
                guard safety.isSafe else {
                    failures.append(
                        CleanupFailure(url: item.url, reason: safety.protectionReason ?? "未通过安全校验")
                    )
                    continue
                }
                do {
                    try Self.deleteItem(at: item.url, mode: mode)
                    deletedCount += 1
                    reclaimedBytes += item.sizeBytes
                } catch {
                    failures.append(CleanupFailure(url: item.url, reason: error.localizedDescription))
                }

            case .clearDirectoryContents:
                guard Self.pathExistsViaLstat(item.url.path) else {
                    continue
                }
                let safety = Self.evaluateSafety(of: item.url, requiresGitCheck: item.category.requiresGitCheck)
                guard safety.isSafe else {
                    failures.append(
                        CleanupFailure(url: item.url, reason: safety.protectionReason ?? "未通过安全校验")
                    )
                    continue
                }
                do {
                    let beforeSize = Self.directorySize(at: item.url)
                    try Self.clearContents(of: item.url, mode: mode)
                    let afterSize = Self.directorySize(at: item.url)
                    deletedCount += 1
                    reclaimedBytes += max(0, beforeSize - afterSize)
                } catch {
                    failures.append(CleanupFailure(url: item.url, reason: error.localizedDescription))
                }

            case let .removeAVD(iniURL):
                guard Self.pathExistsViaLstat(item.url.path) else {
                    continue
                }
                let safety = Self.evaluateSafety(of: item.url, requiresGitCheck: false)
                guard safety.isSafe else {
                    failures.append(
                        CleanupFailure(url: item.url, reason: safety.protectionReason ?? "未通过安全校验")
                    )
                    continue
                }
                do {
                    try Self.deleteItem(at: item.url, mode: mode)
                    if Self.isRegularFileViaLstat(iniURL.path) {
                        try? Self.deleteItem(at: iniURL, mode: mode)
                    }
                    deletedCount += 1
                    reclaimedBytes += item.sizeBytes
                } catch {
                    failures.append(CleanupFailure(url: item.url, reason: error.localizedDescription))
                }

            case let .runCommand(executable, arguments, measurePath):
                let beforeSize: Int64? = measurePath.map { Self.pathSize(at: $0) }
                let result = Self.runProcess(executable: executable, arguments: arguments)
                if result.exitCode == 0 {
                    deletedCount += 1
                    if let measurePath, let beforeSize {
                        let afterSize = Self.pathSize(at: measurePath)
                        reclaimedBytes += max(0, beforeSize - afterSize)
                    } else {
                        reclaimedBytes += item.sizeBytes
                    }
                } else {
                    let message = result.stderr.isEmpty ? "命令退出码 \(result.exitCode)" : result.stderr
                    failures.append(CleanupFailure(url: item.url, reason: message))
                }
            }
        }

        return CleanupExecutionResult(
            deletedCount: deletedCount,
            reclaimedBytes: reclaimedBytes,
            failures: failures,
            mode: mode
        )
    }

    // MARK: - Group Scanners

    private static func scanXcodeAndiOS(
        home: URL,
        configuration: CleanupScanConfiguration,
        candidates: inout [CleanupCandidate],
        warnings: inout [String]
    ) {
        // 1. Xcode DerivedData (Safe)
        let derivedDataURL = home.appendingPathComponent("Library/Developer/Xcode/DerivedData", isDirectory: true)
        if pathExistsViaLstat(derivedDataURL.path) {
            let safety = evaluateSafety(of: derivedDataURL, requiresGitCheck: false)
            let size = safety.isSafe ? directorySize(at: derivedDataURL) : 0
            if !safety.isSafe || size >= configuration.minimumSizeBytes {
                candidates.append(
                    CleanupCandidate(
                        url: derivedDataURL,
                        category: .xcodeDerivedData,
                        sizeBytes: size,
                        safetyStatus: safety,
                        riskLevel: .safe,
                        action: .clearDirectoryContents
                    )
                )
            }
        }

        // 2. Xcode Archives (Caution)
        appendStaticDirectoryRule(
            StaticDirectoryRule(
                relativePath: "Library/Developer/Xcode/Archives",
                title: "Xcode 历史打包归档",
                badge: "Archives",
                group: .xcodeAndiOS,
                riskLevel: .caution,
                action: .removeDirectory,
                impactNote: "历史 Archive 归档，删除后无法从 Organizer 再次导出或符号化"
            ),
            home: home,
            minimumSizeBytes: configuration.minimumSizeBytes,
            candidates: &candidates
        )

        // 3. Xcode iOS DeviceSupport per-device subdirectories (Caution)
        appendSubdirectoryExpansion(
            SubdirectoryExpansionRule(
                parentRelativePath: "Library/Developer/Xcode/iOS DeviceSupport",
                badge: "DeviceSupport",
                group: .xcodeAndiOS,
                riskLevel: .caution,
                impactNote: "真机调试符号，下次连接该真机时会重新拷贝",
                minimumCount: 1,
                titlePrefix: nil
            ),
            home: home,
            minimumSizeBytes: configuration.minimumSizeBytes,
            candidates: &candidates
        )

        guard configuration.includeCLIProviders else { return }

        // 4. iOS Simulator Runtimes via xcrun simctl runtime list -j (Caution)
        if let xcrun = resolveExecutable("xcrun", home: home) {
            let runtimeOutput = runProcess(executable: xcrun, arguments: ["simctl", "runtime", "list", "-j"])
            if runtimeOutput.exitCode == 0, let data = runtimeOutput.stdout.data(using: .utf8) {
                let runtimes = parseSimulatorRuntimesJSON(data).filter { $0.deletable }
                let latestByPlatform = Dictionary(grouping: runtimes, by: \.platformName)
                    .mapValues { list in
                        list.max { compareVersionStrings($0.version, $1.version) < 0 }?.identifier
                    }
                for runtime in runtimes where runtime.sizeBytes >= configuration.minimumSizeBytes {
                    let isLatest = latestByPlatform[runtime.platformName] == runtime.identifier
                    let note = isLatest
                        ? "当前最新模拟器运行时，删除后需重新下载"
                        : "旧版模拟器运行时，可安全释放（删除后如需该版本需重下）"
                    let targetURL = URL(
                        fileURLWithPath: runtime.path ?? "/Library/Developer/CoreSimulator/Images"
                    )
                    candidates.append(
                        CleanupCandidate(
                            id: "simctl-runtime-\(runtime.identifier)",
                            url: targetURL,
                            category: .developerRule(
                                title: runtime.displayTitle,
                                badge: "iOS Runtime",
                                group: .xcodeAndiOS
                            ),
                            sizeBytes: runtime.sizeBytes,
                            safetyStatus: .safe,
                            riskLevel: .caution,
                            action: .runCommand(
                                executable: xcrun,
                                arguments: ["simctl", "runtime", "delete", runtime.identifier],
                                measurePath: nil
                            ),
                            impactNote: note,
                            displayPath: "xcrun simctl runtime delete \(runtime.identifier)"
                        )
                    )
                }
            } else if !runtimeOutput.stderr.isEmpty {
                warnings.append("读取 iOS 模拟器运行时失败：\(runtimeOutput.stderr)")
            }

            // 5. CoreSimulator Devices via xcrun simctl erase all (Caution)
            let devicesURL = home.appendingPathComponent("Library/Developer/CoreSimulator/Devices", isDirectory: true)
            if pathExistsViaLstat(devicesURL.path) {
                let size = directorySizeIfRegularDirectory(at: devicesURL)
                if size >= configuration.minimumSizeBytes {
                    candidates.append(
                        CleanupCandidate(
                            id: "simctl-erase-all-\(devicesURL.path)",
                            url: devicesURL,
                            category: .developerRule(
                                title: "iOS 模拟器应用与数据",
                                badge: "SimDevices",
                                group: .xcodeAndiOS
                            ),
                            sizeBytes: size,
                            safetyStatus: .safe,
                            riskLevel: .caution,
                            action: .runCommand(
                                executable: xcrun,
                                arguments: ["simctl", "erase", "all"],
                                measurePath: devicesURL
                            ),
                            impactNote: "将清空所有 iOS 模拟器内已安装的 App 与本地数据（保留设备配置）",
                            displayPath: "xcrun simctl erase all"
                        )
                    )
                }
            }
        }
    }

    private static func scanAndroidAndGradle(
        home: URL,
        configuration: CleanupScanConfiguration,
        candidates: inout [CleanupCandidate]
    ) {
        // 1. Gradle caches & wrapper dists (Safe)
        appendStaticDirectoryRule(
            StaticDirectoryRule(
                relativePath: ".gradle/caches",
                title: "Gradle 依赖与构建缓存",
                badge: "Gradle",
                group: .androidAndGradle,
                riskLevel: .safe,
                action: .removeDirectory,
                impactNote: nil
            ),
            home: home,
            minimumSizeBytes: configuration.minimumSizeBytes,
            candidates: &candidates
        )
        appendStaticDirectoryRule(
            StaticDirectoryRule(
                relativePath: ".gradle/wrapper/dists",
                title: "Gradle Wrapper 分发包",
                badge: "Gradle",
                group: .androidAndGradle,
                riskLevel: .safe,
                action: .removeDirectory,
                impactNote: nil
            ),
            home: home,
            minimumSizeBytes: configuration.minimumSizeBytes,
            candidates: &candidates
        )

        // 2. Android AVD per emulator (Caution)
        let avdRoot = home.appendingPathComponent(".android/avd", isDirectory: true)
        if pathExistsViaLstat(avdRoot.path),
           let entries = try? FileManager.default.contentsOfDirectory(
               at: avdRoot,
               includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
               options: [.skipsHiddenFiles]
           ) {
            for entry in entries where entry.pathExtension == "avd" {
                let safety = evaluateSafety(of: entry, requiresGitCheck: false)
                let size = safety.isSafe ? directorySize(at: entry) : 0
                if safety.isSafe && size < configuration.minimumSizeBytes {
                    continue
                }
                let avdName = entry.deletingPathExtension().lastPathComponent
                let iniURL = avdRoot.appendingPathComponent("\(avdName).ini")
                candidates.append(
                    CleanupCandidate(
                        url: entry,
                        category: .developerRule(
                            title: "Android 模拟器 \(avdName)",
                            badge: "AVD",
                            group: .androidAndGradle
                        ),
                        sizeBytes: size,
                        safetyStatus: safety,
                        riskLevel: .caution,
                        action: .removeAVD(iniURL: iniURL),
                        impactNote: "删除该模拟器镜像及配置，如需使用需在 Android Studio 重建"
                    )
                )
            }
        }

        // 3. Android SDK NDK & system-images per version (Caution)
        appendSubdirectoryExpansion(
            SubdirectoryExpansionRule(
                parentRelativePath: "Library/Android/sdk/ndk",
                badge: "Android NDK",
                group: .androidAndGradle,
                riskLevel: .caution,
                impactNote: "Android NDK 版本，删除后 C/C++ 原生构建需重新下载",
                minimumCount: 1,
                titlePrefix: "NDK "
            ),
            home: home,
            minimumSizeBytes: configuration.minimumSizeBytes,
            candidates: &candidates
        )
        appendSubdirectoryExpansion(
            SubdirectoryExpansionRule(
                parentRelativePath: "Library/Android/sdk/system-images",
                badge: "Android Image",
                group: .androidAndGradle,
                riskLevel: .caution,
                impactNote: "Android 模拟器系统镜像，删除后对应 API 级别模拟器无法启动",
                minimumCount: 1,
                titlePrefix: "System Image "
            ),
            home: home,
            minimumSizeBytes: configuration.minimumSizeBytes,
            candidates: &candidates
        )
    }

    private static func scanFlutterAndDart(
        home: URL,
        configuration: CleanupScanConfiguration,
        candidates: inout [CleanupCandidate],
        warnings: inout [String]
    ) {
        // 1. Project Flutter caches (.dart_tool / build) (Safe)
        scanFlutterProjects(
            roots: configuration.flutterScanRoots,
            minimumSizeBytes: configuration.minimumSizeBytes,
            candidates: &candidates,
            warnings: &warnings
        )

        // 2. Global pub-cache & dartServer (Safe)
        appendStaticDirectoryRule(
            StaticDirectoryRule(
                relativePath: ".pub-cache",
                title: "Dart / Flutter pub-cache",
                badge: "pub-cache",
                group: .flutterAndDart,
                riskLevel: .safe,
                action: .removeDirectory,
                impactNote: nil
            ),
            home: home,
            minimumSizeBytes: configuration.minimumSizeBytes,
            candidates: &candidates
        )
        appendStaticDirectoryRule(
            StaticDirectoryRule(
                relativePath: ".dartServer",
                title: "Dart 分析服务器缓存",
                badge: "dartServer",
                group: .flutterAndDart,
                riskLevel: .safe,
                action: .removeDirectory,
                impactNote: nil
            ),
            home: home,
            minimumSizeBytes: configuration.minimumSizeBytes,
            candidates: &candidates
        )

        // 3. asdf multi-version Flutter SDKs (Caution, only when >= 2 versions installed)
        appendSubdirectoryExpansion(
            SubdirectoryExpansionRule(
                parentRelativePath: ".asdf/installs/flutter",
                badge: "Flutter SDK",
                group: .flutterAndDart,
                riskLevel: .caution,
                impactNote: "通过 asdf 安装的 Flutter 版本，建议保留当前在用版本并清理旧版",
                minimumCount: 2,
                titlePrefix: "Flutter "
            ),
            home: home,
            minimumSizeBytes: configuration.minimumSizeBytes,
            candidates: &candidates
        )
    }

    private static func scanNodeAndPackages(
        home: URL,
        configuration: CleanupScanConfiguration,
        candidates: inout [CleanupCandidate]
    ) {
        // 1. npm cache (Safe)
        let npmURL = home.appendingPathComponent(".npm", isDirectory: true)
        if pathExistsViaLstat(npmURL.path) {
            let safety = evaluateSafety(of: npmURL, requiresGitCheck: false)
            let size = safety.isSafe ? directorySize(at: npmURL) : 0
            if !safety.isSafe || size >= configuration.minimumSizeBytes {
                let action: CleanupAction
                let displayPath: String?
                if configuration.includeCLIProviders, let npm = resolveExecutable("npm", home: home) {
                    action = .runCommand(
                        executable: npm,
                        arguments: ["cache", "clean", "--force"],
                        measurePath: npmURL
                    )
                    displayPath = "npm cache clean --force"
                } else {
                    action = .removeDirectory
                    displayPath = nil
                }
                candidates.append(
                    CleanupCandidate(
                        url: npmURL,
                        category: .developerRule(title: "npm 缓存", badge: "npm", group: .nodeAndPackages),
                        sizeBytes: size,
                        safetyStatus: safety,
                        riskLevel: .safe,
                        action: action,
                        displayPath: displayPath
                    )
                )
            }
        }

        // 2. pnpm store (Safe, prefer pnpm store prune)
        let pnpmCLI = configuration.includeCLIProviders ? resolveExecutable("pnpm", home: home) : nil
        let pnpmStoreURL: URL = {
            if let pnpmCLI {
                let res = runProcess(executable: pnpmCLI, arguments: ["store", "path"])
                if res.exitCode == 0 {
                    let trimmed = res.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        return URL(fileURLWithPath: trimmed, isDirectory: true)
                    }
                }
            }
            let defaultHomePnpm = home.appendingPathComponent("pnpm", isDirectory: true)
            if pathExistsViaLstat(defaultHomePnpm.path) {
                return defaultHomePnpm
            }
            return home.appendingPathComponent("Library/pnpm/store", isDirectory: true)
        }()

        if pathExistsViaLstat(pnpmStoreURL.path) {
            let safety = evaluateSafety(of: pnpmStoreURL, requiresGitCheck: false)
            let size = safety.isSafe ? directorySize(at: pnpmStoreURL) : 0
            if safety.isSafe && size >= configuration.minimumSizeBytes, let pnpmCLI {
                candidates.append(
                    CleanupCandidate(
                        id: "pnpm-store-prune-\(pnpmStoreURL.path)",
                        url: pnpmStoreURL,
                        category: .developerRule(title: "pnpm Store 无用包清理", badge: "pnpm", group: .nodeAndPackages),
                        sizeBytes: size,
                        safetyStatus: .safe,
                        riskLevel: .safe,
                        action: .runCommand(
                            executable: pnpmCLI,
                            arguments: ["store", "prune"],
                            measurePath: pnpmStoreURL
                        ),
                        impactNote: "仅清理不再被任何项目引用的包（实际释放量取决于未引用比例）",
                        displayPath: "pnpm store prune"
                    )
                )
            }
        }
    }

    private static func scanDockerAndColima(
        home: URL,
        configuration: CleanupScanConfiguration,
        candidates: inout [CleanupCandidate]
    ) {
        let colimaDiskURL = home.appendingPathComponent(".colima/_lima/colima/disk")
        guard pathExistsViaLstat(colimaDiskURL.path) else { return }
        let size = pathSize(at: colimaDiskURL)
        guard size >= configuration.minimumSizeBytes else { return }

        guard configuration.includeCLIProviders,
              let colima = resolveExecutable("colima", home: home) else {
            return
        }

        candidates.append(
            CleanupCandidate(
                id: "colima-delete-\(colimaDiskURL.path)",
                url: colimaDiskURL.deletingLastPathComponent(),
                category: .developerRule(
                    title: "Colima 虚拟磁盘镜像",
                    badge: "Colima",
                    group: .dockerAndColima
                ),
                sizeBytes: size,
                safetyStatus: .safe,
                riskLevel: .caution,
                action: .runCommand(
                    executable: colima,
                    arguments: ["delete", "--force"],
                    measurePath: colimaDiskURL
                ),
                impactNote: "将删除整个 Colima 虚拟机及其内部的 Docker 容器、镜像与卷",
                displayPath: "colima delete --force"
            )
        )
    }

    private static func scanDevCaches(
        home: URL,
        configuration: CleanupScanConfiguration,
        candidates: inout [CleanupCandidate]
    ) {
        for rule in devCacheRules {
            appendStaticDirectoryRule(
                rule,
                home: home,
                minimumSizeBytes: configuration.minimumSizeBytes,
                candidates: &candidates
            )
        }
    }

    // MARK: - Rule Helpers

    private static func appendStaticDirectoryRule(
        _ rule: StaticDirectoryRule,
        home: URL,
        minimumSizeBytes: Int64,
        candidates: inout [CleanupCandidate]
    ) {
        let targetURL = home.appendingPathComponent(rule.relativePath, isDirectory: true)
        guard pathExistsViaLstat(targetURL.path) else { return }
        let safety = evaluateSafety(of: targetURL, requiresGitCheck: false)
        let size = safety.isSafe ? directorySize(at: targetURL) : 0
        if safety.isSafe && size < minimumSizeBytes {
            return
        }
        candidates.append(
            CleanupCandidate(
                url: targetURL,
                category: .developerRule(title: rule.title, badge: rule.badge, group: rule.group),
                sizeBytes: size,
                safetyStatus: safety,
                riskLevel: rule.riskLevel,
                action: rule.action,
                impactNote: rule.impactNote
            )
        )
    }

    private static func appendSubdirectoryExpansion(
        _ rule: SubdirectoryExpansionRule,
        home: URL,
        minimumSizeBytes: Int64,
        candidates: inout [CleanupCandidate]
    ) {
        let parentURL = home.appendingPathComponent(rule.parentRelativePath, isDirectory: true)
        guard pathExistsViaLstat(parentURL.path),
              let entries = try? FileManager.default.contentsOfDirectory(
                  at: parentURL,
                  includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                  options: [.skipsHiddenFiles]
              ) else {
            return
        }

        let directories = entries.filter { entry in
            guard let values = try? entry.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]) else {
                return false
            }
            return values.isDirectory == true && values.isSymbolicLink != true
        }
        guard directories.count >= rule.minimumCount else { return }

        for entry in directories {
            let safety = evaluateSafety(of: entry, requiresGitCheck: false)
            let size = safety.isSafe ? directorySize(at: entry) : 0
            if safety.isSafe && size < minimumSizeBytes {
                continue
            }
            let title = (rule.titlePrefix ?? "") + entry.lastPathComponent
            candidates.append(
                CleanupCandidate(
                    url: entry,
                    category: .developerRule(title: title, badge: rule.badge, group: rule.group),
                    sizeBytes: size,
                    safetyStatus: safety,
                    riskLevel: rule.riskLevel,
                    action: .removeDirectory,
                    impactNote: rule.impactNote
                )
            )
        }
    }

    private static func scanFlutterProjects(
        roots: [URL],
        minimumSizeBytes: Int64,
        candidates: inout [CleanupCandidate],
        warnings: inout [String]
    ) {
        var seenPaths = Set<String>()
        for rawRoot in roots {
            guard pathExistsViaLstat(rawRoot.path) else {
                warnings.append("扫描目录不存在：\(rawRoot.path)")
                continue
            }
            guard let resolvedRoot = canonicalURL(rawRoot) else {
                warnings.append("无法解析扫描目录：\(rawRoot.path)")
                continue
            }
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: resolvedRoot.path, isDirectory: &isDir),
                  isDir.boolValue else {
                warnings.append("扫描路径不是目录：\(rawRoot.path)")
                continue
            }

            let found = findFlutterCaches(under: resolvedRoot, warnings: &warnings)
            for (cacheURL, projectName, cacheName) in found {
                guard seenPaths.insert(cacheURL.path).inserted else { continue }
                guard pathExistsViaLstat(cacheURL.path) else { continue }

                let safety = evaluateSafety(of: cacheURL, requiresGitCheck: true)
                let size = directorySizeIfRegularDirectory(at: cacheURL)
                if safety.isSafe && size < minimumSizeBytes {
                    continue
                }
                candidates.append(
                    CleanupCandidate(
                        url: cacheURL,
                        category: .flutterCache(projectName: projectName, cacheName: cacheName),
                        sizeBytes: size,
                        safetyStatus: safety,
                        riskLevel: .safe,
                        action: .removeDirectory
                    )
                )
            }
        }
    }

    // MARK: - Simulator JSON Parser

    public static func parseSimulatorRuntimesJSON(_ data: Data) -> [SimulatorRuntimeInfo] {
        guard let rawObject = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return []
        }

        var results: [SimulatorRuntimeInfo] = []
        for (key, value) in rawObject {
            guard let dict = value as? [String: Any] else { continue }
            let identifier = (dict["identifier"] as? String) ?? key
            let version = (dict["version"] as? String) ?? "unknown"
            let build = (dict["build"] as? String) ?? ""
            let deletable = (dict["deletable"] as? Bool) ?? true
            let path = dict["path"] as? String

            let sizeBytes: Int64
            if let num = dict["sizeBytes"] as? NSNumber {
                sizeBytes = num.int64Value
            } else {
                sizeBytes = 0
            }

            let platformID = (dict["platformIdentifier"] as? String) ?? ""
            let platformName: String
            if platformID.contains("iphone") {
                platformName = "iOS"
            } else if platformID.contains("watch") {
                platformName = "watchOS"
            } else if platformID.contains("appletv") {
                platformName = "tvOS"
            } else if platformID.contains("xr") || platformID.contains("vision") {
                platformName = "visionOS"
            } else {
                platformName = "Simulator"
            }

            results.append(
                SimulatorRuntimeInfo(
                    identifier: identifier,
                    platformName: platformName,
                    version: version,
                    build: build,
                    sizeBytes: sizeBytes,
                    deletable: deletable,
                    path: path
                )
            )
        }

        return results.sorted { $0.sizeBytes > $1.sizeBytes }
    }

    private static func compareVersionStrings(_ lhs: String, _ rhs: String) -> Int {
        let lParts = lhs.split(separator: ".").map { Int($0) ?? 0 }
        let rParts = rhs.split(separator: ".").map { Int($0) ?? 0 }
        let count = max(lParts.count, rParts.count)
        for i in 0..<count {
            let l = i < lParts.count ? lParts[i] : 0
            let r = i < rParts.count ? rParts[i] : 0
            if l != r { return l < r ? -1 : 1 }
        }
        return 0
    }

    private static func sectionRank(for candidate: CleanupCandidate) -> Int {
        if !candidate.safetyStatus.isSafe { return 2 }
        return candidate.riskLevel == .safe ? 0 : 1
    }

    // MARK: - Deletion Helpers

    private static func deleteItem(at url: URL, mode: DeletionMode) throws {
        switch mode {
        case .permanent:
            try FileManager.default.removeItem(at: url)
        case .trash:
            var resultingURL: NSURL?
            try FileManager.default.trashItem(at: url, resultingItemURL: &resultingURL)
        }
    }

    private static func clearContents(of directoryURL: URL, mode: DeletionMode) throws {
        let items = try FileManager.default.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: nil,
            options: []
        )
        var firstError: Error?
        for item in items {
            do {
                try deleteItem(at: item, mode: mode)
            } catch {
                if firstError == nil {
                    firstError = error
                }
            }
        }
        if let firstError {
            throw firstError
        }
    }

    // MARK: - Process Helpers

    private struct ProcessOutput {
        let exitCode: Int32
        let stdout: String
        let stderr: String
    }

    private static func resolveExecutable(_ name: String, home: URL) -> String? {
        let searchDirectories = [
            "/usr/bin",
            "/opt/homebrew/bin",
            "/usr/local/bin",
            home.appendingPathComponent(".asdf/shims").path,
            home.appendingPathComponent(".nvm/current/bin").path,
            home.appendingPathComponent(".local/bin").path,
            home.appendingPathComponent("Library/pnpm").path
        ]
        let fm = FileManager.default
        for dir in searchDirectories {
            let fullPath = (dir as NSString).appendingPathComponent(name)
            if fm.isExecutableFile(atPath: fullPath) {
                return fullPath
            }
        }
        return nil
    }

    private static func runProcess(executable: String, arguments: [String]) -> ProcessOutput {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments

        // Enrich PATH for GUI-launched processes so shims/tools (e.g. asdf, node) resolve reliably.
        var env = ProcessInfo.processInfo.environment
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let extraPaths = [
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "\(home)/.asdf/shims",
            "\(home)/Library/pnpm",
            "/usr/bin",
            "/bin"
        ].joined(separator: ":")
        let existingPath = env["PATH"] ?? ""
        env["PATH"] = existingPath.isEmpty ? extraPaths : "\(extraPaths):\(existingPath)"
        process.environment = env

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        do {
            try process.run()
        } catch {
            return ProcessOutput(exitCode: -1, stdout: "", stderr: error.localizedDescription)
        }

        let outData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        let stdout = String(data: outData, encoding: .utf8) ?? ""
        let stderr = (String(data: errData, encoding: .utf8) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return ProcessOutput(exitCode: process.terminationStatus, stdout: stdout, stderr: stderr)
    }

    // MARK: - Flutter Project Discovery (matches clean-build-caches.py)

    public static func isFlutterPubspecContent(_ content: String) -> Bool {
        guard let regex = try? NSRegularExpression(
            pattern: flutterSDKPattern,
            options: [.anchorsMatchLines]
        ) else {
            return false
        }
        let range = NSRange(content.startIndex..<content.endIndex, in: content)
        return regex.firstMatch(in: content, options: [], range: range) != nil
    }

    private static func findFlutterCaches(
        under root: URL,
        warnings: inout [String]
    ) -> [(url: URL, projectName: String, cacheName: String)] {
        let fm = FileManager.default
        var results: [(URL, String, String)] = []
        var stack: [URL] = [root]

        while let directory = stack.popLast() {
            let entries: [URL]
            do {
                entries = try fm.contentsOfDirectory(
                    at: directory,
                    includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                    options: []
                )
            } catch {
                warnings.append("无法读取目录 \(directory.path)：\(error.localizedDescription)")
                continue
            }

            var hasPubspec = false
            var subdirectories: [URL] = []

            for entry in entries {
                let name = entry.lastPathComponent
                if name == "pubspec.yaml" {
                    hasPubspec = true
                }
                if skipDirectoryNames.contains(name) {
                    continue
                }
                guard let values = try? entry.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]) else {
                    continue
                }
                if values.isSymbolicLink == true {
                    continue
                }
                if values.isDirectory == true {
                    subdirectories.append(entry)
                }
            }

            var isFlutterProject = false
            if hasPubspec {
                let pubspecURL = directory.appendingPathComponent("pubspec.yaml")
                if isRegularFileViaLstat(pubspecURL.path),
                   let text = try? String(contentsOf: pubspecURL, encoding: .utf8),
                   isFlutterPubspecContent(text) {
                    isFlutterProject = true
                    let projectName = directory.lastPathComponent
                    for cacheName in flutterCacheNames {
                        results.append((
                            directory.appendingPathComponent(cacheName, isDirectory: true),
                            projectName,
                            cacheName
                        ))
                    }
                }
            }

            for subdir in subdirectories.reversed() {
                if isFlutterProject && flutterCacheNames.contains(subdir.lastPathComponent) {
                    continue
                }
                stack.append(subdir)
            }
        }

        return results.sorted { $0.0.path < $1.0.path }
    }

    // MARK: - Safety Checks

    public static func evaluateSafety(of cacheURL: URL, isXcodeCache: Bool) -> CleanupSafetyStatus {
        evaluateSafety(of: cacheURL, requiresGitCheck: !isXcodeCache)
    }

    public static func evaluateSafety(of cacheURL: URL, requiresGitCheck: Bool) -> CleanupSafetyStatus {
        let path = cacheURL.path
        var targetStat = stat()
        guard lstat(path, &targetStat) == 0 else {
            return .protected(reason: "路径不存在")
        }

        // Must be a regular directory, never a symlink or regular file.
        guard (targetStat.st_mode & S_IFMT) == S_IFDIR else {
            return .protected(reason: "不是常规目录（可能为符号链接或文件）")
        }

        // Resolved canonical path must match target path exactly (no symlink indirection).
        guard let canonical = canonicalPath(path), canonical == path else {
            return .protected(reason: "包含符号链接路径")
        }

        // Must not be a mount point (device ID must match parent directory).
        if isMountPoint(path: path, targetStat: targetStat) {
            return .protected(reason: "路径为挂载点")
        }

        // For project-local caches, refuse deletion if Git tracks any files inside it.
        if requiresGitCheck {
            switch checkGitTrackedFiles(for: cacheURL) {
            case .untracked:
                break
            case .tracked:
                return .protected(reason: "包含 Git 已跟踪文件")
            case let .error(message):
                return .protected(reason: "Git 校验失败：\(message)")
            }
        }

        return .safe
    }

    private enum GitTrackCheckResult {
        case untracked
        case tracked
        case error(String)
    }

    private static func checkGitTrackedFiles(for cacheURL: URL) -> GitTrackCheckResult {
        let projectURL = cacheURL.deletingLastPathComponent()
        guard hasGitAncestor(startingAt: projectURL) else {
            return .untracked
        }

        let output = runProcess(
            executable: "/usr/bin/git",
            arguments: ["-C", projectURL.path, "ls-files", "--", cacheURL.lastPathComponent]
        )

        guard output.exitCode == 0 else {
            return .error(output.stderr.isEmpty ? "exit \(output.exitCode)" : output.stderr)
        }

        return output.stdout.isEmpty ? .untracked : .tracked
    }

    private static func hasGitAncestor(startingAt directory: URL) -> Bool {
        var current = directory.standardizedFileURL
        while true {
            let dotGitPath = current.appendingPathComponent(".git").path
            if pathExistsViaLstat(dotGitPath) {
                return true
            }
            if current.path == "/" || current.path.isEmpty {
                return false
            }
            let parent = current.deletingLastPathComponent().standardizedFileURL
            if parent.path == current.path {
                return false
            }
            current = parent
        }
    }

    // MARK: - POSIX & Size Helpers

    public static func pathExistsViaLstat(_ path: String) -> Bool {
        var st = stat()
        return lstat(path, &st) == 0
    }

    private static func isRegularFileViaLstat(_ path: String) -> Bool {
        var st = stat()
        guard lstat(path, &st) == 0 else { return false }
        return (st.st_mode & S_IFMT) == S_IFREG
    }

    public static func canonicalPath(_ path: String) -> String? {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    public static func canonicalURL(_ url: URL) -> URL? {
        guard let resolved = canonicalPath(url.path) else { return nil }
        return URL(fileURLWithPath: resolved)
    }

    private static func isMountPoint(path: String, targetStat: stat) -> Bool {
        let currentURL = URL(fileURLWithPath: path).standardizedFileURL
        if currentURL.path == "/" {
            return true
        }
        let parentPath = currentURL.deletingLastPathComponent().standardizedFileURL.path
        if parentPath == currentURL.path {
            return true
        }
        var parentStat = stat()
        guard lstat(parentPath, &parentStat) == 0 else {
            return true
        }
        return targetStat.st_dev != parentStat.st_dev
    }

    public static func pathSize(at url: URL) -> Int64 {
        var st = stat()
        guard lstat(url.path, &st) == 0 else { return 0 }
        let fileType = st.st_mode & S_IFMT
        if fileType == S_IFDIR {
            return directorySize(at: url)
        } else if fileType == S_IFREG {
            let allocated = Int64(st.st_blocks) * 512
            return allocated > 0 ? allocated : Int64(st.st_size)
        }
        return 0
    }

    private static func directorySizeIfRegularDirectory(at url: URL) -> Int64 {
        var st = stat()
        guard lstat(url.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR else {
            return 0
        }
        return directorySize(at: url)
    }

    public static func directorySize(at root: URL) -> Int64 {
        var rootStat = stat()
        guard lstat(root.path, &rootStat) == 0 else { return 0 }
        let rootDevice = rootStat.st_dev

        let fm = FileManager.default
        var total: Int64 = 0
        var stack: [URL] = [root]

        while let current = stack.popLast() {
            guard let items = try? fm.contentsOfDirectory(
                at: current,
                includingPropertiesForKeys: [
                    .isDirectoryKey,
                    .isSymbolicLinkKey,
                    .totalFileAllocatedSizeKey,
                    .fileSizeKey
                ],
                options: []
            ) else {
                continue
            }

            for item in items {
                guard let values = try? item.resourceValues(forKeys: [
                    .isDirectoryKey,
                    .isSymbolicLinkKey,
                    .totalFileAllocatedSizeKey,
                    .fileSizeKey
                ]) else {
                    continue
                }
                if values.isSymbolicLink == true {
                    continue
                }
                if values.isDirectory == true {
                    // Stay on the same filesystem to avoid descending into virtual mounts (e.g. CoreDevice/DeviceFS).
                    var subStat = stat()
                    if lstat(item.path, &subStat) == 0, subStat.st_dev == rootDevice {
                        stack.append(item)
                    }
                } else {
                    let size = values.totalFileAllocatedSize ?? values.fileSize ?? 0
                    total += Int64(size)
                }
            }
        }
        return total
    }
}
