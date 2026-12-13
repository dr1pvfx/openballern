import Foundation
import CoreFoundation

/// Local IPC shared by stdio MCP tools that act on an explicitly open app view.
/// Only a nonce lives on disk. Requests and replies stay in memory.
struct LocalToolPort {
    typealias Object = [String: Any]
    let directory: URL
    let channelPrefix: String
    let inactive: String
    let timeout: String
    private var endpoint: URL { directory.appendingPathComponent("active") }
    private static let maxRequest = 32 * 1024

    static func failure(_ text: String) -> Object {
        ["isError": true, "content": [["type": "text", "text": text]]]
    }

    static func success(_ value: Object, image: Data? = nil) -> Object {
        guard let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]) else {
            return failure("Unable to encode the tool response.")
        }
        var content = [["type": "text", "text": String(decoding: data, as: UTF8.self)]]
        if let image {
            content.append(["type": "image", "mimeType": "image/png", "data": image.base64EncodedString()])
        }
        return ["isError": false, "content": content, "structuredContent": value]
    }

    private func channel(_ nonce: UUID) -> CFString {
        "\(channelPrefix).\(nonce.uuidString)" as CFString
    }

    var current: UUID? {
        guard let bytes = try? Data(contentsOf: endpoint), bytes.count == 36 else { return nil }
        return UUID(uuidString: String(decoding: bytes, as: UTF8.self))
    }

    func publish(_ nonce: UUID) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let attrs = try fm.attributesOfItem(atPath: directory.path)
        guard attrs[.type] as? FileAttributeType == .typeDirectory,
              attrs[.ownerAccountID] as? UInt32 == getuid(), attrs[.posixPermissions] as? Int == 0o700
        else { throw CocoaError(.fileWriteNoPermission) }
        try Data(nonce.uuidString.utf8).write(to: endpoint, options: .atomic)
    }

    func withdraw(_ nonce: UUID) {
        if current == nonce { try? FileManager.default.removeItem(at: endpoint) }
    }

    func call(_ name: String, arguments: Object) -> Object {
        guard let nonce = current, let remote = CFMessagePortCreateRemote(nil, channel(nonce)) else {
            return Self.failure(inactive)
        }
        let request: Object = ["name": name, "arguments": arguments, "deadline": ProcessInfo.processInfo.systemUptime + 4]
        guard let raw = try? JSONSerialization.data(withJSONObject: request), raw.count <= Self.maxRequest else {
            return Self.failure("Use a smaller patch.")
        }
        var response: Unmanaged<CFData>?
        let status = CFMessagePortSendRequest(remote, 1, raw as CFData, 1, 8, CFRunLoopMode.defaultMode.rawValue, &response)
        let bytes = response?.takeRetainedValue() as Data?
        guard status == kCFMessagePortSuccess, let bytes,
              let value = try? JSONSerialization.jsonObject(with: bytes) as? Object else {
            return Self.failure(timeout)
        }
        return value
    }

    // A listener holds its handler until invalidation. The handler must
    // capture the SwiftUI session weakly.
    private final class Relay {
        let handle: @MainActor (String, Object) -> Object
        init(_ handle: @escaping @MainActor (String, Object) -> Object) { self.handle = handle }
    }

    @MainActor func listen(nonce: UUID, handle: @escaping @MainActor (String, Object) -> Object) -> CFMessagePort? {
        let relay = Relay(handle)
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
                guard command == 1, let data, CFDataGetLength(data) <= LocalToolPort.maxRequest, let pointer
                else { return nil }
                let relay = Unmanaged<Relay>.fromOpaque(pointer).takeUnretainedValue()
                return MainActor.assumeIsolated {
                    guard let request = try? JSONSerialization.jsonObject(with: data as Data) as? Object,
                          let name = request["name"] as? String, let args = request["arguments"] as? Object,
                          let deadline = request["deadline"] as? Double, deadline >= ProcessInfo.processInfo.systemUptime,
                          let reply = try? JSONSerialization.data(withJSONObject: relay.handle(name, args))
                    else { return nil }
                    return Unmanaged.passRetained(reply as CFData)
                }
            }, &context, nil)
        }
        if let port { CFMessagePortSetDispatchQueue(port, .main) }
        return port
    }
}
