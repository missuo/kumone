#if os(macOS)
import AppKit
import UniformTypeIdentifiers

/// Exports downloaded songs (#256): one song through a save panel, several
/// into a folder the user picks. Names that are taken get a number.
@MainActor
enum DownloadExportPresenter {
    static func present(_ items: [DownloadExport.Item]) {
        if items.count == 1, let item = items.first {
            let panel = NSSavePanel()
            panel.nameFieldStringValue = item.url.lastPathComponent
            if let type = UTType(filenameExtension: item.url.pathExtension) { panel.allowedContentTypes = [type] }
            panel.canCreateDirectories = true
            panel.begin { response in
                defer { DownloadExport.cleanUp(items) }
                guard response == .OK, let target = panel.url else { return }
                do {
                    if FileManager.default.fileExists(atPath: target.path) {
                        try FileManager.default.removeItem(at: target)
                    }
                    try FileManager.default.copyItem(at: item.url, to: target)
                    ToastCenter.shared.show(String(localized: "已导出 1 首歌曲"))
                } catch {
                    ToastCenter.shared.show(error.localizedDescription)
                }
            }
            return
        }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = String(localized: "导出")
        panel.message = String(localized: "选择存放 \(items.count) 首歌曲的文件夹")
        panel.begin { response in
            defer { DownloadExport.cleanUp(items) }
            guard response == .OK, let folder = panel.url else { return }
            var exported = 0
            for item in items {
                let target = freeURL(in: folder, for: item.url)
                if (try? FileManager.default.copyItem(at: item.url, to: target)) != nil { exported += 1 }
            }
            ToastCenter.shared.show(String(localized: "已导出 \(exported) 首歌曲"))
            NSWorkspace.shared.activateFileViewerSelecting([folder])
        }
    }

    private static func freeURL(in folder: URL, for file: URL) -> URL {
        let base = file.deletingPathExtension().lastPathComponent
        let ext = file.pathExtension
        var candidate = folder.appendingPathComponent(file.lastPathComponent)
        var number = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent("\(base) \(number)").appendingPathExtension(ext)
            number += 1
        }
        return candidate
    }
}
#endif
