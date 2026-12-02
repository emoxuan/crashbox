import SwiftUI

@main
struct CrashBoxApp: App {
    @Environment(\.scenePhase) private var scenePhase

    init() {
        // 必须在界面出现之前装好信号处理器，否则早期崩溃抓不到
        SelfCrash.shared.install()

        // 前后台切换也记进抓包日志 —— 崩溃常常发生在
        // 「切后台再回来」之后，光看 selfcrash 看不出这个边界
        AppLog.i(AppLog.Cat.life, "App 进程启动")
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .onAppear {
                    SelfCrash.shared.breadcrumb("界面就绪")
                    AppLog.i(AppLog.Cat.ui, "界面就绪")
                }
        }
        .onChange(of: scenePhase) { phase in
            switch phase {
            case .background:
                SelfCrash.shared.breadcrumb("进入后台")
                AppLog.i(AppLog.Cat.life, "进入后台")
            case .active:
                SelfCrash.shared.breadcrumb("回到前台")
                AppLog.i(AppLog.Cat.life, "回到前台")
            case .inactive:
                AppLog.d(AppLog.Cat.life, "进入非活跃")
            @unknown default:
                break
            }
        }
    }
}
