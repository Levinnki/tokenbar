import Foundation
import CryptoKit

/// A display-only projection. Never surface tags, peers, identities, keys or core output.
struct TxrayProfile {
    let endpoint: ProxyEndpoint
    let inbound: String
    let authenticated: Bool
    let outbounds: [String]
    let rules: Int
    let dns: Int

    init(_ data: Data) throws {
        endpoint = try PortSettings.endpoint(in: data)
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let inputs = root["inbounds"] as? [[String: Any]],
              let outputs = root["outbounds"] as? [[String: Any]], !outputs.isEmpty else {
            throw PortSettingsError(message: "缺少代理配置")
        }
        let input = inputs[endpoint.inboundIndex]
        inbound = input["protocol"] as? String ?? ""
        let settings = input["settings"] as? [String: Any]
        authenticated = (settings?["auth"] as? String) == "password" ||
            !(settings?["accounts"] as? [Any] ?? []).isEmpty
        let routing = root["routing"] as? [String: Any]
        rules = (routing?["rules"] as? [Any])?.count ?? 0
        dns = ((root["dns"] as? [String: Any])?["servers"] as? [Any])?.count ?? 0
        outbounds = outputs.map { output in
            let stream = output["streamSettings"] as? [String: Any]
            let proto = (output["protocol"] as? String)?.lowercased() ?? ""
            let known = ["vless", "vmess", "trojan", "shadowsocks", "socks", "http", "wireguard",
                         "freedom", "blackhole", "dns", "loopback", "hysteria", "tun"]
            var components = [known.contains(proto) ? proto.uppercased() : "其他协议"]
            if let network = (stream?["network"] as? String)?.lowercased(),
               ["tcp", "raw", "kcp", "ws", "grpc", "xhttp", "httpupgrade", "http", "quic", "splithttp"].contains(network) {
                components.append(network.uppercased())
            }
            if let security = (stream?["security"] as? String)?.lowercased(),
               ["tls", "reality", "xtls"].contains(security) {
                components.append(security.uppercased())
            }
            return components.joined(separator: " · ")
        }
    }

    // Only loopback is eligible. Never assemble a proxy URL from a free-form host.
    var host: String? {
        switch endpoint.host.lowercased() {
        case "localhost", "", "0.0.0.0", "127.0.0.1": return "127.0.0.1"
        case "::", "[::]", "::1", "[::1]": return "[::1]"
        default: return nil
        }
    }
    var address: String? { host.map { "\($0):\(endpoint.port)" } }
    var methods: [String] {
        switch inbound {
        case "mixed": return ["HTTP", "SOCKS5"]
        case "socks": return ["SOCKS5"]
        default: return ["HTTP"]
        }
    }
}

struct TxrayCheck {
    let name: String
    let result: String
    let passed: Bool
}

struct TxrayService {
    let directory: URL
    init(directory: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Txray")) {
        self.directory = directory
    }
    var config: URL { directory.appendingPathComponent("config.json") }
    private var core: URL { directory.appendingPathComponent("Core") }
    private var executable: URL { core.appendingPathComponent("xray") }
    var hasCore: Bool { FileManager.default.isExecutableFile(atPath: executable.path) }

    func validate(_ file: URL) throws {
        guard hasCore else { throw PortSettingsError(message: "请先在 Txray 中准备内核。") }
        do {
            try PortSettings.validateWithCore(file, executable: executable, coreDirectory: core)
        } catch {
            // Core diagnostics can contain node credentials.
            throw PortSettingsError(message: "Xray 配置校验失败或超时，请在 Txray 中检查。")
        }
    }

    private func run(_ path: String, _ arguments: [String]) -> (status: Int32, output: String) {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.environment = ["LC_ALL": "C", "PATH": "/usr/bin:/usr/sbin:/bin:/sbin"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try ManagedSubprocesses.run(process) } catch { return (-1, "") }
        defer { ManagedSubprocesses.finished(process) }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    func listeners(_ profile: TxrayProfile) -> String {
        guard let address = profile.address else { return "不支持此监听地址" }
        let port = profile.endpoint.port
        let response = run("/usr/sbin/lsof", ["-nP", "-iTCP:\(port)", "-sTCP:LISTEN", "-Fpcn"])
        guard response.status == 0 else { return "未发现本机监听" }
        var current = "", command = ""
        var names: [String: String] = [:]
        for line in response.output.split(separator: "\n") {
            let value = String(line.dropFirst())
            switch line.first {
            case "p": current = value
            case "c": command = value
            case "n" where value == address || value == "*:\(port)": names[current] = command
            default: break
            }
        }
        if names.isEmpty { return "未发现本机监听" }
        if names.count > 1 { return "\(names.count) 个进程监听 · 无法区分实际出口" }
        return names.values.first == "xray" ? "Xray 正在监听" : "其他进程正在监听"
    }

    func links(_ profile: TxrayProfile) -> [TxrayCheck] {
        guard let address = profile.address, !profile.authenticated else {
            return [TxrayCheck(name: "链路", result: profile.authenticated ? "入站需要认证，未发送请求" : "仅支持本机回环地址", passed: false)]
        }
        return profile.methods.map { name in
            let scheme = name == "SOCKS5" ? "socks5h" : "http"
            let request = run("/usr/bin/curl", [
                "--disable", "--silent", "--proxy", scheme + "://" + address, "--noproxy", "",
                "--proto", "=https", "--max-redirs", "0", "--connect-timeout", "5", "--max-time", "12",
                "--output", "/dev/null", "--write-out", "%{http_code} %{time_total}",
                "--url", "https://www.gstatic.com/generate_204"
            ])
            let fields = request.output.split(separator: " ")
            if request.status == 0, fields.count == 2, let status = Int(fields[0]),
               let duration = Double(fields[1]), (0...60).contains(duration) {
                let ms = Int((duration * 1000).rounded())
                return TxrayCheck(name: name, result: "HTTP \(status) · \(ms) ms", passed: status == 204)
            }
            let failures: [Int32: String] = [5: "地址解析失败", 6: "地址解析失败", 7: "无法连接代理端口",
                                             28: "请求超时", 35: "TLS 握手失败", 60: "证书校验失败"]
            return TxrayCheck(name: name, result: failures[request.status] ?? "请求失败 · curl \(request.status)", passed: false)
        }
    }
}

enum TxrayAction {
    case refresh, validate, test, checkAll, savePort(Int), importFile(URL)
}

struct TxraySnapshot {
    var profile: TxrayProfile?
    var listeners = ""
    var hasCore = false
    var validation: TxrayCheck?
    var checks: [TxrayCheck] = []
    var testedAt: Date?
    var message = ""
    // Invalidate results even if an edit leaves the visible protocol and port unchanged.
    private var revision: SHA256.Digest?

    func applying(_ action: TxrayAction, using service: TxrayService) -> TxraySnapshot {
        var next = TxraySnapshot()
        next.hasCore = service.hasCore
        let file = service.config
        let original = try? Data(contentsOf: file)
        let before = original.map { SHA256.hash(data: $0) }
        if let before, before == revision {
            next.validation = validation
            next.checks = checks
            next.testedAt = testedAt
            if case .refresh = action { next.message = message }
        }
        do {
            switch action {
            case .importFile(let url):
                guard before == revision || profile == nil else {
                    throw PortSettingsError(message: "配置已更改，请刷新后重试。")
                }
                let bytes = try Data(contentsOf: url)
                _ = try TxrayProfile(bytes)
                try ConfigurationStore.replace(data: bytes, configURL: file, backupName: "config.backup.json",
                                               expectedOriginal: original, validate: service.validate)
                next.message = "已校验并导入。请在 Txray 重启内核后重新测试。"
            case .savePort(let value):
                guard let before, before == revision, profile?.address != nil else {
                    throw PortSettingsError(message: "配置已更改，请刷新后重试。")
                }
                _ = try PortSettings.save(port: value, configURL: file, validate: service.validate)
                next.message = "已保存。请在 Txray 重启内核并同步系统代理端口。"
            default: break
            }
        } catch let error as PortSettingsError {
            next.message = error.message
        } catch {
            next.message = "无法读取或保存配置，请检查文件格式与权限。"
        }

        guard let data = try? Data(contentsOf: file), let profile = try? TxrayProfile(data) else {
            if next.message.isEmpty {
                next.message = original == nil ? "未找到 Txray 工作配置。" : "请检查 JSON、出站和本机代理入站。"
            }
            return next
        }
        if data != original {
            next.validation = nil
            next.checks = []
            next.testedAt = nil
        }
        next.revision = SHA256.hash(data: data)
        next.profile = profile
        next.listeners = service.listeners(profile)
        if next.listeners != listeners { next.checks = []; next.testedAt = nil }
        switch action {
        case .validate, .checkAll:
            let valid = (try? service.validate(file)) != nil
            let failure = next.hasCore ? "配置校验未通过或超时" : "未找到本机内核"
            next.validation = TxrayCheck(name: "配置", result: valid ? "Xray 校验通过" : failure, passed: valid)
        default: break
        }
        switch action {
        case .test, .checkAll:
            next.checks = service.links(profile)
            next.testedAt = Date()
        default: break
        }
        if (try? Data(contentsOf: file)) != data {
            var changed = TxraySnapshot()
            changed.message = "操作期间配置发生变化。请重新读取并检测。"
            return changed
        }
        return next
    }
}
