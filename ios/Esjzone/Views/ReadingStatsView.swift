import SwiftUI
import Charts

struct DailyReading: Identifiable {
    let id: String
    let date: Date
    let label: String
    let minutes: Double
}

struct ReadingStatsView: View {
    @Environment(AppStore.self) private var store
    private static let monthDayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "M/d"
        return formatter
    }()

    private var daily: [DailyReading] {
        let calendar = Calendar.current
        let formatter = Self.monthDayFormatter
        var result: [DailyReading] = []
        for offset in stride(from: 6, through: 0, by: -1) {
            let date = calendar.date(byAdding: .day, value: -offset, to: Date()) ?? Date()
            let key = AppStore.dayFormatter.string(from: date)
            let seconds = store.readingStats[key] ?? 0
            result.append(DailyReading(
                id: key,
                date: date,
                label: formatter.string(from: date),
                minutes: seconds / 60.0
            ))
        }
        return result
    }

    private var topBooks: [LocalReadingRecord] {
        store.localHistory
            .filter { $0.duration > 0 }
            .sorted { $0.duration > $1.duration }
            .prefix(5)
            .map { $0 }
    }

    private var averageMinutes: Double {
        let week = daily.map { $0.minutes }
        let total = week.reduce(0, +)
        return total / Double(max(week.count, 1))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                summaryGrid
                chartCard
                topBooksCard
            }
            .padding(16)
            .padding(.bottom, 20)
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle("阅读统计")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var summaryGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
            statCard(icon: "clock.fill", title: "总阅读时长", value: formattedDuration(store.totalReadingSeconds))
            statCard(icon: "calendar", title: "阅读天数", value: "\(store.readingDays) 天")
            statCard(icon: "book.fill", title: "阅读过的作品", value: "\(store.localHistory.count) 本")
            statCard(icon: "flame.fill", title: "近七日日均", value: "\(Int(averageMinutes)) 分钟")
        }
    }

    private func statCard(icon: String, title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.caption)
                    .foregroundStyle(store.palette.accent)
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text(value)
                .font(.title3.weight(.bold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var chartCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("最近 7 天阅读时长（分钟）")
                .font(.headline)
            if daily.allSatisfy({ $0.minutes <= 0 }) {
                Text("还没有阅读时长记录，去读一章吧")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 30)
            } else {
                Chart(daily) { item in
                    BarMark(
                        x: .value("日期", item.label),
                        y: .value("分钟", max(item.minutes, 0))
                    )
                    .foregroundStyle(store.palette.accent.gradient)
                    .cornerRadius(6)
                }
                .chartYAxis {
                    AxisMarks(position: .leading)
                }
                .frame(height: 180)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var topBooksCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("阅读时长排行")
                .font(.headline)
            if topBooks.isEmpty {
                Text("暂无数据")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 20)
            } else {
                VStack(spacing: 12) {
                    ForEach(topBooks) { record in
                        HStack(spacing: 12) {
                            CoverImage(url: record.coverUrl, width: 40, height: 56, cornerRadius: 7)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(record.novelName)
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(1)
                                Text(record.chapterName)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            Text(formattedDuration(record.duration))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}
