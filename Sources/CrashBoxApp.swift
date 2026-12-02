import SwiftUI

@main
struct CrashBoxApp: App {
    @Environment(\.scenePhase) private var scenePhase

    /// 是不是在跑单元测试
    ///
    /// 单元测试会把 App 当 TEST_HOST 启动一遍（为了链接 @testable 符号），
    /// 于是 init() 也会执行。而这里装的是**信号处理器**，
    /// 在测试进程里装会出事：
    ///
    ///     Test crashed with signal segv while preparing to run tests
    ///
    /// 具体原因是 KSCrash 的 Mach 异常端口 / 信号栈在模拟器的测试
    /// 宿主进程里初始化失败，直接把 xctest 的 bootstrap 打断。
    ///
    /// XCTest 会在环境里放 XCTestConfigurationFilePath，
    /// 用它判断最可靠。
    static var isRunningTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || ProcessInfo.processInfo.environment["XCTestBundlePath"] != nil
    }

    init() {
        // 测试进程里什么都不装，只保证符号能链接上
        guard !Self.isRunningTests else { return }

        // 必须在界面出现之前装好信号处理器，否则早期崩溃抓不到
        SelfCrash.shared.install()

        // KSCrash 在 SelfCrash 之后装：SelfCrash 负责面包屑，
        // KSCrash 负责完整报告（栈、寄存器、故障地址）
        CrashReporter.install()

        // 前后台切换也记进抓包日志 —— 崩溃常常发生在
        // 「切后台再回来」之后，光看 selfcrash 看不出这个边界
        AppLog.i(AppLog.Cat.life, "App 进程启动")
        if CrashReporter.crashedLastLaunch {
            AppLog.e(AppLog.Cat.life,
                     "KSCrash: 上次崩溃，现有 \(CrashReporter.reportCount) 份报告")
        }
        let term = CrashReporter.previousTermination
        if term != "正常退出" && term != "未知" {
            AppLog.w(AppLog.Cat.life, "KSCrash: 上次终止原因 = \(term)")
        }
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .onAppear {
                    guard !Self.isRunningTests else { return }
                    SelfCrash.shared.breadcrumb("界面就绪")
                    AppLog.i(AppLog.Cat.ui, "界面就绪")
                }
        }
        .onChange(of: scenePhase) { phase in
            guard !Self.isRunningTests else { return }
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
