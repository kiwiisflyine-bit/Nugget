import Foundation

enum LocalTransferError: LocalizedError {
    case invalidAddress
    case serverRejected(Int, String)
    case missingData

    var errorDescription: String? {
        switch self {
        case .invalidAddress:
            return "The PC address or port is invalid."
        case .serverRejected(let code, let message):
            return "PC rejected upload (\(code)): \(message)"
        case .missingData:
            return "The selected item could not be read."
        }
    }
}

actor LocalTransferClient {
    func ping(host: String, port: Int, token: String) async throws {
        let endpoint = try makeEndpoint(host: host, port: port, path: "/status")
        var request = URLRequest(url: endpoint)
        request.httpMethod = "GET"
        request.setValue(token, forHTTPHeaderField: "X-Transfer-Token")

        let (_, response) = try await URLSession.shared.data(for: request)
        try validate(response)
    }

    func upload(
        data: Data,
        filename: String,
        host: String,
        port: Int,
        token: String
    ) async throws {
        let endpoint = try makeEndpoint(host: host, port: port, path: "/upload")

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.httpBody = data
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        request.setValue(token, forHTTPHeaderField: "X-Transfer-Token")
        request.setValue(
            filename.data(using: .utf8)?.base64EncodedString(),
            forHTTPHeaderField: "X-Filename-Base64"
        )
        request.timeoutInterval = 3600

        let (responseData, response) = try await URLSession.shared.data(for: request)

        guard let httpResponse = response as? HTTPURLResponse else {
            throw LocalTransferError.invalidAddress
        }

        guard (200...299).contains(httpResponse.statusCode) else {
            let message = String(data: responseData, encoding: .utf8) ?? "Unknown error"
            throw LocalTransferError.serverRejected(httpResponse.statusCode, message)
        }
    }

    private func makeEndpoint(host: String, port: Int, path: String) throws -> URL {
        var address = host.trimmingCharacters(in: .whitespacesAndNewlines)

        if address.contains("://") {
            address = address.components(separatedBy: "://").last ?? address
        }

        address = address
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            .replacingOccurrences(of: "/", with: "")

        guard !address.isEmpty, (1...65535).contains(port),
              let url = URL(string: "http://\(address):\(port)\(path)") else {
            throw LocalTransferError.invalidAddress
        }

        return url
    }

    private func validate(_ response: URLResponse) throws {
        guard let httpResponse = response as? HTTPURLResponse else {
            throw LocalTransferError.invalidAddress
        }

        guard (200...299).contains(httpResponse.statusCode) else {
            throw LocalTransferError.serverRejected(
                httpResponse.statusCode,
                "The PC receiver is unavailable."
            )
        }
    }
}
