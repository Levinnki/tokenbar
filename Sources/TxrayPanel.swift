import AppKit
import SwiftUI
import UniformTypeIdentifiers

// Use the property wrapper on Command Line Tools installations without SwiftUIMacros.
private typealias PanelState<Value> = SwiftUI.State<Value>

@MainActor struct TxrayPanel: View {
    @ObservedObject var model: Dashboard
    let p: Palette
    private var data: TxraySnapshot { model.proxy }
    @PanelState private var inspecting = false
    @PanelState private var original: String?
    @PanelState private var askingToTest = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if inspecting {
                fileViewer
            } else {
                if let profile = data.profile {
                    protocols(profile)
                } else {
                    Text(model.proxyBusy ? "正在读取 Txray 配置…" : "没有可用的 Mixed、HTTP 或 SOCKS 入站。")
                        .font(mono(13, .semibold))
                }
                configuration
                diagnostics
            }
            Spacer(minLength: 0)
            HStack {
                Text("内核启停与重启由 Txray 管理").foregroundStyle(p.soft)
                Spacer()
                if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "net.txray.macos") {
                    Button("打开 Txray 控制中心 ↗") {
                        NSWorkspace.shared.openApplication(at: app, configuration: .init())
                    }.buttonStyle(.plain)
                }
            }.font(mono(11))
        }
        .padding(.top, 6)
        .onDisappear { original = nil; inspecting = false; askingToTest = false }
    }

    private func heading(_ label: String, _ info: String) -> some View {
        HStack(spacing: 8) {
            Text("// " + label).font(mono(12, .bold))
            Rectangle().fill(p.line).frame(height: 1)
            Text(info).font(mono(11)).foregroundStyle(p.soft).fixedSize()
        }
    }

    private func protocols(_ profile: TxrayProfile) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            heading("本机入站", profile.inbound.uppercased() + " · " + profile.methods.joined(separator: " + ")
                    + (profile.endpoint.udpEnabled ? " · UDP" : ""))
            HStack {
                Text(profile.address ?? "不支持的监听地址").font(mono(22, .bold))
                Spacer()
                if let address = profile.address {
                    Button("[ 复制地址 ]") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(address, forType: .string)
                    }.buttonStyle(.plain)
                }
            }
            Text(data.listeners).font(mono(11)).foregroundStyle(p.soft)
            heading("已保存的出站", "\(profile.rules) 条路由规则 · \(profile.dns) 个 DNS 服务")
                .padding(.top, 6)
            Text(profile.outbounds[0]).font(mono(16, .bold))
            if profile.outbounds.count > 1 {
                Text("其他出站  " + profile.outbounds.dropFirst().joined(separator: " / "))
                    .font(mono(11)).foregroundStyle(p.soft).lineLimit(1)
                    .help(profile.outbounds.joined(separator: "\n"))
            }
        }
    }

    private var configuration: some View {
        VStack(alignment: .leading, spacing: 9) {
            heading("工作配置", data.hasCore ? "Xray-core 可用" : "未找到本机内核")
            Text("~/Library/Application Support/Txray/config.json")
                .font(mono(11.5)).textSelection(.enabled).lineLimit(1).minimumScaleFactor(0.8)
            HStack(spacing: 14) {
                Button("[ 查看配置 ]") { inspecting = true }
                    .disabled(!FileManager.default.fileExists(atPath: model.txray.config.path))
                Button("[ 导入配置… ]") { importConfig() }.disabled(!data.hasCore)
                Spacer()
                Button("[ 修改端口… ]") { changePort() }.disabled(data.profile?.address == nil || !data.hasCore)
            }.buttonStyle(.plain).disabled(model.proxyBusy)
            Text(data.message.isEmpty ? "保存前校验并备份。修改后需重启内核，运行配置可能与文件不同。" : data.message)
                .foregroundStyle(data.message.isEmpty ? p.soft : p.ink).font(mono(11))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var fileViewer: some View {
        VStack(alignment: .leading, spacing: 12) {
            heading("config.json", "只读 · 本机工作配置")
            HStack {
                Button("[ 返回诊断 ]") { original = nil; inspecting = false }
                Spacer()
                Button("[ 在访达中显示 ]") { NSWorkspace.shared.activateFileViewerSelecting([model.txray.config]) }
            }.buttonStyle(.plain)
            if let original {
                ScrollView {
                    Text(verbatim: original).textSelection(.enabled).font(mono(11))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }.padding(10).background(p.tint)
            } else {
                Text("原文可能包含节点地址、用户标识和密钥。请确认没有共享屏幕，查看后返回诊断页。")
                    .fixedSize(horizontal: false, vertical: true)
                Button("[ 显示完整配置 ]") {
                    original = (try? String(contentsOf: model.txray.config, encoding: .utf8)) ?? "读取失败，请检查文件。"
                }.buttonStyle(.plain)
            }
        }
    }

    private var diagnostics: some View {
        VStack(alignment: .leading, spacing: 9) {
            heading("诊断", model.proxyBusy ? "处理中…" : (data.testedAt.map { "上次测试 " + Format.date($0, "HH:mm:ss") } ?? "按需执行"))
            HStack(spacing: 10) {
                Button {
                    if askingToTest { askingToTest = false } else { model.performTxray(.validate) }
                } label: {
                    Text(askingToTest ? "取消" : "校验配置").frame(maxWidth: .infinity).padding(.vertical, 8)
                        .overlay(Rectangle().stroke(p.line)).contentShape(Rectangle())
                }.disabled(!askingToTest && (!data.hasCore || data.profile == nil))
                Button {
                    if model.localOnly && !askingToTest { askingToTest = true }
                    else {
                        model.performTxray(.test, confirmedOnce: askingToTest)
                        askingToTest = false
                    }
                } label: {
                    Text(askingToTest ? "仅允许本次联网测试" : (model.localOnly ? "测试链路…" : "测试链路"))
                        .frame(maxWidth: .infinity).padding(.vertical, 8)
                        .foregroundStyle(p.base).background(p.ink)
                }.disabled(data.profile == nil)
            }.buttonStyle(.plain).font(mono(12, .bold)).disabled(model.proxyBusy)
            result("配置", data.validation)
            ForEach(data.profile?.methods ?? [], id: \.self) { method in
                result(method, data.checks.first { $0.name == method || $0.name == "链路" })
            }
            Text(model.localOnly ? "仅本机模式。确认后仅本次经上方代理访问 www.gstatic.com/generate_204，其他联网任务保持暂停。" :
                 "经上方代理访问 www.gstatic.com/generate_204。仅 HTTP 204 为通过，耗时包含 HTTPS 请求。")
                .foregroundStyle(p.soft).font(mono(11)).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func result(_ label: String, _ check: TxrayCheck?) -> some View {
        HStack {
            Text(label).font(mono(12, .semibold))
            Spacer()
            if let check {
                Text((check.passed ? "✓  " : "!  ") + check.result)
            } else { Text("—").foregroundStyle(p.soft) }
        }
    }

    private func confirm(_ text: String, details: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = text
        alert.informativeText = details
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: "校验并保存")
        return alert.runModal() == .alertSecondButtonReturn
    }

    private func importConfig() {
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.json]
        picker.allowsMultipleSelection = false
        picker.prompt = "选择配置"
        guard picker.runModal() == .OK, let file = picker.url,
              confirm("替换 Txray 的工作配置？", details: "仅导入可信配置。校验通过后将当前配置备份到 config.backup.json，再写入所选文件。当前内核不会重启。")
        else { return }
        model.performTxray(.importFile(file))
    }

    private func changePort() {
        guard let old = data.profile?.endpoint.port else { return }
        let alert = NSAlert()
        alert.messageText = "修改 Txray 本机监听端口"
        alert.informativeText = "输入 1–65535 的端口。保存前检查占用并备份到 config.port-backup.json。不会修改系统代理或重启内核。"
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.stringValue = String(old)
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: "校验并保存")
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        guard let port = try? PortSettings.parsePort(field.stringValue) else {
            let error = NSAlert()
            error.messageText = "请输入 1–65535 之间的整数端口。"
            error.runModal()
            return
        }
        if old != port { model.performTxray(.savePort(port)) }
    }
}
