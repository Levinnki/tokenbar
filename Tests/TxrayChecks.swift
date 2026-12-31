import Foundation

@main enum TxrayChecks {
    static func main() throws {
        let base = URL(fileURLWithPath: CommandLine.arguments[1])
        let service = TxrayService(directory: base)
        let original = try Data(contentsOf: service.config)
        let first = TxraySnapshot().applying(.validate, using: service)
        precondition(first.validation?.passed == true)
        precondition(first.profile?.methods == ["HTTP", "SOCKS5"])
        precondition(first.profile?.outbounds == ["VMESS · WS · TLS", "FREEDOM"])
        let imported = first.applying(.importFile(base.appendingPathComponent("new.json")), using: service)
        precondition(imported.profile?.methods == ["SOCKS5"] && imported.validation == nil)
        let backup = try Data(contentsOf: base.appendingPathComponent("config.backup.json"))
        precondition(backup == original)

        let change = imported.applying(.savePort(Int(CommandLine.arguments[2])!), using: service)
        precondition(change.profile?.endpoint.port == Int(CommandLine.arguments[2]))
        let previous = try Data(contentsOf: base.appendingPathComponent("config.port-backup.json"))
        let expected = try Data(contentsOf: base.appendingPathComponent("new.json"))
        precondition(previous == expected)
        let saved = try Data(contentsOf: service.config)
        let bad = change.applying(.importFile(base.appendingPathComponent("bad.json")), using: service)
        let after = try Data(contentsOf: service.config)
        precondition(saved == after && !bad.message.contains("SECRET") && !bad.message.isEmpty)

        // An authenticated inbound should never cause a network request.
        let auth = try TxrayProfile(Data(contentsOf: base.appendingPathComponent("auth.json")))
        precondition(auth.authenticated && service.links(auth).first?.passed == false)
    }
}
