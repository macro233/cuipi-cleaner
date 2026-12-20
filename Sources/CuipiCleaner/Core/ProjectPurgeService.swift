import Foundation

struct ProjectArtifact: Identifiable, Hashable {
    let id: String
    let projectRoot: String
    let projectName: String
    let path: String
    let displayPath: String
    let kind: String
    let sizeBytes: Int64
    let lastModified: Date?
    let isRecent: Bool
    let protectionNote: String?

    var isSelectable: Bool { protectionNote == nil }

    var ageText: String {
        guard let lastModified else { return "未知" }
        let days = max(0, Calendar.current.dateComponents([.day], from: lastModified, to: Date()).day ?? 0)
        if days == 0 { return "今天" }
        if days < 7 { return "\(days) 天前" }
        if days < 60 { return "\(days / 7) 周前" }
        return "\(days / 30) 个月前"
    }
}

/// Mole `purge` 的原生 Swift 拆解：只清理可重建的项目构建产物，
/// 默认跳过最近 7 天内仍有活动的产物、Git 跟踪文件与含密钥/部署文件的目录。
final class ProjectPurgeService {
    static let shared = ProjectPurgeService()
    private init() {}

    private let rootsKey = "cuipi.purge.scanRoots"
    private let artifactNames: Set<String> = [
        "node_modules", "target", ".build", "build", "dist",
        ".next", ".nuxt", ".turbo", ".parcel-cache",
        "pods", "__pycache__", ".venv", "venv", ".tox",
        ".mypy_cache", ".pytest_cache", "coverage", ".nyc_output",
        "deriveddata"
    ]
    private let secretNames: Set<String> = [
        "id_rsa", "id_ed25519", "id_ecdsa", "id_dsa",
        ".env", ".env.local", ".env.production", "credentials",
        "deploy_key", "deployment_key", "secret_key"
    ]
    private let projectMarkers: Set<String> = [
        ".git", "package.json", "pnpm-lock.yaml", "yarn.lock", "package-lock.json",
        "Cargo.toml", "go.mod", "pyproject.toml", "requirements.txt",
        "pom.xml", "build.gradle", "build.gradle.kts", "settings.gradle",
        "Package.swift", "Gemfile", "composer.json", "pubspec.yaml", "Makefile"
    ]

    func defaultRoots() -> [String] {
        let fm = FileManager.default
        let candidates = ["Projects", "GitHub", "dev", "Developer", "Code", "Workspace", "work", "src"]
        return candidates
            .map { "\(ProtectedPaths.home)/\($0)" }
            .filter { fm.fileExists(atPath: $0) }
    }

    func loadRoots() -> [String] {
        if let saved = UserDefaults.standard.stringArray(forKey: rootsKey) {
            return Self.deduplicated(saved)
        }
        return defaultRoots()
    }

    func saveRoots(_ roots: [String]) {
        UserDefaults.standard.set(Self.deduplicated(roots), forKey: rootsKey)
    }

    private static func deduplicated(_ roots: [String]) -> [String] {
        let normalized = roots
            .map { URL(fileURLWithPath: $0).standardizedFileURL.path }
            .filter { FileManager.default.fileExists(atPath: $0) }
        var result: [String] = []
        for path in normalized where !result.contains(where: { path.hasPrefix($0 + "/") }) {
            result.append(path)
        }
        return result
    }

    func scan(roots: [String]) async -> [ProjectArtifact] {
        await Task.detached(priority: .userInitiated) {
            var found: [ProjectArtifact] = []
            var visited = 0
            for root in roots {
                let standardized = URL(fileURLWithPath: root).standardizedFileURL.path
                guard FileManager.default.fileExists(atPath: standardized) else { continue }
                Self.walk(
                    directory: standardized,
                    root: standardized,
                    depth: 0,
                    visited: &visited,
                    artifactNames: self.artifactNames,
                    secretNames: self.secretNames,
                    projectMarkers: self.projectMarkers,
                    results: &found
                )
                if visited > 260_000 { break }
            }
            return found.sorted { $0.sizeBytes > $1.sizeBytes }
        }.value
    }

    private static func walk(
        directory: String,
        root: String,
        depth: Int,
        visited: inout Int,
        artifactNames: Set<String>,
        secretNames: Set<String>,
        projectMarkers: Set<String>,
        results: inout [ProjectArtifact]
    ) {
        guard depth <= 6, visited < 260_000 else { return }
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(atPath: directory) else { return }

        for entry in entries {
            visited += 1
            if visited >= 260_000 { return }
            if entry == ".git" || entry == ".svn" || entry == ".hg" { continue }
            if entry == "Library" || entry == "Applications" || entry == ".Trash" { continue }

            let full = (directory as NSString).appendingPathComponent(entry)
            let lower = entry.lowercased()
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: full, isDirectory: &isDir), isDir.boolValue else { continue }

            let attrs = try? fm.attributesOfItem(atPath: full)
            if (attrs?[.type] as? FileAttributeType) == .typeSymbolicLink { continue }

            if artifactNames.contains(lower) {
                let projectRoot = findProjectRoot(for: full, stoppingAt: root, markers: projectMarkers)
                let size = directorySize(atPath: full)
                guard size >= 512 * 1024 else { continue }
                let modified = attrs?[.modificationDate] as? Date
                let recent = modified.map { Date().timeIntervalSince($0) < 7 * 24 * 3600 } ?? false
                let protection = protectionNote(
                    artifactPath: full,
                    projectRoot: projectRoot,
                    secretNames: secretNames
                )
                results.append(ProjectArtifact(
                    id: full,
                    projectRoot: projectRoot,
                    projectName: (projectRoot as NSString).lastPathComponent,
                    path: full,
                    displayPath: ProtectedPaths.displayPath(for: full),
                    kind: entry,
                    sizeBytes: size,
                    lastModified: modified,
                    isRecent: recent,
                    protectionNote: protection
                ))
                continue
            }

            walk(
                directory: full,
                root: root,
                depth: depth + 1,
                visited: &visited,
                artifactNames: artifactNames,
                secretNames: secretNames,
                projectMarkers: projectMarkers,
                results: &results
            )
        }
    }

    private static func findProjectRoot(for path: String, stoppingAt root: String, markers: Set<String>) -> String {
        let fm = FileManager.default
        var current = (path as NSString).deletingLastPathComponent
        while current.count > root.count && current.hasPrefix(root) {
            if let entries = try? fm.contentsOfDirectory(atPath: current),
               entries.contains(where: { markers.contains($0) }) {
                return current
            }
            let parent = (current as NSString).deletingLastPathComponent
            if parent == current { break }
            current = parent
        }
        return root
    }

    private static func protectionNote(artifactPath: String, projectRoot: String, secretNames: Set<String>) -> String? {
        let fm = FileManager.default
        if let entries = try? fm.contentsOfDirectory(atPath: artifactPath) {
            if entries.contains(".git") {
                return "产物内包含独立 Git 仓库，已跳过"
            }
            if entries.contains(where: { secretNames.contains($0.lowercased()) || $0.lowercased().hasSuffix(".pem") || $0.lowercased().hasSuffix(".key") }) {
                return "目录内含密钥/部署文件，已跳过"
            }
        }
        guard fm.fileExists(atPath: "\(projectRoot)/.git") else { return nil }
        let relative = artifactPath.dropFirst(projectRoot.count + 1)
        let result = ShellRunner.run(
            "/usr/bin/git",
            ["-C", projectRoot, "ls-files", "--", String(relative)],
            timeout: 8
        )
        if result.succeeded, !result.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "包含 Git 已跟踪文件，已跳过"
        }
        return nil
    }

    private static func directorySize(atPath path: String) -> Int64 {
        let fm = FileManager.default
        let url = URL(fileURLWithPath: path)
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .fileSizeKey]
        guard let enumerator = fm.enumerator(
            at: url,
            includingPropertiesForKeys: Array(keys),
            options: [.skipsPackageDescendants],
            errorHandler: { _, _ in true }
        ) else { return 0 }

        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            guard let values = try? fileURL.resourceValues(forKeys: keys),
                  values.isRegularFile == true else { continue }
            total += Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? values.fileSize ?? 0)
        }
        return total
    }

    func delete(_ artifacts: [ProjectArtifact], mode: CleanExecutionMode) -> ExecutionResult {
        let items = artifacts.filter(\.isSelectable).map { artifact in
            ScanItem(
                id: artifact.path,
                name: "\(artifact.projectName) · \(artifact.kind)",
                path: artifact.path,
                displayPath: artifact.displayPath,
                sizeBytes: artifact.sizeBytes,
                category: .devTools,
                tier: .safe,
                reason: "项目构建产物，可通过重新构建恢复",
                impact: "下次构建时会重新生成，不影响源码",
                regrows: "重新构建时再生",
                lastModified: artifact.lastModified,
                ownerAppName: nil,
                ownerAppInstalled: nil,
                ownerAppRunning: false,
                isAutoCleanWhitelist: false,
                manualCommand: nil
            )
        }
        guard !items.isEmpty else {
            return ExecutionResult(succeededCount: 0, skippedCount: 0, freedBytes: 0, trashedFolderPath: nil, skippedReasons: [], mode: mode)
        }
        return SafeTrashExecutor.shared.execute(
            items: items,
            source: .manual,
            mode: mode,
            allowProtectedPaths: Set(items.map { URL(fileURLWithPath: $0.path).standardizedFileURL.path })
        )
    }
}