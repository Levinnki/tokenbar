import SwiftUI
import AppKit
import ServiceManagement

private func mono(_ points: CGFloat, _ weight: Font.Weight = .regular) -> Font {
    .system(size: points, weight: weight, design: .monospaced)
}

private struct Palette {
    var night: Bool
    var base: Color { night ? .black : .white }
    var ink: Color { night ? .white : .black }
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

struct DashboardView: View {
    @ObservedObject var model: Dashboard
    @Environment(\.colorScheme) private var system
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var p: Palette {
        Palette(night: model.theme == .night || (model.theme == .system && system == .dark))
    }
    private var history: Bool { model.selected != nil }

    var body: some View {
        ZStack {
            if model.offline {
                // Filter the whole underlying panel in a single pass. Redact
                // text as well, so no stale amounts leak on a filter fallback.
                Canvas { context, size in
                    guard let layer = context.resolveSymbol(id: 0) else { return }
                    context.addFilter(.blur(radius: 8))
                    context.draw(layer, at: CGPoint(x:size.width/2, y:size.height/2))
                } symbols: {
                    panel.disabled(true).redacted(reason:.placeholder).tag(0)
                }
                .frame(width:454, height:632).opacity(0.65)
                .allowsHitTesting(false).accessibilityHidden(true)
                errorPanel
            } else {
                panel
            }
        }.background(p.base)
            .foregroundStyle(p.ink).font(mono(12))
            .tint(p.ink)
            .environment(\.colorScheme, p.night ? .dark : .light)
            .fixedSize()
    }

    private var panel: some View {
        VStack(spacing: 12) {
            top
            switch model.page {
            case .usage:
                if let data = model.readout {
                    let report = model.report(at: model.asOf)
                    hero(report,data)
                    counts(report,data)
                    limits(data)
                    budget(report,data)
                    Spacer(minLength: 0)
                    footer(data)
                } else {
                    Spacer()
                    Text("[ . . . ]  正在汇总本机用量").foregroundStyle(p.ink)
                    Spacer()
                }
            case .inbox: inbox
            case .preferences: preferences
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 14)
        .frame(width: 454, height: 632, alignment: .top)
    }

    private var top: some View {
        HStack(spacing: 4) {
            if model.page == .usage {
                TimelineView(.periodic(from: .now, by: reduceMotion || model.panelOpened == nil || model.offline ? 3600 : 0.75)) { context in
                    Text(logoFrame(Int(context.date.timeIntervalSince1970 / 0.75), reducedMotion: reduceMotion))
                        .font(mono(15,.bold)).foregroundStyle(p.ink).accessibilityHidden(true)
                }
                Text("TOKENBAR").tracking(1.25).font(mono(15, .heavy))
            } else {
                Key(symbol:"chevron.left", hint:"返回用量") { model.page = .usage }
                Text(model.page == .preferences ? "设置" : "X 重置公告").font(mono(14, .bold))
            }
            Spacer()
            if history && model.page == .usage {
                Button("今天") { model.selected = nil }.buttonStyle(.plain).foregroundStyle(p.ink)
            }
            Key(symbol: model.theme.icon, hint: "\(model.theme.rawValue) · 切换至\(model.theme.next.rawValue)") {
                model.theme = model.theme.next
            }
            if model.loading || model.inFlight {
                ProgressView().controlSize(.small).frame(width: 26, height: 25).accessibilityLabel("正在刷新")
            } else {
                Key(symbol: "arrow.clockwise", hint: "刷新用量、额度和公告") { model.refresh(manual: true) }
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
                    Text(data.missing.count == 3 ? "—" : Format.token(report.total.day))
                        .font(mono(35,.heavy)).lineLimit(1).minimumScaleFactor(0.7)
                        .help("\(report.total.day.formatted()) tokens")
                    Text(history ? "当日合计 / TOKENS" : "今日合计 / TOKENS")
                        .font(mono(10,.semibold)).tracking(0.6).foregroundStyle(p.soft)
                    resetCard.padding(.top, 9)
                }.frame(width:162, alignment:.leading)
                Spacer(minLength: 0)
                FlockView(ink:p.ink, opened:model.panelOpened,
                          motion:!reduceMotion && !model.offline)
            }
            let days = model.days
            let maxValue = Double(max(1, days.map(\.count).max() ?? 0))
            HStack(spacing: 7) {
                ForEach(days) { d in
                    let last = d.id == days.last?.id
                    let tooltip = "\(Format.date(d.id,"M月d日")) · \(d.count.formatted()) tokens"
                    Button {
                        model.selected = Calendar.current.isDateInToday(d.id) ? nil : d.id
                    } label: {
                        VStack(spacing: 3) {
                            CharacterMeter(value: Double(d.count) / maxValue, columns: 14, rows: 12,
                                           vertical:true, ink:last ? p.ink : p.soft,
                                           accent:p.ink).frame(height: 60)
                            Text(Format.date(d.id,"dd")).font(mono(10,last ? .bold : .regular))
                                .foregroundStyle(last ? p.ink : p.soft)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).help(tooltip).accessibilityLabel(tooltip)
                }
            }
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
                    } else {
                        Text(model.lastFeedSuccess == nil ? "检查公告中…" : "暂无新的重置预告")
                    }
                }.font(mono(10.5)).opacity(unread > 0 ? 1 : 0.76)
            }
            .lineLimit(1).minimumScaleFactor(0.8)
            .foregroundStyle(unread > 0 ? p.base : p.ink)
            .padding(.horizontal,10).frame(maxWidth:.infinity).frame(height:58)
            .background(unread > 0 ? p.ink : p.tint)
            .overlay(Rectangle().stroke(p.line,lineWidth:1))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).help("查看公告和 X 原帖")
    }

    private func counts(_ report: Report, _ data: Readout) -> some View {
        Grid(horizontalSpacing: 0, verticalSpacing: 8) {
            GridRow {
                Text(history ? "截至所选日" : "来源").gridColumnAlignment(.leading)
                Text(history ? "当日" : "今日")
                Text(history ? "当周" : "本周")
                Text(history ? "当月" : "本月")
            }.font(mono(11,.medium)).foregroundStyle(p.soft)
            ForEach(Source.allCases, id: \.self) { source in
                let c = report.counts(source)
                let absent = data.missing.contains(source)
                GridRow {
                    HStack(spacing: 7) {
                        Text(source == .agy ? "[/]" : source == .codex ? "[#]" : "[+]")
                            .foregroundStyle(p.soft).font(mono(11,.semibold))
                        Text(source == .agy ? "AGY ≈" : source.title).font(mono(12,.semibold))
                    }.frame(width: 130, alignment: .leading)
                    cell(c.day, absent).gridColumnAlignment(.trailing)
                    cell(c.week, absent).gridColumnAlignment(.trailing)
                    cell(c.month, absent).gridColumnAlignment(.trailing)
                }
            }
        }
    }

    private func cell(_ tokens: Int64, _ absent: Bool) -> some View {
        Text(absent ? "—" : Format.token(tokens)).font(mono(12,.medium))
            .lineLimit(1).minimumScaleFactor(0.8).frame(width: 96, alignment: .trailing)
            .help(absent ? "本机记录不可用" : "\(tokens.formatted()) tokens")
    }

    private func section(_ title: String, _ detail: String, mark: String = "//") -> some View {
        HStack(spacing: 6) {
            Text(mark).foregroundStyle(p.ink).font(mono(13,.bold))
            Text(title).font(mono(12, .bold))
            Rectangle().fill(p.line).frame(height: 1).padding(.horizontal, 3)
            Text(detail).foregroundStyle(p.soft).font(mono(10.5))
        }
    }

    private func limits(_ data: Readout) -> some View {
        VStack(spacing: 9) {
            section(history ? "当前周额度剩余" : "周额度剩余", "常规重置 · 本地时间")
            if model.weekly.isEmpty {
                quotaRow(nil, model.checking ? "AGY · 查询中" : "AGY · 未获取")
            } else {
                ForEach(model.weekly.prefix(2), id: \.name) { item in quotaRow(item, item.name) }
            }
            quotaRow(data.codex, "GPT · Codex", source: .codex)
        }
    }

    private func quotaRow(_ q: Quota?, _ name: String, source: Source = .agy) -> some View {
        let now = q?.current(at: Date()) == true ? q : nil
        return HStack(spacing: 5) {
            Text(name).font(mono(11.2,.medium)).lineLimit(1).minimumScaleFactor(0.76)
                .frame(width: 130, alignment: .leading)
            CharacterMeter(value: now?.remaining ?? 0, columns: 40, source:source, ink:p.ink, accent:p.ink)
                .frame(height: 13)
            Text(now.map { Format.percent($0.remaining) } ?? "—").font(mono(12,.bold)).frame(width:37, alignment:.trailing)
            Text(now?.reset.map { Format.date($0, "M/d HH:mm") } ?? (q != nil && now == nil ? "待更新" : "—"))
                .frame(width: 79, alignment: .trailing).font(mono(11)).foregroundStyle(p.soft)
        }.help(q.map { "上次读取 " + Format.date($0.checked,"M/d HH:mm") } ?? "暂无周额度")
    }

    private func budget(_ r: Report, _ data: Readout) -> some View {
        VStack(spacing: 9) {
            section("火山网关", "预估 · ¥\(model.price.formatted()) / 亿 tokens", mark: "++")
            if data.missing.contains(.volcano) {
                Text("OpenCode 数据不可用").foregroundStyle(p.soft)
            } else {
                monthlyBalance(r)
            }
        }
    }

    private func monthlyBalance(_ r: Report) -> some View {
        VStack(spacing: 5) {
            HStack(spacing: 6) {
                Text(history ? "当月剩余" : "本月剩余")
                Text(Format.token(r.monthTokensLeft) + " tokens").font(mono(12,.bold))
                Spacer()
                Text("已用 " + Format.money(r.monthSpent)).foregroundStyle(p.soft).font(mono(11))
                Text("余 " + Format.money(r.monthLeft)).fontWeight(.semibold)
            }.lineLimit(1).minimumScaleFactor(0.7)
            CharacterMeter(value: r.monthBudget > 0 ? r.monthLeft / r.monthBudget : 0, columns: 108,
                           source:.volcano, ink:p.ink, accent:p.ink).frame(height: 12)
        }.help("自然月预算 \(Format.money(r.monthBudget))，约剩 \(r.monthTokensLeft.formatted()) tokens")
    }

    private func footer(_ data: Readout) -> some View {
        HStack(spacing: 5) {
            if model.connection.highest != 0 {
                Text("! 连接失败 \(model.connection.highest)/3 · \(model.inFlight ? "正在重试" : "等待重试")").foregroundStyle(p.ink)
            } else if !data.issues.isEmpty {
                Text(data.issues.joined(separator:"，")).lineLimit(1).foregroundStyle(p.ink)
            } else {
                Text("· " + Format.date(data.updated,"HH:mm") + " 更新")
            }
            Spacer()
            Text("含缓存 / 周一开始")
        }.foregroundStyle(p.soft).font(mono(10.5)).padding(.top, 1)
    }

    private var inbox: some View {
        VStack(alignment: .leading, spacing: 14) {
            section("额外重置", "美国太平洋时间 · PT", mark:">>")
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if model.inbox.items.isEmpty {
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
                    if let failures = model.connection.attempts[source.name] {
                        Text("重试 \(failures)/3").foregroundStyle(p.ink)
                    } else {
                        Text(source.name).foregroundStyle(p.soft)
                    }
                }
            }
            Text("每 5 分钟检查公开 RSS 镜像，可能延迟或漏报。日期按发帖时的太平洋时间推算，实际生效以原帖和账户为准。常规周重置独立显示。")
                .foregroundStyle(p.soft).font(mono(11)).fixedSize(horizontal:false,vertical:true)
        }
    }

    private var values: (Double, Double)? {
        guard let a = Double(model.monthly), let b = Double(model.perYi),
              (0.01...100_000_000).contains(a), (0.01...100_000_000).contains(b) else { return nil }
        return (a, b)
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
        VStack(alignment: .leading, spacing: 13) {
            section("外观", "DISPLAY", mark:"::")
            Picker("外观", selection: $model.theme) {
                ForEach(Dashboard.Theme.allCases, id:\.self) { theme in Text(theme.rawValue).tag(theme) }
            }.labelsHidden().pickerStyle(.segmented)
            option("菜单栏显示今日用量", $model.showTotal)
            option("登录 Mac 时自动启动", Binding(get: { model.service == .enabled || model.service == .requiresApproval },
                set: { model.launchAtLogin($0) }))
            if model.service == .requiresApproval {
                Button("打开系统设置，允许登录项") { SMAppService.openSystemSettingsLoginItems() }
            }
            if !model.warning.isEmpty { Text(model.warning).foregroundStyle(p.ink) }
            section("火山网关", "BUDGET", mark:"++")
            HStack {
                Text("每月预算（元）")
                Spacer()
                TextField("3000", text:$model.monthly).frame(width: 112).multilineTextAlignment(.trailing)
            }
            HStack {
                Text("每亿 token 单价（元）")
                Spacer()
                TextField("15", text:$model.perYi).frame(width: 112).multilineTextAlignment(.trailing)
            }
            if let (amount, rate) = values {
                Text("每月约 \(Format.token(Int64(amount * 100_000_000 / rate))) tokens。每月 1 日按本地时间重置余额。")
                    .foregroundStyle(p.soft)
            } else { Text("请输入 0.01 到 1 亿之间的数字。").foregroundStyle(p.ink) }
            section("统计与提醒", "INFO")
            Text("本机用量每分钟更新，含缓存。点日期或柱形回看历史，悬停查看精确数值。AGY 统计终端及 T3，会话缺计数时按回复长度估算。GPT 统计本机 Codex。火山只计 OpenCode 的 volcengine。")
            Text("AGY 每 15 分钟查询一次账户额度，GPT 取最新本地记录。X 预告每 5 分钟检查一次。出现 [!] 时点开公告查看，额外重置不会改动常规重置日期。")
            Spacer(minLength:0)
            HStack {
                Button("[ 退出 TokenBar ]") { NSApp.terminate(nil) }.buttonStyle(.plain)
                Spacer()
                Button {
                    guard let (amount, rate) = values else { return }
                    UserDefaults.standard.set(amount, forKey: "budget")
                    UserDefaults.standard.set(rate, forKey: "price")
                    model.budget = amount
                    model.price = rate
                    model.page = .usage
                } label: {
                    Text("[ 保存并返回 ]").font(mono(12,.bold))
                        .padding(.horizontal,12).padding(.vertical,7)
                        .foregroundStyle(p.base).background(p.ink)
                }.buttonStyle(.plain).disabled(values == nil).opacity(values == nil ? 0.4 : 1)
            }
        }.controlSize(.small)
        .onAppear {
            model.monthly = String(format: "%g", model.budget)
            model.perYi = String(format: "%g", model.price)
            model.service = SMAppService.mainApp.status
        }
    }

    private var errorPanel: some View {
        VStack(spacing: 15) {
            Text("[ ERR // OFFLINE ]").font(mono(15,.bold)).tracking(1).foregroundStyle(p.ink)
            Text("网络连接失败").font(mono(18,.heavy))
            Text("\(model.connection.blocked.joined(separator:"、")) 连续 3 次刷新失败。\n请检查网络或稍后重试。")
                .foregroundStyle(p.soft).multilineTextAlignment(.center).fixedSize(horizontal:false,vertical:true)
            Button { model.reconnect() } label: {
                Text(model.inFlight ? "正在连接…" : "[ 重新连接 ]").font(mono(13,.bold))
                    .frame(maxWidth:.infinity).padding(.vertical,10).foregroundStyle(p.base)
                    .background(p.ink, in: Rectangle())
            }.buttonStyle(.plain).disabled(model.inFlight)
            HStack {
                Text("每分钟自动重试").foregroundStyle(p.soft)
                Spacer()
                Button("[ 退出 ]") { NSApp.terminate(nil) }.buttonStyle(.plain)
            }.font(mono(11))
        }.padding(22).frame(width: 292).background(p.base, in: Rectangle())
            .overlay(Rectangle().stroke(p.line, lineWidth:1))
            .shadow(color:.black.opacity(0.09), radius:14, y:5)
    }
}
