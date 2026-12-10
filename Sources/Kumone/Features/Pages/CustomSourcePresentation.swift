import Foundation

/// Copy for the custom-source (自定义音源) settings, shared by both platforms.
extension CustomSourceItem.Status {
    /// One line for the source list and the detail page.
    var summary: String {
        switch self {
        case .unknown:
            return String(localized: "未启动")
        case .ready(let sources):
            guard !sources.isEmpty else { return String(localized: "可用") }
            return String(localized: "可用 · \(sources.joined(separator: "、"))")
        case .failed(let message):
            return String(localized: "失败：\(message)")
        }
    }

    var isFailure: Bool {
        if case .failed = self { return true }
        return false
    }

    var isReady: Bool {
        if case .ready = self { return true }
        return false
    }
}

extension CustomSourceItem {
    /// The list row's subtitle: version/author, then the status.
    var listSubtitle: String {
        var parts: [String] = []
        if !metadata.version.isEmpty { parts.append("v\(metadata.version)") }
        if !metadata.author.isEmpty { parts.append(metadata.author) }
        parts.append(status.summary)
        return parts.joined(separator: " · ")
    }

    var homepageURL: URL? {
        let trimmed = metadata.homepage.trimmingCharacters(in: .whitespaces)
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else { return nil }
        return url
    }
}

extension CustomSourceScript.LogEntry {
    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    /// "12:03:04 [warn] message", one entry of the diagnostics log.
    var formattedLine: String {
        "\(Self.timeFormatter.string(from: date)) [\(level.rawValue)] \(message)"
    }

    var isProblem: Bool { level == .warn || level == .error }
}

@MainActor
enum CustomSourceImport {
    /// An http(s) URL typed or pasted into the 从链接导入 prompt.
    static func url(from text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https", url.host != nil else { return nil }
        return url
    }

    /// Runs an import and reports the outcome as a toast.
    static func run(_ work: @escaping @MainActor () async throws -> CustomSourceItem) {
        Task { @MainActor in
            do {
                let item = try await work()
                ToastCenter.shared.show(String(localized: "已导入「\(item.metadata.name)」"))
                // Start it right away so the list shows whether it works.
                await CustomSourceStore.shared.verify(id: item.id)
            } catch is CancellationError {
            } catch {
                ToastCenter.shared.show(error.localizedDescription)
            }
        }
    }

    static var importTitle: String { String(localized: "导入音源") }
    static var fromFileTitle: String { String(localized: "从文件导入…") }
    static var fromURLTitle: String { String(localized: "从链接导入…") }
    static var fromTextTitle: String { String(localized: "粘贴脚本导入…") }
    static var footer: String {
        String(localized: "可导入洛雪音乐（LX Music）格式的自定义源脚本。拖动调整顺序，灰色歌曲会按顺序从已启用的音源中匹配。")
    }
}
