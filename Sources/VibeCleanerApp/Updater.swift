import Combine
import Sparkle
import SwiftUI

/// 全局唯一的 Sparkle 更新器,「⋯ → 检查更新…」驱动它。
///
/// feed 地址和 EdDSA 公钥来自 Info.plist(SUFeedURL / SUPublicEDKey),
/// 由 scripts/package.sh 组包时写入——所以只有打包出来的 .app 才能真正
/// 检查更新;swift run 的裸二进制没有 Info.plist,DEBUG 下也根本不启动。
@MainActor
final class Updater: ObservableObject {
    static let shared = Updater()

    private let controller: SPUStandardUpdaterController

    /// 检查进行中时 Sparkle 不接受新的检查请求,菜单项据此置灰。
    @Published private(set) var canCheckForUpdates = false

    private init() {
        // DEBUG 不启动:启动会排定后台检查、还可能弹「要不要自动检查」的
        // 授权框,开发期间纯属噪音。发布版正常启动。
        #if DEBUG
        let startImmediately = false
        #else
        let startImmediately = true
        #endif
        controller = SPUStandardUpdaterController(
            startingUpdater: startImmediately,
            updaterDelegate: nil,
            userDriverDelegate: nil
        )
        controller.updater.publisher(for: \.canCheckForUpdates)
            .assign(to: &$canCheckForUpdates)

        // 启动器只「排定」周期检查(默认约一天一次),普通重启并不会立刻查。
        // 想要「打开就知道有没有新版」得在启动后紧跟一次静默后台检查;
        // Sparkle 要求这个强制检查必须紧跟启动调用,晚了会干扰它的调度器。
        if startImmediately && controller.updater.automaticallyChecksForUpdates {
            controller.updater.checkForUpdatesInBackground()
        }
    }

    /// 用户主动检查:走 Sparkle 自带的进度窗口与提示。
    func checkForUpdates() {
        controller.checkForUpdates(nil)
    }
}
