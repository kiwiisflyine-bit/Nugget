import Foundation

enum LocalTransferError: LocalizedError {
    case invalidAddress
    case invalidResponse
    case rejected(Int, String)

    var errorDescription: String? {
        switch self {
        case .invalidAddress:
            return "Enter the PC's IP address and a valid port."
        case .invalidResponse:
            return "The PC receiver returned an invalid response."
        case let .rejected(status, message):
            return "The PC rejected the transfer (\(status)): \(message)"
        }
    }
}

actor LocalTransferClient {
    func testConnection(host: String, port: Int, token: String) async throws {
        let url = try makeURL(host: host, port: port, path: "/status")
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue(token, forHTTPHeaderField: "X-Transfer-Token")
        request.timeoutInterval = 15

        let (data, response) = try await URLSession.shared.data(for: request)
        try validate(response, data: data)
    }

    func upload(
        fileURL: URL,
        filename: String,
        host: String,
        port: Int,
        token: String
    ) async throws {
        let url = try makeURL(host: host, port: port, path: "/upload")
        var request = makeUploadRequest(
            url: url,
            filename: filename,
            token: token
        )

        let (data, response) = try await URLSession.shared.upload(
            for: request,
            fromFile: fileURL
        )
        try validate(response, data: data)
    }

    func upload(
        data: Data,
        filename: String,
        host: String,
        port: Int,
        token: String
    ) async throws {
        let temporaryURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension(URL(fileURLWithPath: filename).pathExtension)

        try data.write(to: temporaryURL, options: .atomic)
        defer { try? FileManager.default.removeItem(at: temporaryURL) }

        try await upload(
            fileURL: temporaryURL,
            filename: filename,
            host: host,
            port: port,
            token: token
        )
    }

    private func makeUploadRequest(
        url: URL,
        filename: String,
        token: String
    ) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        request.setValue(token, forHTTPHeaderField: "X-Transfer-Token")
        request.setValue(
            Data(filename.utf8).base64EncodedString(),
            forHTTPHeaderField: "X-Filename-Base64"
        )
        request.timeoutInterval = 3600
        return request
    }

    private func makeURL(host: String, port: Int, path: String) throws -> URL {
        let trimmedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !trimmedHost.isEmpty, (1...65535).contains(port) else {
            throw LocalTransferError.invalidAddress
        }

        let address: String
        if trimmedHost.contains("://") {
            address = trimmedHost
        } else {
            address = "http://\(trimmedHost)"
        }

        guard var components = URLComponents(string: address) else {
            throw LocalTransferError.invalidAddress
        }

        components.port = port
        components.path = path

        guard let url = components.url else {
            throw LocalTransferError.invalidAddress
        }

        return url
    }

    private func validate(_ response: URLResponse, data: Data) throws {
        guard let httpResponse = response as? HTTPURLResponse else {
            throw LocalTransferError.invalidResponse
        }

        guard (200...299).contains(httpResponse.statusCode) else {
            let message = String(data: data, encoding: .utf8) ?? "Unknown error"
            throw LocalTransferError.rejected(httpResponse.statusCode, message)
        }
    }
}
