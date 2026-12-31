import SwiftUI
import AppKit
import ServiceManagement

func mono(_ points: CGFloat, _ weight: Font.Weight = .regular) -> Font {
    .system(size: points, weight: weight, design: .monospaced)
}

struct Palette {
    var night: Bool
    // Share the same grayscale levels with the one-channel ASCII bitmap.
    var backgroundLevel: UInt8 { night ? 25 : 249 }
    var textLevel: UInt8 { night ? 232 : 28 }
    private func gray(_ level: UInt8) -> Color {
        Color(nsColor: NSColor(deviceWhite: CGFloat(level) / 255, alpha: 1))
    }
    var base: Color { gray(backgroundLevel) }
    var ink: Color { gray(textLevel) }
    var bar: Color { gray(night ? 207 : 48) }
    var track: Color { gray(night ? 57 : 224) }
    var soft: Color { ink.opacity(0.68) }
    var line: Color { ink.opacity(0.25) }
    var tint: Color { ink.opacity(0.055) }

}

private struct Key: View {
    var symbol: String
    var hint: String
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13, weight: .medium))
                .frame(width: 26, height: 25).contentShape(Rectangle())
        }.buttonStyle(.plain).help(hint).accessibilityLabel(hint)
    }
}

/// Keep the hit area fixed while the columns underneath the pointer move.
private struct ChartTrackpad: NSViewRepresentable {
    let model: Dashboard

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        context.coordinator.monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) {
            [weak view, weak model] event in
            guard let view, let window = view.window, event.window === window,
                  let model, model.panelOpened != nil, model.page == .usage,
                  view.bounds.width > 0, view.bounds.contains(view.convert(event.locationInWindow, from: nil)),
                  event.hasPreciseScrollingDeltas, !event.phase.contains(.cancelled),
                  abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY)
            else { return event }

            // AppKit already applies the user's natural scrolling preference.
            let width = view.bounds.width / 7
            model.chart.move(to: model.chart.offset + event.scrollingDeltaX / width)
            return nil
        }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}

    static func dismantleNSView(_ view: NSView, coordinator: Coordinator) {
        if let monitor = coordinator.monitor { NSEvent.removeMonitor(monitor) }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }
    final class Coordinator { var monitor: Any? }
}

private struct TodayButton: View {
    @ObservedObject var chart: ChartViewport
    let model: Dashboard
    let history: Bool

    var body: some View {
        if history || chart.offset > 0 {
            Button("今天") { model.selected = nil }.buttonStyle(.plain)
        }
    }
}

private struct UsageChart: View {
    @ObservedObject var chart: ChartViewport
    let model: Dashboard
    let selected: Date
    let p: Palette
    private var dragStart = State<CGFloat?>(initialValue: nil)

    // Keep partial bars visible but fade a date before its text would be cut in half.
    private func labelOpacity(_ day: DayPoint, fraction: CGFloat, column: CGFloat) -> Double {
        let visible: CGFloat
        if day.id == chart.strip.first?.id { visible = fraction }
        else if day.id == chart.strip.last?.id { visible = 1 - fraction }
        else { return 1 }
        let halfWidth: CGFloat = day.label.count > 2 ? 19 : 13
        return min(1, max(0, ((visible - 0.5) * column - halfWidth) / 6))
    }

    var body: some View {
        GeometryReader { area in
            let column = area.size.width / 7
            let fraction = chart.offset.truncatingRemainder(dividingBy: 1)
            let x = (fraction - 1) * column
            // Blend adjacent scales so crossing a tall bar never produces a sudden jump.
            let counts = chart.strip.map(\.count)
            let newer = Double(max(1, counts.dropFirst().max() ?? 0))
            let older = Double(max(1, counts.dropLast().max() ?? 0))
            let maximum = newer + fraction * (older - newer)
            HStack(spacing: 0) {
                ForEach(chart.strip) { day in
                    let active = day.id == selected
                    Button { model.selectDay(day.id) } label: {
                        VStack(spacing: 3) {
                            CharacterColumn(value: Double(day.count) / maximum,
                                            ink: active ? p.ink : p.soft, accent: p.ink)
                                .frame(height: 60)
                            Text(day.label).font(mono(10, active ? .bold : .regular))
                                .frame(width: day.label.count > 2 ? 38 : 26, height: 14)
                                .foregroundStyle(active ? p.base : p.soft)
                                .background(active ? p.ink : Color.clear)
                                .opacity(labelOpacity(day, fraction: fraction, column: column))
                        }
                        .padding(.horizontal, 3.5)
                        .frame(width: column)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).help(day.tooltip).accessibilityLabel(day.tooltip)
                    .accessibilityAddTraits(active ? .isSelected : [])
                    .accessibilityHidden(fraction == 0 && day.id == chart.strip.first?.id)
                }
            }
            .frame(width: 8 * column)
            .offset(x: x)
            .frame(width: area.size.width, alignment: .leading)
            .clipped()
            .contentShape(Rectangle())
            .highPriorityGesture(DragGesture(minimumDistance: 0)
                .onChanged { value in
                    guard column > 0, dragStart.wrappedValue != nil || abs(value.translation.width) >= 3 else { return }
                    let start = dragStart.wrappedValue ?? chart.offset
                    if dragStart.wrappedValue == nil { dragStart.wrappedValue = start }
                    chart.move(to: start + value.translation.width / column)
                }
                .onEnded { value in
                    defer { dragStart.wrappedValue = nil }
                    guard column > 0 else { return }
                    if dragStart.wrappedValue != nil || abs(value.translation.width) >= 3 {
                        chart.move(to: (dragStart.wrappedValue ?? chart.offset) + value.translation.width / column)
                    } else {
                        let index = Int(floor((value.location.x - x) / column))
                        if chart.strip.indices.contains(index) { model.selectDay(chart.strip[index].id) }
                    }
                })
            .background {
                if model.panelOpened != nil {
                    ChartTrackpad(model: model).allowsHitTesting(false)
                }
            }
        }.frame(height: 77)
    }
}

struct DashboardView: View {
    @ObservedObject var model: Dashboard
    @Environment(\.colorScheme) private var system
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var p: Palette {
        Palette(night: model.theme == .night || (model.theme == .system && system == .dark))
    }
    private var history: Bool { model.selected != nil }

    private var still: Bool { reduceMotion || model.localOnly }

    var body: some View {
        panel.background(p.base)
            .foregroundStyle(p.ink).font(mono(12))
            .tint(p.ink)
            .environment(\.colorScheme, p.night ? .dark : .light)
            .fixedSize()
    }

    private var panel: some View {
        VStack(spacing: 10) {
            top
            switch model.page {
            case .usage:
                if let data = model.visible {
                    let report = model.summary
                    hero(report,data)
                    counts
                    if showAGY || showCodex { limits(data) }
                    if let row = model.details.first(where: { $0.balance != nil }),
                       let plan = model.catalog[row.id].plan, let balance = row.balance {
                        budget(row.name, plan, balance)
                    }
                    Spacer(minLength: 0)
                    footer(data)
                } else {
                    Spacer()
                    Text("[ . . . ]  正在汇总本机用量").foregroundStyle(p.ink)
                    Spacer()
                }
            case .inbox: inbox
            case .preferences: preferences
            case .details: ModelPanel(model: model, p: p)
            case .services: ServicesPanel(model: model, p: p)
            case .txray: TxrayPanel(model: model, p: p)
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 14)
        .frame(width: 454, height: 632, alignment: .top)
    }

    private var pageTitle: String {
        switch model.page {
        case .usage: return "TOKENBAR"
        case .txray: return "Txray · 协议、配置与测试"
        case .preferences: return "设置"
        case .inbox: return "X 重置公告"
        case .details: return "模型明细"
        case .services: return "服务来源"
        }
    }

    private var top: some View {
        HStack(spacing: 4) {
            if model.page == .usage {
                TimelineView(.periodic(from: .now, by: still || model.panelOpened == nil ? 3600 : 0.75)) { context in
                    Text(logoFrame(Int(context.date.timeIntervalSince1970 / 0.75), reducedMotion: still))
                        .font(mono(15,.bold)).foregroundStyle(p.ink).accessibilityHidden(true)
                }
                Text("TOKENBAR").tracking(1.25).font(mono(15, .heavy))
            } else {
                Key(symbol:"chevron.left", hint:"返回用量") { model.page = .usage }
                Text(pageTitle)
                    .font(mono(14, .bold))
            }
            Spacer()
            if model.page == .usage {
                TodayButton(chart: model.chart, model: model, history: history).foregroundStyle(p.ink)
            }
            if model.page != .txray {
                Button { model.openTxray() } label: {
                    Text("Txray ›").font(mono(12, .bold)).padding(.horizontal, 9).frame(height: 23)
                        .background(p.tint).overlay(Rectangle().stroke(p.line))
                }.buttonStyle(.plain).help("查看 Txray 协议、配置与测试")
            }
            Key(symbol: model.theme.icon, hint: "\(model.theme.rawValue) · 切换至\(model.theme.next.rawValue)") {
                model.theme = model.theme.next
            }
            if model.page == .txray {
                Key(symbol: "arrow.clockwise", hint: "重新读取 Txray 配置和监听状态") { model.performTxray(.refresh) }
                    .disabled(model.proxyBusy)
            } else if model.loading || model.inFlight {
                ProgressView().controlSize(.small).frame(width: 26, height: 25).accessibilityLabel("正在刷新")
            } else {
                Key(symbol: "arrow.clockwise", hint: model.localOnly ? "刷新本机用量" : "刷新用量、额度和公告") { model.refresh(manual: true) }
            }
            if model.page != .preferences {
                Key(symbol: "slider.horizontal.3", hint: "设置") { model.page = .preferences }
            }
        }.frame(height: 24)
    }

    private func hero(_ report: Report, _ data: Readout) -> some View {
        VStack(spacing: 7) {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 1) {
                        Key(symbol: "chevron.left", hint: "前一天") { model.step(-1) }.padding(.leading,-7)
                        Text(Format.date(model.asOf, history ? "yyyy/MM/dd" : "MM/dd E")).font(mono(12, .medium))
                        Key(symbol: "chevron.right", hint: "后一天") { model.step(1) }.disabled(!history)
                    }.foregroundStyle(p.ink)
                    Text(model.hasUsage ? Format.token(report.total.day) : "—")
                        .font(mono(35,.heavy)).lineLimit(1).minimumScaleFactor(0.7)
                        .help("\(report.total.day.formatted()) tokens")
                    Text(history ? "当日合计 / TOKENS" : "今日合计 / TOKENS")
                        .font(mono(10,.semibold)).tracking(0.6).foregroundStyle(p.soft)
                    resetCard.padding(.top, 9)
                }.frame(width:162, alignment:.leading)
                Spacer(minLength: 0)
                FlockView(palette: p, opened:model.panelOpened,
                          motion: !still)
            }
            UsageChart(chart: model.chart, model: model,
                       selected: Calendar.current.startOfDay(for: model.asOf), p: p)
        }.padding(.vertical, 2)
    }

    private var resetCard: some View {
        let next = model.inbox.next
        let unread = model.inbox.unread
        let label = next.map { "\($0.product) 重置预告" } ?? "X 重置公告"
        return Button { model.openInbox() } label: {
            VStack(alignment:.leading, spacing:7) {
                HStack(spacing:5) {
                    Text(unread > 0 ? "[!]" : "[X]").font(mono(12,.bold))
                    Text(label).font(mono(12,.semibold))
                    Spacer(minLength:0)
                    Text(">").font(mono(12,.bold))
                }
                HStack(spacing:3) {
                    if let next {
                        Text(next.displayDay + " PT")
                        Spacer(minLength:0)
                        if unread > 0 { Text("\(unread) 条未读").fontWeight(.semibold) }
                    } else if model.localOnly {
                        Text("已暂停 · 查看缓存")
                    } else if model.analyzingLuna {
                        Text("Luna 正在分析…")
                    } else if model.lunaEnabled && !model.lunaReview.isEmpty {
                        Text("待核对 · \(model.lunaReview.count) 条")
                    } else {
                        Text(model.fetching ? "检查公告中…" : (model.feedFailed ? "同步失败 · 查看缓存" : "暂无新的重置预告"))
                    }
                }.font(mono(10.5)).opacity(unread > 0 ? 1 : 0.76)
            }
            .lineLimit(1).minimumScaleFactor(0.8)
            .foregroundStyle(p.ink)
            .padding(.horizontal,10).frame(maxWidth:.infinity).frame(height:58)
            .background(p.track)
            .contentShape(Rectangle())
        }.buttonStyle(.plain).help("查看公告和 X 原帖")
    }

    private var counts: some View {
        let rows = model.details
        return VStack(spacing: 6) {
            HStack(spacing: 0) {
                Button { model.openDetails() } label: {
                    Text(rows.count > 4 ? "模型明细 ›  ↕ \(rows.count)" : "模型明细 ›").font(mono(11,.bold))
                }.buttonStyle(.plain).help("查看各来源、模型的日 / 周 / 月用量")
                Spacer(minLength: 0)
                Text(history ? "当日" : "今日").frame(width: 90, alignment: .trailing)
                Text(history ? "当周" : "本周").frame(width: 90, alignment: .trailing)
                Text(history ? "当月" : "本月").frame(width: 90, alignment: .trailing)
            }.font(mono(11,.medium)).foregroundStyle(p.soft)
            if rows.isEmpty {
                Button("[ 管理来源 ]  暂无可用记录") { model.page = .services }
                    .buttonStyle(.plain).frame(height: 44)
            } else if rows.count > 4 {
                ScrollView { usageRows(rows) }.frame(height: 72)
            } else {
                usageRows(rows)
            }
        }
    }

    private func usageRows(_ rows: [ServiceUsage]) -> some View {
        VStack(spacing: rows.count > 3 ? 0 : 5) {
            ForEach(rows) { row in
                HStack(spacing: 0) {
                    Button { model.openDetails(row.id) } label: {
                        HStack(spacing: 6) {
                            Text(row.id.symbol).foregroundStyle(p.soft).font(mono(11,.semibold))
                            Text(row.name + (row.estimated ? " ≈" : "")).font(mono(12,.semibold))
                                .truncationMode(.middle).lineLimit(1)
                        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(.plain).help(row.id.keyLabel + " · 查看模型明细")
                    cell(row.counts.day)
                    cell(row.counts.week)
                    cell(row.counts.month)
                }.frame(height: 18)
            }
        }
    }

    private func cell(_ tokens: Int64) -> some View {
        Text(Format.token(tokens)).font(mono(12,.medium))
            .lineLimit(1).minimumScaleFactor(0.8).frame(width: 90, alignment: .trailing)
            .help("\(tokens.formatted()) tokens")
    }

    private func section(_ title: String, _ detail: String, mark: String = "//") -> some View {
        HStack(spacing: 6) {
            Text(mark).foregroundStyle(p.ink).font(mono(13,.bold))
            Text(title).font(mono(12, .bold))
            Rectangle().fill(p.line).frame(height: 1).padding(.horizontal, 3)
            Text(detail).foregroundStyle(p.soft).font(mono(10.5))
        }
    }

    private var showAGY: Bool {
        model.catalog.enabled(.agy) && (model.discovered.contains(.agy) || model.agyInstalled || !model.weekly.isEmpty)
    }

    private var showCodex: Bool {
        model.catalog.enabled(.codex) && (model.discovered.contains(.codex) || model.visible?.codex.isEmpty == false)
    }

    private func limits(_ data: Readout) -> some View {
        let now = Date()
        return VStack(spacing: 7) {
            section(history ? "当前账户剩余" : "账户剩余", "距重置  /  本地时间")
            if showAGY && model.weekly.isEmpty {
                quotaRow(nil, model.localOnly ? "AGY · 已暂停" : (!model.agyInstalled ? "AGY · 未安装" :
                              (model.checking ? "AGY · 查询中" : "AGY · 未获取")), at: now)
            } else if showAGY {
                ForEach(model.weekly.prefix(2), id: \.name) { item in
                    quotaRow(item, (model.usingCachedAGY ? "缓存 · " : "") + item.name, at: now)
                }
            }
            if showCodex && data.codex.isEmpty {
                quotaRow(nil, "Codex · 暂无快照", at: now)
            }
            ForEach(data.codex, id: \.name) { item in
                let old = item.current(at: now) && item.stale(at: now)
                quotaRow(item, "Codex · " + item.windowTitle + (old ? " · 旧" : ""), at: now)
            }
        }
    }

    private func balanceBar(_ value: Double) -> some View {
        GeometryReader { area in
            let width = area.size.width
            let fraction = min(1, max(0, value))
            // Keep a visible sliver for very small balances and nearly full budgets.
            let fill = fraction == 0 || fraction == 1 ? width * fraction
                : max(0, min(width - 1, max(1, (width * fraction).rounded())))
            Rectangle().fill(p.bar).frame(width: fill)
        }
        .background(p.track)
        .frame(height: 10)
        .accessibilityHidden(true)
    }

    private func quotaRow(_ q: Quota?, _ name: String, at now: Date) -> some View {
        let active = q?.current(at: now) == true ? q : nil
        return HStack(spacing: 5) {
            Text(name).font(mono(11.2,.medium)).lineLimit(1).minimumScaleFactor(0.76)
                .frame(width: 122, alignment: .leading).truncationMode(.middle)
            balanceBar(active?.remaining ?? 0)
            Text(active.map { Format.percent($0.remaining) } ?? "—").font(mono(12,.bold)).frame(width:37, alignment:.trailing)
            Text(active?.countdown(at: now) ?? "—").font(mono(11)).frame(width: 54, alignment: .trailing)
            Text(active?.reset.map { Format.date($0, "M/d HH:mm") } ?? (q != nil && active == nil ? "待更新" : "—"))
                .frame(width: 79, alignment: .trailing).font(mono(11)).foregroundStyle(p.soft)
        }.help(q.map { $0.name + " · 快照 " + Format.date($0.checked,"M/d HH:mm") } ?? "暂无额度快照")
    }

    private func budget(_ name: String, _ plan: ServicePlan, _ balance: MonthBalance) -> some View {
        VStack(spacing: 7) {
            section(name, "预估 · ¥\(plan.price.formatted()) / 亿 tokens", mark: "++").lineLimit(1)
            HStack(spacing: 6) {
                Text(history ? "当月剩余" : "本月剩余")
                Text(Format.token(balance.tokensLeft) + " tokens").font(mono(12,.bold))
                Spacer()
                Text("已用 " + Format.money(balance.spent)).foregroundStyle(p.soft).font(mono(11))
                Text("余 " + Format.money(balance.left)).fontWeight(.semibold)
            }.lineLimit(1).minimumScaleFactor(0.7)
            balanceBar(balance.left / plan.monthly)
        }.help("自然月预算 \(Format.money(plan.monthly))，约剩 \(balance.tokensLeft.formatted()) tokens")
    }

    private func footer(_ data: Readout) -> some View {
        HStack(spacing: 5) {
            if model.localOnly {
                Text("仅本机 · " + Format.date(data.updated, "HH:mm") + " 更新")
            } else if !model.failedSources.isEmpty {
                Text("刷新失败 · " + model.failedSources).lineLimit(1).help(model.failedSources)
                Spacer()
                Button(model.inFlight ? "正在重试…" : "[ 重试 ]") { model.reconnect() }
                    .buttonStyle(.plain).disabled(model.inFlight).foregroundStyle(p.ink)
            } else if model.connection.highest != 0 {
                Text("! 连接失败 \(model.connection.highest)/3 · \(model.inFlight ? "正在重试" : "等待重试")").foregroundStyle(p.ink)
            } else if !data.issues.isEmpty {
                Text(data.issues.joined(separator:"，")).lineLimit(1).foregroundStyle(p.ink)
            } else {
                Text("· " + Format.date(data.updated,"HH:mm") + " 更新")
            }
            Spacer()
            if model.failedSources.isEmpty { Text("含缓存 / 周一开始") }
        }.foregroundStyle(p.soft).font(mono(10.5)).padding(.top, 1)
            .help(data.issues.joined(separator: "，"))
    }

    private var lunaOptions: some View {
        VStack(alignment: .leading, spacing: 5) {
            option("GPT-6-Luna 识别重置公告", $model.lunaEnabled)
            Group {
                if model.lunaEnabled && model.localOnly {
                    Text("仅本机模式 · Luna 已暂停")
                } else if model.analyzingLuna {
                    Text("正在分析新帖子…")
                } else if let error = model.lunaError {
                    Text(error + "。已保留原帖，可手动刷新。")
                } else {
                    Text(model.lunaEnabled ? "仅明确、面向全体的额外重置才提醒。不确定的帖子留待核对。" :
                        "当前使用本地规则。开启后通过 Codex 分析候选公开帖子，消耗 Codex 额度。")
                }
            }.font(mono(11)).foregroundStyle(p.soft).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var reviewPosts: some View {
        Group {
            if model.lunaEnabled && !model.lunaReview.isEmpty {
                section("待核对 · 不提醒", "\(model.lunaReview.count) 条", mark: "[?]")
                ForEach(model.lunaReview, id: \.id) { post in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("@\(post.channel.handle) · " + Format.date(post.published,"M/d HH:mm"))
                            Spacer()
                            Link("X 原帖 ↗", destination: post.link)
                        }.font(mono(11))
                        Text(verbatim: String(post.text.prefix(360)) + (post.text.count > 360 ? "…" : ""))
                            .font(mono(12)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    }.padding(12).frame(maxWidth: .infinity, alignment: .leading).background(p.tint)
                }
            }
        }
    }

    private var inbox: some View {
        VStack(alignment: .leading, spacing: 14) {
            section("额外重置", "美国太平洋时间 · PT", mark:">>")
            lunaOptions
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if model.inbox.items.isEmpty && (!model.lunaEnabled || model.lunaReview.isEmpty) {
                        VStack(spacing: 14) {
                            Text("[ NO SIGNALS ]").font(mono(15,.bold)).tracking(1)
                            Text("暂无明确日期的额外重置公告")
                        }.frame(maxWidth: .infinity).padding(.vertical, 40)
                            .foregroundStyle(p.ink).background(p.tint, in: Rectangle())
                    }
                    ForEach(model.inbox.items) { item in
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text(item.product).font(mono(13,.bold))
                                Text(item.displayDay + " PT").font(mono(14,.bold)).foregroundStyle(p.ink)
                                Spacer()
                                Link("X 原帖 ↗", destination: item.post.link).foregroundStyle(p.ink)
                            }
                            if let day = Pacific.start(item.notice.day),
                               let end = Pacific.calendar.date(byAdding: .day, value: 1, to: day) {
                                Text("本地时间范围  " + Format.date(day,"M/d HH:mm") + " – " + Format.date(end,"M/d HH:mm"))
                                    .font(mono(10.5)).foregroundStyle(p.soft)
                            }
                            Text(verbatim: String(item.post.text.prefix(500)) + (item.post.text.count > 500 ? "…" : ""))
                                .font(mono(12)).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                            Text("@\(item.post.channel.handle) · 发布于 " + Format.date(item.post.published,"M/d HH:mm"))
                                .font(mono(10.5)).foregroundStyle(p.soft)
                        }.padding(13).frame(maxWidth:.infinity, alignment:.leading)
                            .background(p.tint, in: Rectangle())
                    }
                    reviewPosts
                    if let recent = model.inbox.recentAGY {
                        VStack(alignment: .leading, spacing: 9) {
                            HStack {
                                Text("AGY · 最近的即时刷新").font(mono(12,.bold))
                                Spacer()
                                Link("X 原帖 ↗", destination: recent.link).foregroundStyle(p.ink)
                            }
                            Text("本次公告为即时刷新，未指定下一次额外重置日期。").font(mono(11)).foregroundStyle(p.soft)
                                .fixedSize(horizontal:false,vertical:true)
                            Text("@\(recent.channel.handle) · 发布于 " + Format.date(recent.published,"M/d HH:mm"))
                                .font(mono(10.5)).foregroundStyle(p.soft)
                        }.padding(13).frame(maxWidth:.infinity, alignment:.leading)
                            .background(p.tint.opacity(0.65), in: Rectangle())
                    }
                }
            }
            section("监测来源", model.lastFeedSuccess.map { "上次成功 " + Format.date($0, "M/d HH:mm") } ?? "尚未同步")
            ForEach(Channel.allCases, id:\.rawValue) { source in
                HStack {
                    Text(source.provider == "codex" ? "GPT" : "AGY").foregroundStyle(p.soft)
                    Link("@\(source.handle) ↗", destination:source.profile).foregroundStyle(p.ink)
                    Spacer()
                    if model.localOnly {
                        Text("暂停").foregroundStyle(p.soft)
                    } else if let failures = model.connection.attempts[source.name] {
                        Text("重试 \(failures)/3").foregroundStyle(p.ink)
                    } else {
                        Text(source.name).foregroundStyle(p.soft)
                    }
                }
            }
            Text(model.localOnly ? "仅本机模式下只显示已缓存的公告。打开原帖会在浏览器中访问 X。" :
                 "每 5 分钟检查公开 RSS 镜像，可能延迟或漏报。日期按发帖时的太平洋时间推算，实际生效以原帖和账户为准。常规周重置独立显示。")
                .foregroundStyle(p.soft).font(mono(11)).fixedSize(horizontal:false,vertical:true)
        }
    }

    private func option(_ title: String, _ enabled: Binding<Bool>) -> some View {
        Button {
            enabled.wrappedValue.toggle()
        } label: {
            HStack {
                Text(title)
                Spacer()
                Text(enabled.wrappedValue ? "[ x ] 开" : "[   ] 关").font(mono(12,.semibold))
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(title)
         .accessibilityValue(enabled.wrappedValue ? "开" : "关")
    }

    private var preferences: some View {
        VStack(alignment: .leading, spacing: 10) {
            displayOptions
            reminderOptions
            section("服务来源", "PROVIDERS", mark:"++")
            HStack {
                Button("[ 管理来源与月预算 › ]") { model.page = .services }
                Spacer()
                Button("[ 模型明细 › ]") { model.openDetails() }
            }.buttonStyle(.plain)
            Text("自动发现 Codex、Claude Code、AGY 和 OpenCode 中的模型，可添加自定义网关。")
                .foregroundStyle(p.soft).fixedSize(horizontal: false, vertical: true)
            section("统计与提醒", "INFO")
            Text("本机用量每分钟更新，含缓存。双指滑动或拖动柱状图，单击选日期。联网时每 15 分钟查询 AGY 额度，每 5 分钟检查 X 公告。").foregroundStyle(p.soft)
            Spacer(minLength:0)
            HStack {
                Button("[ 退出 TokenBar ]") { NSApp.terminate(nil) }.buttonStyle(.plain)
                Spacer()
                Button {
                    model.page = .usage
                } label: {
                    Text("[ 完成 ]").font(mono(12,.bold))
                        .padding(.horizontal,12).padding(.vertical,7)
                        .foregroundStyle(p.base).background(p.ink)
                }.buttonStyle(.plain)
            }
        }.controlSize(.small)
        .onAppear {
            model.service = SMAppService.mainApp.status
        }
    }

    private var reminderOptions: some View {
        Group {
            section("Codex 重置提醒", "本机通知")
            HStack {
                Text("所有有效额度均剩余")
                Spacer()
                Picker("各有效窗口剩余比例", selection: Binding(get: { model.reminderMinimum },
                                                          set: { model.setReminderMinimum($0) })) {
                    Text("关闭").tag(-1)
                    Text("不限").tag(0)
                    ForEach(1...10, id: \.self) { n in Text("至少 \(n * 10)%").tag(n * 10) }
                }.labelsHidden().frame(width: 112)
            }
            Text(model.reminderMessage.isEmpty ? "周额度提前 24、6、1 小时提醒，5 小时额度提前 1 小时。仅本机模式下也可用。" : model.reminderMessage)
                .foregroundStyle(p.soft).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var displayOptions: some View {
        Group {
            section("外观", "DISPLAY", mark:"::")
            Picker("外观", selection: $model.theme) {
                ForEach(Dashboard.Theme.allCases, id:\.self) { theme in Text(theme.rawValue).tag(theme) }
            }.labelsHidden().pickerStyle(.segmented)
            option("仅本机模式（暂停 AGY 查询、公告和动画）", $model.localOnly)
            option("菜单栏显示今日用量", $model.showTotal)
            option("菜单栏显示 Codex 剩余额度", $model.showCodex)
            option("登录 Mac 时自动启动", Binding(get: { model.service == .enabled || model.service == .requiresApproval },
                set: { model.launchAtLogin($0) }))
            if model.service == .requiresApproval {
                Button("打开系统设置，允许登录项") { SMAppService.openSystemSettingsLoginItems() }
            }
            if !model.warning.isEmpty { Text(model.warning).foregroundStyle(p.ink) }
        }
    }
}
