import AppKit
import SwiftUI
import ServiceManagement

struct AccountSetupView: View {
    @ObservedObject var model: Dashboard
    @ObservedObject var setup: AccountSetup
    let firstRun: Bool
    let finish: (_ localOnly: Bool) -> Void
    @Environment(\.colorScheme) private var system

    private var p: Palette {
        Palette(night: model.theme == .night || (model.theme == .system && system == .dark))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            HStack {
                Text("[=] TOKENBAR").font(mono(14, .heavy)).tracking(0.8)
                Spacer()
                if !model.localOnly {
                    Button("[ 重新检测 ]") { setup.check(localOnly: model.localOnly) }
                        .disabled(setup.signingIn).foregroundStyle(p.soft)
                        .help("安装工具或在终端登录后，重新检查两个账号")
                }
            }
            VStack(alignment: .leading, spacing: 7) {
                Text(firstRun ? "欢迎使用 TokenBar" : "账号与权限").font(mono(23, .bold))
                Text("登录时请在浏览器确认授权。凭据由官方工具管理，TokenBar 不接收密码。")
                    .font(mono(12)).foregroundStyle(p.soft).fixedSize(horizontal: false, vertical: true)
            }
            divider("01", "连接账号", "可选")
            VStack(spacing: 8) {
                ForEach([AccountProvider.codex, .agy], id: \.self) { item in
                    provider(item)
                }
            }
            if model.localOnly {
                HStack {
                    Text("仅本机模式已暂停账号检测和登录。").font(mono(11)).foregroundStyle(p.soft)
                    Spacer()
                    if !firstRun {
                        Button("[ 关闭仅本机模式 ]") {
                            model.localOnly = false
                            setup.check(localOnly: false)
                        }.help("恢复账号检测、AGY 额度查询、X 公告和动画")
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
                    Text("请在浏览器中授权，完成后会自动检测。").foregroundStyle(p.soft)
                } else if firstRun && !model.localOnly {
                    Button("仅本机使用") { finish(true) }.help("跳过登录，暂停在线查询和动画")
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
        .padding(.horizontal, 24).padding(.vertical, 22).frame(width: 506)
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
            FlockView(palette: p, opened: nil, motion: false, marks: [item == .codex ? .openAI : .agy])
                .scaleEffect(0.24).frame(width: 44, height: 40)
                .allowsHitTesting(false).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(item == .codex ? "OpenAI · Codex" : "Google · Antigravity")
                    .font(mono(13, .bold))
                Text(detail(item, state)).font(mono(11)).foregroundStyle(p.soft)
                    .lineLimit(2).minimumScaleFactor(0.9).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            action(item, state)
        }
        .padding(.horizontal, 12).frame(height: 70)
        .background(p.tint)
    }

    private func detail(_ item: AccountProvider, _ state: AccountSetup.State) -> String {
        switch state {
        case .checking: return "检查本机登录状态…"
        case .paused: return "仅本机模式"
        case .waiting: return "浏览器没打开？取消后在终端运行 " + item.tool + " login"
        case .ready(.unavailable):
            return (item == .codex ? "请先安装 Codex CLI" : "请先安装 Antigravity CLI") + "，再点重新检测。"
        case .ready(.failed), .ready(.timedOut):
            return (state == .ready(.timedOut) ? "已超时" : "未能确认") + "，可在终端运行 " + item.tool + " login"
        case .ready(.cancelled): return "已取消，可重新登录。"
        case .ready(.signedOut): return "未登录 · 点击右侧按钮打开浏览器。"
        case .ready(.signedIn):
            return item == .codex ? "用过 Codex 后可查看本机额度快照。" : "通过 AGY 查询当前账号额度。"
        }
    }

    @ViewBuilder private func action(_ item: AccountProvider, _ state: AccountSetup.State) -> some View {
        switch state {
        case .paused: Text("[ 已暂停 ]").foregroundStyle(p.soft)
        case .checking: ProgressView().controlSize(.small)
        case .waiting: Button("[ 取消 ]") { setup.cancel(item) }
        case .ready(.signedIn): Text("[✓] 已登录").font(mono(12, .bold))
        case .ready(.unavailable):
            Button("[ 安装指南 ↗ ]") { NSWorkspace.shared.open(item.installGuide) }
                .help("打开官方安装说明，完成后点重新检测")
        default:
            Button { setup.signIn(item) } label: {
                Text("登录 " + item.name + " ↗").font(mono(11.5, .bold))
                    .padding(.horizontal, 10).frame(height: 29)
                    .background(p.base).overlay(Rectangle().stroke(p.line))
            }.disabled(setup.signingIn).opacity(setup.signingIn ? 0.5 : 1)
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
