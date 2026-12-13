import Foundation

enum HardwareTransport: String, Codable, CaseIterable {
    case bluetooth
    case antPlus = "ant_plus"
    case usb
    case other
}

struct HardwareCapture: Codable, Equatable {
    enum Outcome: String, Codable {
        case advertisementOnly, complete, partial, connectionFailed, timedOut, disconnected
    }

    struct Service: Codable, Equatable {
        struct Characteristic: Codable, Equatable {
            let uuid: String
            let properties: UInt
            var samples: [String]?
        }

        let uuid: String
        var characteristics: [Characteristic] = []
    }

    let advertisedServices: [String]
    let companyID: UInt16?
    var outcome: Outcome = .advertisementOnly
    var services: [Service] = []
}

struct HardwareSupportPackage: Codable, Equatable {
    // Byte limits match the server and bound both the preview and the upload.
    static let modelLimit = 120
    static let firmwareLimit = 80
    static let notesLimit = 2400

    let schemaVersion: Int
    let id: UUID
    let appVersion: String
    let macOS: String
    let transport: HardwareTransport
    let model: String
    let firmware: String?
    let notes: String
    let bluetooth: HardwareCapture?

    init?(transport: HardwareTransport, model: String, firmware: String?, notes: String,
          bluetooth: HardwareCapture?, id: UUID = UUID()) {
        func text(_ input: String, limit: Int, multiline: Bool = false) -> String? {
            let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
            guard (1...limit).contains(value.utf8.count),
                  value.unicodeScalars.allSatisfy({
                      $0.properties.generalCategory != .control || (multiline && ($0 == "\n" || $0 == "\t"))
                  }) else { return nil }
            return value
        }

        guard let model = text(model, limit: Self.modelLimit),
              let notes = text(notes, limit: Self.notesLimit, multiline: true) else { return nil }
        if let firmware, !firmware.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard let value = text(firmware, limit: Self.firmwareLimit) else { return nil }
            self.firmware = value
        } else {
            self.firmware = nil
        }

        let os = ProcessInfo.processInfo.operatingSystemVersion
        schemaVersion = 1
        self.id = id
        appVersion = AppIdentity.version
        macOS = "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"
        self.transport = transport
        self.model = model
        self.notes = notes
        self.bluetooth = transport == .bluetooth ? bluetooth : nil
    }
}

struct HardwareSupportReceipt: Codable, Equatable {
    let ticketID: UUID
}

struct HardwareSupportUpload {
    let server: OnlineServer
    let session: URLSession
    let token: String?

    func send(_ package: HardwareSupportPackage) async throws -> HardwareSupportReceipt {
        let authorization: String
        if let token {
            authorization = token
        } else {
            // Keep the temporary guest outside the app's lobby state.
            let request = try OnlineAccess.guest.request(to: server, username: "", password: "", name: "")
            let guest: OnlineIdentity = try await session.onlineResponse(to: request)
            guard guest.guest, guest.valid else { throw OnlineError.badResponse }
            authorization = guest.token
        }
        var request = server.request("/v1/hardware-support", token: authorization)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(package)
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw OnlineError.badResponse }
        switch http.statusCode {
        case 200, 201:
            guard data.count <= 1024, let receipt = try? JSONDecoder().decode(HardwareSupportReceipt.self, from: data),
                  receipt.ticketID == package.id else { throw OnlineError.badResponse }
            return receipt
        case 401, 403: throw OnlineError.expired
        case 404, 405: throw OnlineError.message("This server version does not accept hardware support tickets.")
        case 409: throw OnlineError.message("This ticket ID already has a different package on the server.")
        case 429: throw OnlineError.message("The server is receiving too many reports. Try again later.")
        case 500...599: throw OnlineError.message("The support server is unavailable. Try again later.")
        default: throw OnlineError.badResponse
        }
    }
}
