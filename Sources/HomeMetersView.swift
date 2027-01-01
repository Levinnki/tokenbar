import SwiftUI

struct HomeMetersView: View {
    @ObservedObject var model: Dashboard
    let data: Readout
    let p: Palette
    let history: Bool

    private var groups: [HomeMeterGroup] {
        let services = model.services
        let configured = Set(services.map(\.id).filter(model.catalog.configured))
        return HomeMeters.groups(services: services, details: model.details,
                                 configured: configured, codex: data.codex,
                                 weekly: model.weekly, usingCachedAGY: model.usingCachedAGY)
    }

    var body: some View {
        let now = Date()
        let rows = groups
        let subscriptions = rows.filter { $0.billing == .subscription }
        let gateways = rows.filter { $0.billing == .tokens }
        let lineCount = (subscriptions.isEmpty ? 0 : 1) +
            subscriptions.reduce(0) { $0 + max(1, $1.quotas.count) } +
            gateways.reduce(0) { $0 + 1 + ($1.balance == nil ? 0 : 1) + max(1, $1.models.count) }
        return GeometryReader { box in
            let more = CGFloat(lineCount * 19 + gateways.count * 4) > box.size.height
            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 7) {
                    if rows.isEmpty {
                        Text("暂无订阅额度或按 token 计费来源").font(mono(11)).foregroundStyle(p.soft)
                    }
                    if !subscriptions.isEmpty {
                        VStack(alignment: .leading, spacing: 3) {
                            title("//", history ? "当前订阅剩余" : "订阅剩余", "距重置 / 本地时间", more)
                                .help("订阅显示当前账户快照，不随历史日期变化")
                            ForEach(subscriptions) { group in
                                subscriptionContent(group, at: now)
                            }
                        }
                    }
                    ForEach(gateways) { group in
                        tokensContent(group, scrollHint: more && subscriptions.isEmpty && gateways.first?.id == group.id)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.trailing, more ? 5 : 0)
            }
        }
    }

    private func title(_ symbol: String, _ name: String, _ detail: String, _ more: Bool) -> some View {
        HStack(spacing: 6) {
            Text(symbol).font(mono(11, .bold)).foregroundStyle(p.soft).fixedSize()
            Text(name).font(mono(11.5, .bold)).lineLimit(1).truncationMode(.middle)
            if more { Text("↕").foregroundStyle(p.soft).font(mono(11, .bold)).fixedSize().help("上下滚动查看更多额度") }
            Rectangle().fill(p.line).frame(minWidth: 8).frame(height: 1)
            Text(detail).font(mono(10.5, .medium)).foregroundStyle(p.soft)
                .lineLimit(1).layoutPriority(1)
        }.frame(height: 17)
    }

    private func subscriptionContent(_ group: HomeMeterGroup, at now: Date) -> some View {
        HStack(alignment: .top, spacing: 4) {
            HStack(spacing: 3) {
                Text(group.service.name).font(mono(11, .semibold))
                    .lineLimit(1).truncationMode(.middle).minimumScaleFactor(0.8)
                if group.usingCachedAGY && !group.quotas.isEmpty && (!model.agySignedOut || model.localOnly) {
                    Text("缓存").font(mono(9)).foregroundStyle(p.soft).fixedSize()
                }
            }
            .frame(width: 74, height: 16, alignment: .leading)
            .help(group.service.name + " · " + group.service.id.keyLabel)
            if group.service.id == .agy && model.agySignedOut && !model.localOnly {
                Button("[ 登录 Google 查看额度 › ]") { model.showAccountSetup?() }
                    .buttonStyle(.plain).font(mono(11)).foregroundStyle(p.soft)
                    .frame(maxWidth: .infinity, minHeight: 16, alignment: .leading)
            } else if let placeholder = group.subscriptionPlaceholder {
                Text(placeholder).font(mono(11)).foregroundStyle(p.soft)
                    .frame(maxWidth: .infinity, minHeight: 16, alignment: .leading)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(group.quotas.indices, id: \.self) { index in
                        let quota = group.quotas[index]
                        quotaRow(quota, name: quotaName(quota, in: group), at: now)
                    }
                }
            }
        }
    }

    private func quotaName(_ quota: Quota, in group: HomeMeterGroup) -> String {
        guard group.service.id == .agy else { return quota.windowTitle }
        let family = quota.name.replacingOccurrences(of: "AGY · ", with: "")
            .replacingOccurrences(of: " / ", with: "/")
        return family + " · " + (quota.windowMinutes == 300 ? "5h" : "周")
    }

    private func quotaRow(_ q: Quota, name: String, at now: Date) -> some View {
        let remaining = q.remainingForMeter(at: now)
        let current = remaining != nil
        let stale = q.stale(at: now)
        let label = name + (current && stale ? " · 旧" : "")
        let countdown = current ? (q.countdown(at: now) ?? "—") : "已过期"
        let reset = q.reset.map { Format.date($0, "M/d HH:mm") } ?? "—"
        let snapshot = Format.date(q.checked, "M/d HH:mm")
        return HStack(spacing: 5) {
            Text(label).font(mono(10.8, .medium)).lineLimit(1).minimumScaleFactor(0.76)
                .truncationMode(.middle).frame(width: 82, alignment: .leading)
            if let remaining { meterBar(remaining) } else { Spacer(minLength: 0) }
            Text(remaining.map(meterPercent) ?? "—")
                .font(mono(12, .bold)).frame(width: 33, alignment: .trailing).lineLimit(1).minimumScaleFactor(0.75)
            Text(countdown).font(mono(10.5))
                .foregroundStyle(current ? p.ink : p.soft)
                .lineLimit(1).minimumScaleFactor(0.75)
                .frame(width: 49, alignment: .trailing)
            Text(reset).font(mono(10.5)).foregroundStyle(p.soft)
                .lineLimit(1).minimumScaleFactor(0.75)
                .frame(width: 71, alignment: .trailing)
        }
        .frame(height: 16)
        .help(q.name + " · " + q.windowTitle + " · 快照 " + snapshot
              + (stale ? " · 旧快照" : "") + (current ? "" : " · 已过期"))
    }

    private func tokensContent(_ group: HomeMeterGroup, scrollHint: Bool) -> some View {
        let month = history ? "当月" : "本月"
        let service = group.service
        let detail = group.balance.map { month + "预估剩余 " + Format.token($0.tokensLeft) + " tokens" }
            ?? (group.models.isEmpty ? month + " tokens" : month + " tokens · 未设置月预算")
        return VStack(alignment: .leading, spacing: 3) {
            title(service.id.symbol, service.name, detail, scrollHint)
                .help(service.name + " · " + service.id.keyLabel + " · 按 token 计费")
            if let balance = group.balance, let plan = service.plan, let fraction = group.remainingFraction {
                balanceView(balance, plan: plan, fraction: fraction)
            }
            if group.models.isEmpty {
                Text(group.detail == nil ? "暂无数据" : month + "暂无用量")
                    .font(mono(11)).foregroundStyle(p.soft).frame(height: 16)
            }
            ForEach(group.models) { row in
                modelRow(row)
            }
        }
    }

    private func balanceView(_ balance: MonthBalance, plan: ServicePlan, fraction: Double) -> some View {
        HStack(spacing: 5) {
            Text("¥\(plan.price.formatted()) / 亿 tokens")
                .font(mono(10.5)).foregroundStyle(p.soft)
                .frame(width: 160, alignment: .leading)
            meterBar(fraction)
            Text(meterPercent(fraction)).font(mono(11, .bold)).frame(width: 33, alignment: .trailing).lineLimit(1).minimumScaleFactor(0.75)
            let spent = Text("已用 " + shortCost(balance.spent)).foregroundColor(p.soft)
            let left = Text("余 " + shortCost(balance.left)).fontWeight(.semibold)
            Text("\(spent)  \(left)").font(mono(10.5)).lineLimit(1).minimumScaleFactor(0.65)
                .frame(width: 125, alignment: .trailing)
        }
        .frame(height: 16).lineLimit(1).minimumScaleFactor(0.7)
        .help("自然月预算 \(Format.money(plan.monthly)) · 单价 ¥\(plan.price.formatted()) / 亿 tokens · 剩余 \(balance.tokensLeft.formatted()) tokens · 余 \(Format.money(balance.left)) · 已用 \(Format.money(balance.spent))")
    }

    private func modelRow(_ row: HomeMeterModelRow) -> some View {
        let name = row.modelID ?? "未知模型"
        let title = (row.estimated ? "≈ " : "") + name
        return HStack(spacing: 5) {
            Text(title).font(mono(10.8, .medium)).lineLimit(1).truncationMode(.middle)
                .frame(width: 160, alignment: .leading)
            meterBar(row.share, height: 6)
            Text(meterPercent(row.share)).font(mono(10.5, .medium)).frame(width: 33, alignment: .trailing).lineLimit(1).minimumScaleFactor(0.75)
            HStack(spacing: 3) {
                Text("用量占比").font(mono(10.5)).foregroundStyle(p.soft)
                Spacer(minLength: 0)
                Text(Format.token(row.tokens)).font(mono(11, .semibold))
            }.frame(width: 125)
        }
        .frame(height: 16)
        .help(name + (row.estimated ? " · 含估算值" : "") + " · " +
              (history ? "当月" : "本月") + " \(row.tokens.formatted()) tokens · 用量占比 " +
              Format.percent(row.share))
    }

    private func shortCost(_ value: Double) -> String {
        if value >= 1e12 { return String(format: "¥%.1e", value) }
        if value >= 1e8 { return String(format: "¥%.2f亿", value / 1e8) }
        if value >= 1e4 { return String(format: "¥%.2f万", value / 1e4) }
        return Format.money(value)
    }

    private func meterPercent(_ value: Double) -> String {
        value < 1 && value >= 0.995 ? ">99%" : Format.percent(value)
    }

    private func meterBar(_ value: Double, height: CGFloat = 9) -> some View {
        GeometryReader { area in
            let width = area.size.width
            let fraction = min(1, max(0, value))
            // Keep a visible sliver for very small balances and nearly full budgets.
            let fill = fraction == 0 || fraction == 1 ? width * fraction
                : max(0, min(width - 1, max(1, (width * fraction).rounded())))
            Rectangle().fill(p.bar).frame(width: fill)
        }
        .background(p.track)
        .frame(height: height)
        .accessibilityHidden(true)
    }
}
