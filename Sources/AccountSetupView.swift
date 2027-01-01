import AppKit
import SwiftUI
import ServiceManagement

private extension AccountProvider {
    var heading: String {
        switch self {
        case .codex: return "OpenAI · Codex"
        case .agy: return "Google · Antigravity"
        case .claude: return "Anthropic · Claude Code"
        case .opencode: return "OpenCode · 供应商"
        }
    }
    var mark: Flock.Mark {
        switch self {
        case .codex: return .openAI
        case .agy: return .agy
        case .claude: return .claude
        case .opencode: return .neutral
        }
    }
    var explanation: String {
        switch self {
        case .codex: return "查看本机用量和最近一次额度快照。"
        case .agy: return "查看本机用量和 AGY 在线额度。"
        case .claude: return "统计本机 Claude Code 会话用量。"
        case .opencode: return "连接模型供应商或自定义网关。"
        }
    }
}

private typealias SetupState<Value> = SwiftUI.State<Value>

struct AccountSetupView: View {
    @ObservedObject var model: Dashboard
    @ObservedObject var setup: AccountSetup
    let firstRun: Bool
    let finish: (_ localOnly: Bool) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @SetupState private var hovered: AccountProvider?
    @SetupState private var hoverDate = Date()
    @Environment(\.colorScheme) private var system

    private var p: Palette {
        Palette(night: model.theme == .night || (model.theme == .system && system == .dark))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text("[=] TOKENBAR").font(mono(14, .heavy)).tracking(0.8)
                Spacer()
                if !model.localOnly {
                    Button("[ 重新检测 ]") { setup.check(localOnly: model.localOnly) }
                        .disabled(setup.signingIn).foregroundStyle(p.soft)
                        .help("检查四个工具的安装、登录和连接状态")
                }
            }
            VStack(alignment: .leading, spacing: 7) {
                Text(firstRun ? "欢迎使用 TokenBar" : "账号与权限").font(mono(23, .bold))
                Text("请在浏览器或终端完成授权。凭据由各工具管理，TokenBar 不接收密码。")
                    .font(mono(12)).foregroundStyle(p.soft).fixedSize(horizontal: false, vertical: true)
            }
            divider("01", "连接账号", "可选")
            VStack(spacing: 6) {
                ForEach(AccountProvider.allCases, id: \.self) { item in
                    provider(item)
                }
            }
            if model.localOnly {
                HStack {
                    Text("仅本机模式已暂停账号检测和登录。").font(mono(11)).foregroundStyle(p.soft)
                    Spacer()
                    if !firstRun {
                        Button("[ 开启在线模式 ]") {
                            model.localOnly = false
                            setup.check(localOnly: false)
                        }.help("恢复账号检测、AGY 额度查询和 X 公告")
                    }
                }
            }
            divider("02", "Mac 权限", "按需开启")
            VStack(spacing: 12) {
                option("Codex 重置提醒", model.reminderMessage.isEmpty
                       ? "允许通知，在周额度和 5 小时额度重置前提醒你。" : model.reminderMessage,
                       enabled: model.reminderMinimum >= 0) {
                    model.setReminderMinimum(model.reminderMinimum < 0 ? 0 : -1)
                }
                option("登录 Mac 时自动启动", model.warning.isEmpty ? "启动后可在菜单栏找到 [=]。" : model.warning,
                       enabled: model.service == .enabled || model.service == .requiresApproval) {
                    model.launchAtLogin(!(model.service == .enabled || model.service == .requiresApproval))
                }
                if model.service == .requiresApproval {
                    Button("[ 前往系统设置允许登录项 ↗ ]") { SMAppService.openSystemSettingsLoginItems() }
                }
            }
            Rectangle().fill(p.line).frame(height: 1)
            Text(model.localOnly ? "仅按本机工具的用量记录统计。不会查询在线额度或重置公告。" :
                    "用量来自本机记录，不同步云端历史。在线时查询 AGY 额度和 X 重置公告。")
                .font(mono(11.5)).lineSpacing(2).foregroundStyle(p.soft).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                if setup.signingIn {
                    Text(setup.states[.opencode] == .waiting ? "正在打开终端…" : "请在浏览器中授权，完成后会自动检测。").foregroundStyle(p.soft)
                } else if firstRun && !model.localOnly {
                    Button("仅本机使用") { finish(true) }.help("跳过登录，暂停在线查询")
                } else {
                    Text("从菜单栏 [=] → 设置可再次打开").font(mono(11)).foregroundStyle(p.soft)
                }
                Spacer()
                Button { finish(model.localOnly) } label: {
                    Text(firstRun ? "[ 开始使用 ]" : "[ 完成 ]")
                        .font(mono(12, .bold)).padding(.horizontal, 16).frame(height: 33)
                        .foregroundStyle(p.base).background(p.ink)
                }.disabled(setup.signingIn).opacity(setup.signingIn ? 0.45 : 1)
            }
        }
        .buttonStyle(.plain).font(mono(12, .medium)).foregroundStyle(p.ink)
        .padding(.horizontal, 22).padding(.vertical, 18).frame(width: 516)
        .fixedSize(horizontal: false, vertical: true).background(p.base)
        .environment(\.colorScheme, p.night ? .dark : .light)
    }

    private func divider(_ index: String, _ title: String, _ note: String) -> some View {
        HStack(spacing: 8) {
            Text("// " + index).font(mono(11, .bold)).foregroundStyle(p.soft)
            Text(title).font(mono(13, .bold))
            Rectangle().fill(p.line).frame(height: 1)
            Text(note).font(mono(11)).foregroundStyle(p.soft)
        }
    }

    private func provider(_ item: AccountProvider) -> some View {
        let state = setup.states[item] ?? .checking
        return HStack(spacing: 11) {
            FlockView(palette: p, opened: hovered == item ? hoverDate : nil,
                      motion: !reduceMotion, marks: [item.mark])
                .scaleEffect(0.24).frame(width: 44, height: 40)
                .allowsHitTesting(false).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(item.heading)
                    .font(mono(13, .bold))
                Text(detail(item, state)).font(mono(11)).foregroundStyle(p.soft)
                    .lineLimit(2).minimumScaleFactor(0.9).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            action(item, state)
        }
        .padding(.horizontal, 12).frame(height: 59)
        .background(p.tint)
        .onHover { inside in
            if inside { hoverDate = Date(); hovered = item }
            else if hovered == item { hovered = nil }
        }
    }

    private func detail(_ item: AccountProvider, _ state: AccountSetup.State) -> String {
        switch state {
        case .checking: return item == .opencode ? "检查供应商连接…" : "检查本机登录状态…"
        case .paused: return item.explanation
        case .terminal: return "在终端选择供应商，完成后回到这里。"
        case .waiting:
            if item == .opencode { return "请在终端内选择供应商并授权。" }
            return "浏览器没打开？取消后运行 " + item.loginCommand
        case .ready(.unavailable):
            return "未找到 " + item.tool + "，安装后点重新检测。"
        case .ready(.failed), .ready(.timedOut):
            if item == .opencode { return "未能确认连接，可在 OpenCode 输入 /connect" }
            return (state == .ready(.timedOut) ? "已超时" : "未能确认") + "，可运行 " + item.loginCommand
        case .ready(.cancelled): return "已取消，可重新登录。"
        case .ready(.signedOut): return "未登录 · 点击右侧按钮打开浏览器。"
        case .ready(.signedIn): return item.explanation
        case .ready(.providers(let count)):
            return count == 0 ? "未检测到连接 · 在终端选择供应商。" : "检测到 \(count) 个供应商 · 在终端添加连接。"
        }
    }

    @ViewBuilder private func action(_ item: AccountProvider, _ state: AccountSetup.State) -> some View {
        switch state {
        case .paused: Text("[ 已暂停 ]").foregroundStyle(p.soft)
        case .checking: ProgressView().controlSize(.small)
        case .waiting:
            if item == .opencode { ProgressView().controlSize(.small) }
            else { Button("[ 取消 ]") { setup.cancel(item) } }
        case .terminal:
            Button("[ 重新检测 ]") { setup.returnedFromTerminal() }.disabled(setup.signingIn)
        case .ready(.signedIn): Text("[✓] 已登录").font(mono(12, .bold))
        case .ready(.unavailable):
            Button("[ 安装指南 ↗ ]") { NSWorkspace.shared.open(item.installGuide) }
                .help("打开官方安装说明，完成后点重新检测")
        default:
            Button { setup.signIn(item) } label: {
                Text(item == .opencode ? "连接供应商 ↗" : "登录 " + item.name + " ↗").font(mono(11.5, .bold))
                    .padding(.horizontal, 10).frame(height: 29)
                    .background(p.base).overlay(Rectangle().stroke(p.line))
            }.disabled(setup.signingIn).opacity(setup.signingIn ? 0.5 : 1)
            .help(item == .opencode ? "打开系统终端运行 opencode auth login，由 OpenCode 处理凭据" : item.loginCommand)
        }
    }

    private func option(_ title: String, _ note: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(mono(12, .semibold))
                    Text(note).foregroundStyle(p.soft).font(mono(11)).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Text(enabled ? "[ x ] 开" : "[   ] 关").font(mono(12, .semibold))
            }.contentShape(Rectangle())
        }.accessibilityLabel(title).accessibilityValue(enabled ? "开" : "关")
    }
}
