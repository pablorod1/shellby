import SwiftUI
import ShellbyCore

/// Pie de la sidebar: límites del plan (oficiales) y consumo estimado.
struct UsageCard: View {
    let usage: UsageModel
    @State private var expanded = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { ctx in
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Image(systemName: "sparkle").font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Color(red: 0.85, green: 0.47, blue: 0.34))
                    Text("Claude").font(.system(size: 11, weight: .semibold))
                    Spacer()
                    if let rl = usage.rateLimits {
                        Text(updatedLabel(rl.updatedAt, now: ctx.date))
                            .font(.system(size: 9.5)).foregroundStyle(.tertiary)
                    }
                    Button { expanded.toggle() } label: {
                        Image(systemName: expanded ? "chevron.down" : "chevron.up").font(.system(size: 9, weight: .semibold))
                    }
                    .buttonStyle(.plain).foregroundStyle(.tertiary)
                }

                if let rl = usage.rateLimits, rl.fiveHour != nil || rl.sevenDay != nil {
                    if let w = rl.fiveHour { LimitRow(label: "5 h", window: w, now: ctx.date, resetStyle: .countdown) }
                    if let w = rl.sevenDay { LimitRow(label: "Sem", window: w, now: ctx.date, resetStyle: .weekday) }
                } else {
                    Text("Abre Claude Code en Shellby para ver los límites del plan.")
                        .font(.system(size: 10.5)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Hoy").font(.system(size: 9.5, weight: .medium)).foregroundStyle(.tertiary)
                        Text(money(usage.today.costUSD)).font(.system(size: 13, weight: .semibold, design: .rounded))
                            .help("Estimación a precio de API (no es lo que pagas con el plan)")
                        Text(tokens(usage.today.totalTokens) + " tok").font(.system(size: 9.5)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    WeekBars(days: usage.summary.lastDays(7))
                }

                if expanded { Breakdown(usage: usage) }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
    }
}

private enum ResetStyle { case countdown, weekday }

private struct LimitRow: View {
    let label: String
    let window: RateLimitSnapshot.Window
    let now: Date
    let resetStyle: ResetStyle

    var pct: Double { window.usedPercentage ?? 0 }

    var color: Color { pct >= 80 ? .red : pct >= 50 ? .orange : .green }

    var resetText: String? {
        guard let d = window.resetDate, d > now else { return nil }
        switch resetStyle {
        case .countdown: return StatusLine.countdown(to: d, now: now)
        case .weekday:
            let f = DateFormatter()
            f.locale = Locale(identifier: "es_ES")
            f.dateFormat = "EEE HH:mm"
            return f.string(from: d)
        }
    }

    var body: some View {
        HStack(spacing: 7) {
            Text(label).font(.system(size: 10.5, weight: .medium)).foregroundStyle(.secondary).frame(width: 26, alignment: .leading)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.08))
                    Capsule().fill(color.gradient).frame(width: max(3, geo.size.width * min(pct, 100) / 100))
                }
            }
            .frame(height: 5)
            Text("\(Int(pct.rounded()))%").font(.system(size: 10.5, weight: .semibold, design: .rounded)).monospacedDigit()
                .frame(width: 32, alignment: .trailing)
            if let r = resetText {
                Text("↻ " + r).font(.system(size: 9.5)).foregroundStyle(.tertiary).frame(width: 58, alignment: .trailing)
            }
        }
        .help("Ventana de \(label == "5 h" ? "5 horas" : "7 días"): \(Int(pct))% usado")
    }
}

private struct WeekBars: View {
    let days: [(String, TokenUsage)]

    var body: some View {
        let maxCost = max(days.map(\.1.costUSD).max() ?? 0, 0.01)
        HStack(alignment: .bottom, spacing: 3) {
            ForEach(Array(days.enumerated()), id: \.offset) { i, d in
                let isToday = i == days.count - 1
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(isToday ? Color(red: 0.85, green: 0.47, blue: 0.34) : Color.primary.opacity(0.22))
                    .frame(width: 7, height: max(2, 28 * d.1.costUSD / maxCost))
                    .help("\(d.0): \(money(d.1.costUSD)) · \(tokens(d.1.totalTokens)) tok")
            }
        }
        .frame(height: 28, alignment: .bottom)
    }
}

private struct Breakdown: View {
    let usage: UsageModel

    var body: some View {
        let today = UsageScanner.dayKey(Date())
        let models = (usage.summary.byDayModel[today] ?? [:]).sorted { $0.value.costUSD > $1.value.costUSD }
        let projects = usage.summary.todayByCwd.sorted { $0.value.costUSD > $1.value.costUSD }.prefix(5)
        VStack(alignment: .leading, spacing: 4) {
            Divider().opacity(0.5)
            Text("7 días: \(money(usage.week.costUSD)) · \(tokens(usage.week.totalTokens)) tok")
                .font(.system(size: 10.5)).foregroundStyle(.secondary)
            if !models.isEmpty {
                SectionLabel("Hoy por modelo")
                ForEach(models, id: \.key) { m in
                    KV(Pricing.displayName(m.key), money(m.value.costUSD))
                }
            }
            if !projects.isEmpty {
                SectionLabel("Hoy por proyecto")
                ForEach(Array(projects), id: \.key) { p in
                    KV((p.key as NSString).lastPathComponent, money(p.value.costUSD))
                }
            }
        }
    }
}

private struct SectionLabel: View {
    let t: String
    init(_ t: String) { self.t = t }
    var body: some View {
        Text(t).font(.system(size: 9.5, weight: .semibold)).foregroundStyle(.tertiary).padding(.top, 3)
    }
}

private struct KV: View {
    let k: String, v: String
    init(_ k: String, _ v: String) { self.k = k; self.v = v }
    var body: some View {
        HStack {
            Text(k).lineLimit(1)
            Spacer()
            Text(v).monospacedDigit()
        }
        .font(.system(size: 10.5))
    }
}

func updatedLabel(_ ts: Double, now: Date) -> String {
    let s = Int(now.timeIntervalSince1970 - ts)
    if s < 60 { return "ahora" }
    if s < 3600 { return "hace \(s / 60) min" }
    if s < 86400 { return "hace \(s / 3600) h" }
    return "hace \(s / 86400) d"
}

func money(_ v: Double) -> String {
    v >= 100 ? String(format: "$%.0f", v) : String(format: "$%.2f", v)
}

func tokens(_ n: Int) -> String {
    switch n {
    case 1_000_000_000...: return String(format: "%.1fB", Double(n) / 1e9)
    case 1_000_000...: return String(format: "%.1fM", Double(n) / 1e6)
    case 1_000...: return String(format: "%.0fk", Double(n) / 1e3)
    default: return "\(n)"
    }
}
