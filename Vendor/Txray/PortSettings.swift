import Foundation
import CoreFoundation
import Darwin

struct PortSettingsError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

struct ProxyEndpoint: Equatable {
    let inboundIndex: Int
    let host: String
    let port: Int
    let udpEnabled: Bool

    var address: String { host.contains(":") ? "[\(host)]:\(port)" : "\(host):\(port)" }
}

/// Operates on the local proxy inbound only. Outbound node credentials are never rebuilt.
enum PortSettings {
    static func parsePort(_ text: String) throws -> Int {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.utf8.allSatisfy({ (48...57).contains($0) }),
              let port = Int(value), (1...65535).contains(port) else {
            throw PortSettingsError(message: "请输入 1–65535 之间的整数端口。")
        }
        return port
    }

    static func endpoint(in data: Data) throws -> ProxyEndpoint {
        let root = try object(in: data)
        guard let inbounds = root["inbounds"] as? [[String: Any]] else {
            throw PortSettingsError(message: "配置中没有可编辑的代理入站。")
        }
        // Ignore API/DNS inbounds and prefer the mixed proxy used by this app.
        let index = ["mixed", "http", "socks"].compactMap { proto in
            inbounds.firstIndex { ($0["protocol"] as? String) == proto }
        }.first
        guard let index else {
            throw PortSettingsError(message: "仅支持修改 mixed、HTTP 或 SOCKS 入站端口。")
        }
        let inbound = inbounds[index]
        let port: Int
        if let string = inbound["port"] as? String {
            port = try parsePort(string)
        } else if let number = inbound["port"] as? NSNumber,
                  CFGetTypeID(number) != CFBooleanGetTypeID() {
            port = try parsePort(number.stringValue)
        } else {
            throw PortSettingsError(message: "当前入站没有有效的单一端口。请先导入配置。")
        }
        let host = inbound["listen"] as? String ?? "0.0.0.0"
        let settings = inbound["settings"] as? [String: Any]
        let udp = inbound["protocol"] as? String != "http" && settings?["udp"] as? Bool == true
        return ProxyEndpoint(inboundIndex: index, host: host, port: port, udpEnabled: udp)
    }

    static func replacingPort(in data: Data, with port: Int) throws -> Data {
        _ = try parsePort(String(port))
        let endpoint = try endpoint(in: data)
        var root = try object(in: data)
        var inbounds = root["inbounds"] as! [[String: Any]]
        inbounds[endpoint.inboundIndex]["port"] = port
        root["inbounds"] = inbounds
        return try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
    }

    private static func object(in data: Data) throws -> [String: Any] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw PortSettingsError(message: "配置顶层必须是 JSON 对象。")
        }
        return root
    }

    /// A bind probe catches existing TCP and (when enabled) UDP listeners without stopping the core.
    static func ensureAvailable(_ endpoint: ProxyEndpoint) throws {
        try probe(host: endpoint.host, port: endpoint.port, socketType: SOCK_STREAM)
        if endpoint.udpEnabled {
            try probe(host: endpoint.host, port: endpoint.port, socketType: SOCK_DGRAM)
        }
    }

    private static func probe(host: String, port: Int, socketType: Int32) throws {
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = socketType
        hints.ai_flags = AI_NUMERICSERV
        var results: UnsafeMutablePointer<addrinfo>?
        let result = getaddrinfo(host, String(port), &hints, &results)
        guard result == 0, let first = results else {
            throw PortSettingsError(message: "无法检查监听地址 \(host)，请先检查配置中的 listen。")
        }
        defer { freeaddrinfo(first) }
        var current: UnsafeMutablePointer<addrinfo>? = first
        while let entry = current {
            let info = entry.pointee
            let descriptor = socket(info.ai_family, info.ai_socktype, info.ai_protocol)
            guard descriptor >= 0 else {
                throw PortSettingsError(message: "无法创建端口检查套接字。")
            }
            let bound = Darwin.bind(descriptor, info.ai_addr, info.ai_addrlen)
            let failure = errno
            Darwin.close(descriptor)
            guard bound == 0 else {
                let proto = socketType == SOCK_STREAM ? "TCP" : "UDP"
                if failure == EADDRINUSE {
                    throw PortSettingsError(message: "端口 \(port)（\(proto)）已被占用，请选择其他端口。")
                }
                throw PortSettingsError(message: "无法使用端口 \(port)（\(proto)）：\(String(cString: strerror(failure)))")
            }
            current = info.ai_next
        }
    }

    /// No configuration is changed until the candidate passes both bind and core validation.
    @discardableResult
    static func save(port: Int, configURL: URL, validate: (URL) throws -> Void) throws -> ProxyEndpoint {
        let original = try Data(contentsOf: configURL)
        let old = try endpoint(in: original)
        guard port != old.port else { return old }
        let candidate = try replacingPort(in: original, with: port)
        let updated = try endpoint(in: candidate)
        try ensureAvailable(updated)

        try ConfigurationStore.replace(data: candidate, configURL: configURL,
                                       backupName: "config.port-backup.json", expectedOriginal: original,
                                       validate: validate)
        return updated
    }

    static func validateWithCore(_ candidate: URL, executable: URL, coreDirectory: URL, timeout: TimeInterval = 15) throws {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = executable
        process.currentDirectoryURL = coreDirectory
        process.arguments = ["run", "-test", "-c", candidate.path]
        process.standardOutput = pipe
        process.standardError = pipe
        try ManagedSubprocesses.run(process)
        defer { ManagedSubprocesses.finished(process) }
        let deadline = DispatchWorkItem {
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: deadline)
        defer { deadline.cancel() }
        // Drain while the child runs, so verbose validation cannot fill the pipe and deadlock.
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let detail = String(decoding: output.suffix(2000), as: UTF8.self)
            throw PortSettingsError(message: "Xray 配置校验未通过（或校验超时），原配置未修改。\n\(detail)")
        }
    }
}
