import SwiftUI

// Use the property wrapper on the Command Line Tools SDK as well.
private typealias ServiceState<Value> = SwiftUI.State<Value>

private struct UsageLine: View {
    let title: String
    var counts: Counts?
    var history = false
    var bold = false

    var body: some View {
        HStack(spacing: 0) {
            Text(title).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
            if let counts {
                amount(counts.day)
                amount(counts.week)
                amount(counts.month)
            } else {
                Text(history ? "当日" : "今日").frame(width: 78, alignment: .trailing)
                Text(history ? "当周" : "本周").frame(width: 78, alignment: .trailing)
                Text(history ? "当月" : "本月").frame(width: 78, alignment: .trailing)
            }
        }
        .lineLimit(1).font(mono(11.5, bold ? .bold : .medium))
    }

    private func amount(_ value: Int64) -> some View {
        Text(Format.token(value)).minimumScaleFactor(0.75).frame(width: 78, alignment: .trailing)
            .help("\(value.formatted()) tokens")
    }
}

struct ModelPanel: View {
    @ObservedObject var model: Dashboard
    let p: Palette

    @ServiceState private var byModel = false

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Button("[ ‹ ]") { model.step(-1) }.help("前一天")
                Text(Format.date(model.asOf, "yyyy/MM/dd E")).fontWeight(.bold)
                Button("[ › ]") { model.step(1) }.disabled(model.selected == nil).help("后一天")
                if model.selected != nil { Button("今天") { model.selected = nil } }
                Spacer()
                Button("管理来源 ›") { model.open(.services) }.fontWeight(.semibold)
            }.buttonStyle(.plain)
            Picker("分组", selection: $byModel) {
                Text("按服务来源").tag(false)
                Text("合并同名模型").tag(true)
            }.labelsHidden().pickerStyle(.segmented)
            UsageLine(title: byModel ? "模型 ID" : "服务 / 模型", history: model.selected != nil).foregroundStyle(p.soft)
            if byModel {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(ServiceUsage.modelTotals(model.details)) { item in
                            UsageLine(title: (item.estimated ? "≈ " : "") + item.name, counts: item.counts)
                                .help(item.name + " · 最近使用 " + Format.date(item.lastUsed, "MM/dd HH:mm:ss"))
                        }
                    }
                }
            } else {
                sourceList
            }
            UsageLine(title: "合计 / TOKENS", counts: model.summary.total, bold: true)
            Text(byModel ? "按模型 ID 完全匹配合计，跨来源合并。≈ 含估算值。" :
                 "按来源分组，同一来源内按最近使用排序。≈ 含估算值。")
                .font(mono(10.5)).foregroundStyle(p.soft)
        }
    }

    private var sourceList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    ForEach(model.details) { row in
                        VStack(alignment: .leading, spacing: 7) {
                            UsageLine(title: row.id.symbol + " " + row.name, counts: row.counts, bold: true)
                                .help(row.id.keyLabel)
                            Text(row.id.keyLabel).font(mono(10.5)).foregroundStyle(p.soft)
                                .lineLimit(1).truncationMode(.middle).help(row.id.keyLabel)
                            ForEach(row.models) { item in
                                UsageLine(title: (item.estimated ? "≈ " : "  ") + item.name, counts: item.counts)
                                    .help(item.name + " · 最近使用 " + Format.date(item.lastUsed, "MM/dd HH:mm:ss"))
                            }
                            if row.models.isEmpty {
                                Text("本周和本月暂无记录").font(mono(11)).foregroundStyle(p.soft)
                            }
                            if let balance = row.balance {
                                Text("月余 \(Format.token(balance.tokensLeft)) tokens  ·  已用 \(Format.money(balance.spent))  ·  余 \(Format.money(balance.left))")
                                    .font(mono(11)).foregroundStyle(p.soft).lineLimit(1).minimumScaleFactor(0.8)
                            }
                        }.padding(10).background(p.tint)
                    }
                    if model.details.isEmpty { Text("暂无用量，请检查来源开关及本机记录。").foregroundStyle(p.soft) }
                }.padding(.trailing, 3)
            }
            .onAppear {
                if let id = model.focusedService { proxy.scrollTo(id, anchor: .top) }
            }
        }
    }
}

struct ServicesPanel: View {
    @ObservedObject var model: Dashboard
    let p: Palette
    @ServiceState private var editing: UsageService?

    var body: some View {
        if let mode = model.navigation.serviceEdit, let editing {
            ServiceEditor(model: model, p: p, original: editing, adding: mode == .add) {
                model.cancelServiceEdit()
            }
        } else {
            VStack(alignment: .leading, spacing: 13) {
                HStack {
                    Text("本机记录").font(mono(12, .bold))
                    Spacer()
                    Button("模型明细 ›") { model.openDetails() }.padding(.trailing, 8)
                    Button {
                        editing = UsageService(id: ServiceID(driver: .opencode, providerID: ""))
                        model.beginServiceEdit(adding: true)
                    } label: {
                        Text("+ 添加来源").padding(.horizontal, 10).padding(.vertical, 6)
                            .foregroundStyle(p.base).background(p.ink)
                    }
                }.buttonStyle(.plain)
                Text("自动识别本机工具写入的服务 ID。关闭来源后，合计、图表和模型明细会一起更新，原始记录保留。")
                    .font(mono(11)).foregroundStyle(p.soft).fixedSize(horizontal: false, vertical: true)
                ScrollView {
                    LazyVStack(spacing: 7) {
                        ForEach(model.services) { service in
                            HStack(spacing: 10) {
                                Button { model.toggleService(service.id) } label: {
                                    Text(service.enabled ? "[x]" : "[ ]").font(mono(13,.bold))
                                        .frame(width: 32, height: 40).contentShape(Rectangle())
                                }.accessibilityLabel(service.name).accessibilityValue(service.enabled ? "开" : "关")
                                Button {
                                    editing = service
                                    model.beginServiceEdit(adding: false)
                                } label: {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 5) {
                                            Text(service.name).font(mono(12,.bold))
                                            Text(service.id.keyLabel).font(mono(11)).foregroundStyle(p.soft)
                                        }.lineLimit(1).truncationMode(.middle)
                                        Spacer()
                                        Text(service.resolvedBilling == .subscription ? "订阅" : "Token")
                                            .font(mono(10.5)).foregroundStyle(p.soft)
                                        Text(model.discovered.contains(service.id) ? "已识别" : "无记录")
                                            .font(mono(10.5)).foregroundStyle(p.soft)
                                        Text("›").font(mono(16,.bold))
                                    }.contentShape(Rectangle())
                                }.help("编辑 " + service.id.keyLabel)
                            }
                            .buttonStyle(.plain).padding(.horizontal, 9).padding(.vertical, 6)
                            .background(p.tint).padding(.trailing, 3)
                        }
                    }
                }
                Text("自定义网关使用 OpenCode 的 providerID 或 Codex 的 model_provider 匹配。无需输入 API Key。")
                    .font(mono(11)).foregroundStyle(p.soft).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct ServiceEditor: View {
    @ObservedObject var model: Dashboard
    let p: Palette
    let original: UsageService
    let adding: Bool
    let done: () -> Void
    @ServiceState private var driver: UsageDriver = .opencode
    @ServiceState private var provider = ""
    @ServiceState private var name = ""
    @ServiceState private var billing: BillingMode = .tokens
    @ServiceState private var budgeted = false
    @ServiceState private var monthly = ""
    @ServiceState private var price = ""

    private var id: ServiceID? {
        adding ? ServiceID.custom(driver: driver, text: provider) : original.id
    }

    private var plan: ServicePlan? {
        let value = ServicePlan(monthly: Double(monthly) ?? 0, price: Double(price) ?? 0)
        return value.valid ? value : nil
    }

    private var problem: String? {
        guard let id else { return "填写服务 ID，仅用字母、数字、点、下划线及短横线。" }
        if adding && model.services.contains(where: { $0.id == id }) { return "来源已存在，请返回列表编辑。" }
        if name.count > 40 || name.lowercased().hasPrefix("sk-") { return "显示名称最多 40 个字符，请勿填写密钥。" }
        if billing == .tokens && budgeted && plan == nil { return "预算和单价请填 0.01 至 100000000 之间的数值。" }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(adding ? "// 添加服务来源" : "// 编辑服务来源").font(mono(13,.bold))
            if adding {
                Picker("读取工具", selection: $driver) {
                    Text("OpenCode").tag(UsageDriver.opencode)
                    Text("Codex").tag(UsageDriver.codex)
                }.pickerStyle(.segmented)
                field("服务 ID", driver == .opencode ? "providerID" : "model_provider", $provider)
                Text("填写本机日志中的准确 ID，区分大小写。请勿输入网址、密钥或模型名。")
                    .foregroundStyle(p.soft).fixedSize(horizontal: false, vertical: true)
            } else {
                Text(original.id.keyLabel).lineLimit(2).foregroundStyle(p.soft).textSelection(.enabled)
            }
            field("显示名称", id?.defaultName ?? "例如 团队网关", $name)
            Rectangle().fill(p.line).frame(height: 1).padding(.vertical, 4)
            Picker("计费方式", selection: $billing) {
                Text("订阅额度").tag(BillingMode.subscription)
                Text("按 token 计费").tag(BillingMode.tokens)
            }.pickerStyle(.segmented)
            if billing == .subscription {
                Text(subscriptionHint)
                    .font(mono(11)).foregroundStyle(p.soft).fixedSize(horizontal: false, vertical: true)
            } else {
                Button { budgeted.toggle() } label: {
                    Text(budgeted ? "[x]  按自然月估算余额" : "[ ]  按自然月估算余额").font(mono(12,.bold))
                }.buttonStyle(.plain)
                if budgeted {
                    field("每月预算（元）", "3000", $monthly)
                    field("每亿 token（元）", "15", $price)
                    if let plan {
                        Text("月额度约 \(Format.token(plan.balance(for: 0).tokensLeft)) tokens，由此来源的模型共享。")
                            .font(mono(11)).foregroundStyle(p.soft)
                    }
                } else {
                    Text("首页按模型列出当月用量和占比。开启预算后还会显示该来源的月余额。")
                        .font(mono(11)).foregroundStyle(p.soft).fixedSize(horizontal: false, vertical: true)
                }
            }
            if let problem { Text("! " + problem).font(mono(11,.semibold)) }
            Spacer(minLength: 0)
            if !adding && model.catalog.configured(original.id) {
                Text("恢复自动识别会清除该来源的自定义设置，保留用量记录。").font(mono(11)).foregroundStyle(p.soft)
            }
            HStack {
                if !adding && model.catalog.configured(original.id) {
                    Button("[ 恢复自动识别 ]") { model.resetService(original.id); done() }
                }
                Spacer()
                Button("取消", action: done).padding(.trailing, 12)
                Button {
                    guard let id, problem == nil else { return }
                    var service = UsageService(id: id)
                    let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    service.name = clean.isEmpty ? id.defaultName : clean
                    service.enabled = original.enabled
                    service.billing = billing
                    // Switching modes keeps the previous token plan for later use.
                    service.plan = billing == .subscription ? original.plan : (budgeted ? plan : nil)
                    model.saveService(service)
                    done()
                } label: {
                    Text("[ 保存 ]").font(mono(12,.bold)).padding(.horizontal, 12).padding(.vertical, 7)
                        .foregroundStyle(p.base).background(p.ink)
                }.disabled(problem != nil).opacity(problem == nil ? 1 : 0.4)
            }.buttonStyle(.plain)
        }.padding(.vertical, 6)
        .onAppear {
            guard !adding else { return }
            name = original.name
            billing = original.resolvedBilling
            if let plan = original.plan {
                budgeted = true
                monthly = String(plan.monthly)
                price = String(plan.price)
            }
        }
    }

    private var subscriptionHint: String {
        if id == .codex { return "读取 Codex 提供的周额度和 5 小时额度。同一账户的模型共用这些窗口。" }
        if id == .agy { return "显示 AGY 返回的额度组和重置时间。共用额度的模型只计一次。" }
        return "此来源暂时没有可读的订阅额度快照。首页仍显示本机用量，额度位置会标为暂无快照。"
    }

    private func field(_ title: String, _ placeholder: String, _ binding: Binding<String>) -> some View {
        HStack {
            Text(title).frame(width: 124, alignment: .leading)
            TextField(placeholder, text: binding).textFieldStyle(.plain)
                .padding(8).background(p.tint).accessibilityLabel(title)
        }
    }
}
