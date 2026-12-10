#if os(iOS) && DEBUG
import UIKit

/// Development-only: `KUMONE_DEBUG_SETTINGS=<command>` in the launch
/// environment opens a settings/login/updater state for screenshots
/// (`xcrun simctl launch` with `SIMCTL_CHILD_KUMONE_DEBUG_SETTINGS=…`):
/// `settings[:<offset>]`, `row:<row id>`, `storage`, `source`, `sourcelog`,
/// `editor`, `livetabs:on|off`, `login:qr|sms|cookie`, `updater:available|downloading|ready|handedOff|failed|upToDate|checking`.
@MainActor
enum SettingsDebugHooks {
    private static var didRun = false

    static func run(from root: UIViewController) {
        guard !didRun, let command = ProcessInfo.processInfo.environment["KUMONE_DEBUG_SETTINGS"] else { return }
        didRun = true
        let parts = command.split(separator: ":", maxSplits: 1).map(String.init)
        let argument = parts.count > 1 ? parts[1] : ""
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            switch parts[0] {
            case "settings": openSettings(root) { list in scroll(list, to: CGFloat(Double(argument) ?? 0)) }
            case "row": openSettings(root) { list in scroll(list, toRow: argument) }
            case "storage":
                openSettings(root) { list in
                    list.navigationController?.pushViewController(StorageSpaceViewController {}, animated: false)
                }
            case "source", "sourcelog":
                let id = CustomSourceStore.shared.items.first?.id ?? (try? CustomSourceStore.shared.importScript(sampleScript))?.id
                openSettings(root) { list in
                    guard let id else { return }
                    list.navigationController?.pushViewController(CustomSourceDetailController(sourceID: id), animated: false)
                    if parts[0] == "sourcelog" {
                        Task {
                            _ = await CustomSourceStore.shared.verify(id: id)
                            list.navigationController?.pushViewController(CustomSourceLogController(sourceID: id), animated: false)
                        }
                    }
                }
            case "livetabs":
                // Flip the tab switches while the shell is up (#110): 推荐
                // selected, then 漫游 and 搜索 go away live.
                let on = argument == "on"
                SettingsManager.shared.showFMTab = on
                SettingsManager.shared.showSearchTab = on
            case "editor":
                openSettings(root) { list in
                    list.navigationController?.pushViewController(CustomSourceScriptEditorController(), animated: false)
                }
            case "login":
                AppRouter.shared.openLogin()
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                    guard let login = root.topmostPresented as? LoginViewController else { return }
                    login.debugSelectMode(argument)
                }
            case "updater":
                let release = ReleaseChecker.Release(version: "9.9.9", url: ReleaseChecker.releasesPage, ipaURL: nil)
                let updater = IOSUpdater.shared
                switch argument {
                case "downloading": updater.phase = .downloading(0.42)
                case "ready": updater.phase = .readyToInstall(URL(fileURLWithPath: "/tmp/Kumone.ipa"))
                case "handedOff": updater.phase = .handedOff
                case "failed": updater.phase = .failed("无法唤起 TrollStore，请改用「下载 IPA」手动侧载")
                case "upToDate": updater.phase = .upToDate
                case "checking": updater.phase = .checking
                default: updater.phase = .available(release)
                }
                updater.showSheet = true
            default: break
            }
        }
    }

    private static func openSettings(_ root: UIViewController, then: @escaping (SettingsViewController) -> Void) {
        AppRouter.shared.presentSettings()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            guard let sheet = root.topmostPresented as? SettingsSheetController,
                  let list = sheet.viewControllers.first as? SettingsViewController else { return }
            then(list)
        }
    }

    private static func scroll(_ list: SettingsListController, to offset: CGFloat) {
        guard offset > 0 else { return }
        let view = list.collectionView!
        view.layoutIfNeeded()
        let maxY = max(view.contentSize.height - view.bounds.height + view.adjustedContentInset.bottom, 0)
        view.setContentOffset(CGPoint(x: 0, y: min(offset, maxY) - view.adjustedContentInset.top), animated: false)
    }

    private static func scroll(_ list: SettingsListController, toRow id: String) {
        list.debugScroll(toRow: id)
    }

    private static let sampleScript = """
    /**
     * @name 示例音源
     * @description 用于截图的测试脚本
     * @version 1.2.0
     * @author Kumone
     * @homepage https://example.com
     */
    console.log('hello from the sample source')
    console.warn('this script registers no sources')
    """
}

extension SettingsListController {
    func debugScroll(toRow id: String) {
        guard let indexPath = debugIndexPath(for: id) else { return }
        collectionView.scrollToItem(at: indexPath, at: .top, animated: false)
    }
}

extension LoginViewController {
    func debugSelectMode(_ name: String) {
        let modes: [String: LoginModel.Mode] = ["qr": .qr, "sms": .sms, "cookie": .cookie]
        guard let mode = modes[name] else { return }
        debugSetMode(mode)
    }
}
#endif
