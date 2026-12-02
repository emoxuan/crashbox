import Charts
import SwiftUI

/// 时间范围筛选
enum TimeRange: String, CaseIterable, Identifiable {
    case today = "今天"
    case week = "7 天"
    case month = "30 天"
    case all = "全部"

    var id: String { rawValue }

    /// 起始时间；nil 表示不限
    var start: Date? {
        let cal = Calendar.current
        let now = Date()
        switch self {
        case .today:
            return cal.startOfDay(for: now)
        case .week:
            return cal.date(byAdding: .day, value: -7, to: now)
        case .month:
            return cal.date(byAdding: .day, value: -30, to: now)
        case .all:
            return nil
        }
    }

    func contains(_ date: Date) -> Bool {
        guard let s = start else { return true }
        return date >= s
    }
}

/// 统计：按应用分组 + 时间筛选 + 崩溃趋势
struct StatsView: View {
    @Environment(\.dismiss) private var dismiss

    let entries: [CrashEntry]

    @State private var range: TimeRange = .week

    // MARK: - 派生数据

    private var scoped: [CrashEntry] {
        entries.filter { range.contains($0.date) }
    }

    /// 按应用聚合，次数多的在前
    private var byApp: [AppStat] {
        var map: [String: [CrashEntry]] = [:]
        for e in scoped {
            let key = e.appName.isEmpty ? e.name : e.appName
            map[key, default: []].append(e)
        }

        return map.map { name, list in
            // 最常见的异常类型
            let typeCount = Dictionary(grouping: list) { $0.exceptionType }
                .mapValues { $0.count }
            let topType = typeCount.max { $0.value < $1.value }?.key ?? ""

            return AppStat(
                name: name,
                count: list.count,
                latest: list.map { $0.date }.max() ?? Date(),
                topException: topType,
                bundleID: list.first?.bundleID ?? "",
                entries: list.sorted { $0.date > $1.date }
            )
        }.sorted { a, b in
            if a.count != b.count { return a.count > b.count }
            return a.latest > b.latest
        }
    }

    /// 按天统计，补齐没有崩溃的日子（否则折线会跳过空缺）
    private var daily: [DayPoint] {
        let cal = Calendar.current

        guard !scoped.isEmpty else { return [] }

        let dates = scoped.map { cal.startOfDay(for: $0.date) }
        guard let minDay = dates.min(), let maxDay = dates.max() else { return [] }

        var counts: [Date: Int] = [:]
        for d in dates { counts[d, default: 0] += 1 }

        var out: [DayPoint] = []
        var day = minDay
        // 最多画 90 天，避免全部范围时点太多
        var guardCount = 0
        while day <= maxDay && guardCount < 90 {
            out.append(DayPoint(day: day, count: counts[day] ?? 0))
            guard let next = cal.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
            guardCount += 1
        }
        return out
    }

    private var totalCount: Int { scoped.count }
    private var appCount: Int { Set(scoped.map { $0.appName }).count }

    // MARK: - 视图

    var body: some View {
        NavigationStack {
            Group {
                if entries.isEmpty {
                    noData("还没有崩溃日志")
                } else if scoped.isEmpty {
                    noData("这个时间段内没有崩溃")
                } else {
                    content
                }
            }
            .navigationTitle("统计")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // 时间范围
                Picker("范围", selection: $range) {
                    ForEach(TimeRange.allCases) { r in
                        Text(r.rawValue).tag(r)
                    }
                }
                .pickerStyle(.segmented)

                // 概览
                HStack(spacing: 10) {
                    metric("\(totalCount)", "次崩溃")
                    metric("\(appCount)", "个应用")
                    metric(worstApp, "最多")
                }

                // 趋势
                if daily.count >= 2 {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("每天崩溃次数")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)

                        Chart(daily) { p in
                            BarMark(
                                x: .value("日期", p.day, unit: .day),
                                y: .value("次数", p.count)
                            )
                            .foregroundStyle(Color.accentColor.gradient)
                            .cornerRadius(2)
                        }
                        .chartYAxis {
                            AxisMarks(position: .leading) { v in
                                AxisGridLine()
                                AxisValueLabel()
                            }
                        }
                        .chartXAxis {
                            AxisMarks(values: .automatic(desiredCount: 4)) { v in
                                AxisGridLine()
                                AxisValueLabel(format: .dateTime.month().day())
                            }
                        }
                        .frame(height: 150)
                    }
                    .padding(12)
                    .background(Color(.secondarySystemBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                }

                // 按应用
                VStack(alignment: .leading, spacing: 8) {
                    Text("按应用")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    ForEach(byApp) { stat in
                        NavigationLink {
                            AppCrashesView(stat: stat)
                        } label: {
                            appRow(stat)
                        }
                        .buttonStyle(.plain)

                        if stat.id != byApp.last?.id {
                            Divider()
                        }
                    }
                }
                .padding(12)
                .background(Color(.secondarySystemBackground))
                .clipShape(RoundedRectangle(cornerRadius: 10))

                Text("统计只包含系统日志目录里的文件。导入的外部日志不计入。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding(16)
        }
    }

    private var worstApp: String {
        guard let top = byApp.first else { return "—" }
        return shortName(top.name)
    }

    private func metric(_ value: String, _ label: String) -> some View {
        VStack(spacing: 3) {
            Text(value)
                .font(.title3.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(Color(.secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private func appRow(_ s: AppStat) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(s.name)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                Spacer()
                Text("\(s.count)")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.red)
            }

            HStack(spacing: 6) {
                if !s.topException.isEmpty {
                    Text(s.topException)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Text("最近 " + StatsFormat.short.string(from: s.latest))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .contentShape(Rectangle())
    }

    private func noData(_ text: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "chart.bar")
                .font(.system(size: 38))
                .foregroundStyle(.secondary)
            Text(text)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func shortName(_ s: String) -> String {
        s.count > 8 ? String(s.prefix(8)) + "…" : s
    }
}

// MARK: - 数据类型

struct AppStat: Identifiable {
    let name: String
    let count: Int
    let latest: Date
    let topException: String
    let bundleID: String
    let entries: [CrashEntry]

    var id: String { name }
}

struct DayPoint: Identifiable {
    let day: Date
    let count: Int
    var id: Date { day }
}

/// 某个应用的全部崩溃
struct AppCrashesView: View {
    let stat: AppStat

    var body: some View {
        List {
            Section {
                LabeledContent("崩溃次数", value: "\(stat.count)")
                if !stat.bundleID.isEmpty {
                    LabeledContent("Bundle ID", value: stat.bundleID)
                }
                if !stat.topException.isEmpty {
                    LabeledContent("最常见异常", value: stat.topException)
                }
            }

            Section("记录") {
                ForEach(stat.entries, id: \.path) { e in
                    NavigationLink {
                        DetailView(entry: e)
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(StatsFormat.full.string(from: e.date))
                                .font(.subheadline)
                            HStack(spacing: 6) {
                                Text(e.exceptionType)
                                    .font(.caption2)
                                    .foregroundStyle(.red)
                                Text(e.signal)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle(stat.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// 共享的日期 formatter
///
/// 不能在 View 里每行 new 一个 DateFormatter ——
/// 创建开销极大，列表一长（几百行）配合 SwiftUI 的反复 body 求值
/// 会把 CPU 和内存打满。iPad 上实测会 EXC_BAD_ACCESS。
enum StatsFormat {
    static let short: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm"
        return f
    }()

    static let full: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm:ss"
        return f
    }()
}
