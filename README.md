# CrashBox

查看并导出 iOS 系统崩溃日志。**任意 App 的都能看**，不只是某一个。

用 TrollStore 安装，不需要越狱。

---

## 为什么需要它

iOS 系统一直在偷偷记录 App 崩溃，日志就在：

```
/var/mobile/Library/Logs/CrashReporter/
```

但有两个问题：

| 问题 | 说明 |
| --- | --- |
| **看不到** | 普通 App 受沙盒限制，读不到那个目录 |
| **导不出** | 系统「设置 → 分析与改进 → 分析数据」能看，但一条一条点着分享很麻烦 |

CrashBox 就是解决这两点：**一次列出全部，随时导出。**

---

## 怎么用

### 1. 装

**必须用 TrollStore 安装。** 普通签名（AltStore、企业证书）装不了，因为它需要

```xml
<key>com.apple.private.security.no-sandbox</key>
<true/>
```

这个 entitlement 只有 TrollStore 能给。

### 2. 打开

进去就是列表，按时间倒序：

```
┌────────────────────────────────┐
│ 崩溃日志              🔄  🩺   │
├────────────────────────────────┤
│ [全部] [微信] [LocationSimu…]  │
├────────────────────────────────┤
│ 微信  v8.0.47          1.2 MB  │
│ EXC_BAD_ACCESS  SIGSEGV        │
│ 12-01 00:08:54                 │
│   -[SomeClass doSomething]     │
├────────────────────────────────┤
│ LocationSimulation  v1.3.7     │
│ EXC_BAD_ACCESS  SIGSEGV        │
│ 11-30 23:04:33                 │
│   class_copyMethodList         │
└────────────────────────────────┘
```

每条显示四个关键信息：

| 信息 | 用途 |
| --- | --- |
| **应用名 + 版本** | 一眼知道是哪个 App |
| **异常类型** | `EXC_BAD_ACCESS`、`EXC_CRASH` 等 |
| **信号** | `SIGSEGV`、`SIGABRT` 等 |
| **崩溃首帧** | 最有用的一行，通常直接指向出错的函数 |

### 3. 筛选

顶部有应用名胶囊，点一下只看那个 App 的。

还能搜索：应用名、文件名、异常类型、信号。

### 4. 导出

**左滑某一条**：

```
┌──────────────────────────────┐
│  [导出]  [删除]              │
└──────────────────────────────┘
```

点「导出」弹系统分享面板：微信、文件、邮件、隔空投送都行。

**原始的 `.ips` 文件会原样发出**，对方拿到可以直接用 Xcode 符号化解析。

也可以点进详情页，看完整内容后再右上角导出。

---

## 环境检查

左上角 🩺 图标，会检查：

```
崩溃日志目录     可读 ✅
/var/mobile      可读 ✅
```

**两项都必须是「可读」。** 如果显示 ❌，说明沙盒没关掉 —— 确认是用 TrollStore 装的。

还会列出所有扫描过的路径及存在性，方便判断是权限问题还是真没日志。

---

## 技术细节

### 扫描的目录

```
/var/mobile/Library/Logs/CrashReporter/
├── *.ips                        ← 应用崩溃
└── DiagnosticLogs/
    ├── *.ips                    ← 系统诊断
    └── symptoms/                ← 症状日志
```

`.ips` 是老 `.crash` 的新格式：第一行是 JSON 元数据，后面是正文 JSON。

CrashBox 读前 64KB 就能解析出元数据，不用加载整个文件。

### entitlements

```xml
<key>com.apple.private.security.no-sandbox</key>
<true/>
<key>platform-application</key>
<true/>
<key>com.apple.private.security.storage.AppDataContainers</key>
<true/>
```

三个都有用：

- 第一个关沙盒，才能读系统目录
- 第二个是 TrollStore 官方 README 要求的配套权限
- 第三个保证关沙盒后还能访问自己的数据容器

依据是 TrollStore README 的 [Unsandboxing](https://github.com/opa334/TrollStore#unsandboxing) 章节。

### 构建

推到 `main` 自动编译，产物发到 Releases。

关键一步是编译后用 `ldid -S` 把 entitlements 写进二进制 —— `CODE_SIGNING_ALLOWED=NO` 会丢掉它们。

---

## 已知限制

| 限制 | 说明 |
| --- | --- |
| 只能看本机的 | 崩溃日志不会同步到 iCloud |
| 只读系统留存的 | 系统会滚动清理旧日志，一般保留最近若干天 |
| 没有符号化 | 只显示二进制里的符号名，不还原成源码行号 |
| 不能实时监听 | 这是日志查看器，不是崩溃捕获器 |

**符号化**需要对应版本的 dSYM，iOS 上没有。但崩溃首帧的符号名通常够定位问题了。

---

## 许可

个人使用。
