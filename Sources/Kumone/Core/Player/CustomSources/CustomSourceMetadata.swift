import CryptoKit
import Foundation

/// The header an LX Music (洛雪音乐) custom source script opens with:
///
/// ```js
/// /**
///  * @name 示例音源
///  * @description 仅供测试
///  * @version 1.0.0
///  * @author someone
///  * @homepage https://example.com
///  */
/// ```
///
/// Parsed the way LX Music parses it (`src/main/modules/userApi/utils.ts`):
/// the first block comment at the very start of the file, one `@key value`
/// per line, every field cut to LX's length limit.
struct CustomSourceMetadata: Codable, Hashable, Sendable {
    var name: String
    var description: String
    var version: String
    var author: String
    var homepage: String

    /// LX's per-field limits; longer values end in `...`.
    static let lengthLimits: [String: Int] = [
        "name": 24,
        "description": 36,
        "author": 56,
        "homepage": 1024,
        "version": 36,
    ]

    /// Parses `script`'s header. Throws `CustomSourceError.missingHeader`
    /// when the file does not open with a block comment, as LX does.
    static func parse(_ script: String, fallbackName: String? = nil) throws -> CustomSourceMetadata {
        // LX anchors at the first character; tolerate a BOM and leading
        // blank lines, which editors add and LX users never see.
        let trimmed = script.drop { $0 == "\u{FEFF}" || $0.isWhitespace }
        guard trimmed.hasPrefix("/*"),
              let end = trimmed.range(of: "*/")
        else { throw CustomSourceError.missingHeader }
        let header = trimmed[trimmed.startIndex..<end.upperBound]

        var fields: [String: String] = [:]
        for line in header.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            guard let (key, value) = field(in: line), lengthLimits[key] != nil else { continue }
            fields[key] = value
        }
        func value(_ key: String) -> String {
            let raw = fields[key] ?? ""
            let limit = lengthLimits[key] ?? .max
            return raw.count > limit ? String(raw.prefix(limit)) + "..." : raw
        }

        var name = value("name")
        if name.isEmpty {
            name = fallbackName.map { String($0.prefix(lengthLimits["name"] ?? 24)) }
                ?? String(localized: "自定义音源")
        }
        return CustomSourceMetadata(
            name: name,
            description: value("description"),
            version: value("version"),
            author: value("author"),
            homepage: value("homepage")
        )
    }

    /// `^\s?\*\s?@(\w+)\s(.+)$`, LX's line pattern.
    private static func field(in line: Substring) -> (String, String)? {
        var rest = line[...]
        if rest.first?.isWhitespace == true { rest = rest.dropFirst() }
        guard rest.first == "*" else { return nil }
        rest = rest.dropFirst()
        if rest.first?.isWhitespace == true { rest = rest.dropFirst() }
        guard rest.first == "@" else { return nil }
        rest = rest.dropFirst()
        let key = rest.prefix { $0.isLetter || $0.isNumber || $0 == "_" }
        guard !key.isEmpty else { return nil }
        rest = rest.dropFirst(key.count)
        guard let separator = rest.first, separator.isWhitespace else { return nil }
        let value = rest.dropFirst().trimmingCharacters(in: .whitespaces)
        guard !value.isEmpty else { return nil }
        return (String(key), value)
    }
}

/// One imported script as persisted in the manifest.
struct CustomSourceRecord: Codable, Hashable, Identifiable, Sendable {
    let id: String
    var metadata: CustomSourceMetadata
    var isEnabled: Bool
    let importedAt: Date
    /// Where the script was downloaded from, for an http(s) import.
    var originURL: URL?
    /// SHA-256 of the script text: duplicate detection and host cache key.
    var contentHash: String

    var sourceID: AudioSourceID { .custom(id) }
}

enum CustomSourceError: LocalizedError, Equatable {
    case missingHeader
    case emptyScript
    case scriptTooLarge(limit: Int)
    case notText
    case unsupportedURL
    case downloadFailed(String)
    case duplicate(name: String)
    case notFound
    case initTimedOut
    case initFailed(String)
    case requestTimedOut
    case requestFailed(String)
    case unsupportedSource
    case invalidResult
    case scriptUnresponsive
    case coolingDown(String)

    var errorDescription: String? {
        switch self {
        case .missingHeader:
            return String(localized: "无效的自定义源文件：缺少开头的注释说明")
        case .emptyScript:
            return String(localized: "自定义源文件为空")
        case .scriptTooLarge(let limit):
            return String(localized: "自定义源文件过大（上限 \(limit / 1_048_576) MB）")
        case .notText:
            return String(localized: "自定义源文件不是 UTF-8 文本")
        case .unsupportedURL:
            return String(localized: "只能从文件或 http(s) 链接导入")
        case .downloadFailed(let reason):
            return String(localized: "下载自定义源失败：\(reason)")
        case .duplicate(let name):
            return String(localized: "导入失败，脚本内容与已有的源「\(name)」相同")
        case .notFound:
            return String(localized: "找不到这个自定义源")
        case .initTimedOut:
            return String(localized: "自定义源初始化超时")
        case .initFailed(let reason):
            return String(localized: "自定义源初始化失败：\(reason)")
        case .requestTimedOut:
            return String(localized: "自定义源请求超时")
        case .requestFailed(let reason):
            return String(localized: "自定义源请求失败：\(reason)")
        case .unsupportedSource:
            return String(localized: "自定义源不支持这首歌的来源")
        case .invalidResult:
            return String(localized: "自定义源返回了无效的链接")
        case .scriptUnresponsive:
            return String(localized: "自定义源脚本无响应，已停用至下次启动")
        case .coolingDown(let reason):
            return reason
        }
    }
}

enum CustomSourceLimits {
    /// Largest script accepted for import.
    static let maxScriptBytes = 5 * 1_048_576
}

extension String {
    var customSourceContentHash: String {
        SHA256.hash(data: Data(utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
