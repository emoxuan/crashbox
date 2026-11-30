import SwiftUI

@main
struct CrashBoxApp: App {
    @Environment(\.scenePhase) private var scenePhase

    init() {
        // 必须在界面出现之前装好信号处理器，否则早期崩溃抓不到
        SelfCrash.shared.install()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .onAppear {
                    SelfCrash.shared.breadcrumb("界面就绪")
                }
        }
        .onChange(of: scenePhase) { phase in
            switch phase {
            case .background:
                SelfCrash.shared.breadcrumb("进入后台")
            case .active:
                SelfCrash.shared.breadcrumb("回到前台")
            case .inactive:
                break
            @unknown default:
                break
            }
        }
    }
}
