import CoreFoundation
import Foundation

/// A private rendezvous between the MCP stdio process and a visible app panel.
struct LocalMCPPort {
    typealias Object = [String: Any]
    private static let maxRequest = 32 * 1024
    let directory: URL
    let namespace: String

    struct Endpoint {
        fileprivate let nonce: UUID
        fileprivate let port: CFMessagePort
    }

    private var activeFile: URL { directory.appendingPathComponent("active") }

    private var current: UUID? {
        guard let data = try? Data(contentsOf: activeFile), data.count == 36 else { return nil }
        return UUID(uuidString: String(decoding: data, as: UTF8.self))
    }

    private func channel(_ nonce: UUID) -> CFString { "\(namespace).\(nonce.uuidString)" as CFString }

    func call(_ name: String, arguments: Object) -> Object? {
        guard let nonce = current, let remote = CFMessagePortCreateRemote(nil, channel(nonce)) else { return nil }
        let request: Object = ["name": name, "arguments": arguments,
                               "deadline": ProcessInfo.processInfo.systemUptime + 4]
        guard let raw = try? JSONSerialization.data(withJSONObject: request), raw.count <= Self.maxRequest
        else { return nil }
        var response: Unmanaged<CFData>?
        let status = CFMessagePortSendRequest(remote, 1, raw as CFData, 1, 8, CFRunLoopMode.defaultMode.rawValue, &response)
        let bytes = response?.takeRetainedValue() as Data?
        guard status == kCFMessagePortSuccess, let bytes else { return nil }
        return (try? JSONSerialization.jsonObject(with: bytes)) as? Object
    }

    private final class Relay {
        let handle: @MainActor (Data) -> Data?
        init(handle: @escaping @MainActor (Data) -> Data?) { self.handle = handle }
    }

    @MainActor
    func listen(_ handle: @escaping @MainActor (String, Object) -> Object) throws -> Endpoint {
        let nonce = UUID()
        let relay = Relay { data in
            guard current == nonce, let request = (try? JSONSerialization.jsonObject(with: data)) as? Object,
                  let name = request["name"] as? String, let args = request["arguments"] as? Object,
                  let deadline = request["deadline"] as? Double, deadline >= ProcessInfo.processInfo.systemUptime
            else { return nil }
            return try? JSONSerialization.data(withJSONObject: handle(name, args))
        }
        var context = CFMessagePortContext(version: 0, info: Unmanaged.passUnretained(relay).toOpaque(),
            retain: { pointer in
                guard let pointer else { return nil }
                _ = Unmanaged<Relay>.fromOpaque(pointer).retain()
                return pointer
            }, release: { pointer in
                if let pointer { Unmanaged<Relay>.fromOpaque(pointer).release() }
            }, copyDescription: nil)
        let port = withExtendedLifetime(relay) {
            CFMessagePortCreateLocal(nil, channel(nonce), { _, command, data, pointer in
                guard command == 1, let data, CFDataGetLength(data) <= LocalMCPPort.maxRequest, let pointer
                else { return nil }
                let relay = Unmanaged<Relay>.fromOpaque(pointer).takeUnretainedValue()
                return MainActor.assumeIsolated {
                    guard let reply = relay.handle(data as Data) else { return nil }
                    return Unmanaged.passRetained(reply as CFData)
                }
            }, &context, nil)
        }
        guard let port else { throw CocoaError(.fileWriteUnknown) }
        CFMessagePortSetDispatchQueue(port, .main)
        do {
            try publish(nonce)
        } catch {
            CFMessagePortInvalidate(port)
            throw error
        }
        return Endpoint(nonce: nonce, port: port)
    }

    private func publish(_ nonce: UUID) throws {
        let files = FileManager.default
        try files.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let attrs = try files.attributesOfItem(atPath: directory.path)
        guard attrs[.type] as? FileAttributeType == .typeDirectory,
              attrs[.ownerAccountID] as? UInt32 == getuid(), attrs[.posixPermissions] as? Int == 0o700
        else { throw CocoaError(.fileWriteNoPermission) }
        try Data(nonce.uuidString.utf8).write(to: activeFile, options: .atomic)
    }

    func withdraw(_ endpoint: Endpoint) {
        CFMessagePortInvalidate(endpoint.port)
        if current == endpoint.nonce { try? FileManager.default.removeItem(at: activeFile) }
    }
}
