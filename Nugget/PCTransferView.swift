import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

struct PCTransferView: View {
    @State private var host = UserDefaults.standard.string(
        forKey: "transfer.host"
    ) ?? ""

    @State private var portText = UserDefaults.standard.string(
        forKey: "transfer.port"
    ) ?? "8000"

    @State private var token = UserDefaults.standard.string(
        forKey: "transfer.token"
    ) ?? ""

    @State private var selectedPhotos: [PhotosPickerItem] = []
    @State private var selectedFileURLs: [URL] = []

    @State private var showFileImporter = false
    @State private var isTransferring = false
    @State private var statusMessage = ""

    private let transferClient = LocalTransferClient()

    var body: some View {
        Form {
            Section("PC Receiver") {
                TextField("PC IP address", text: $host)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                TextField("Port", text: $portText)
                    .keyboardType(.numberPad)

                SecureField("Pairing token", text: $token)

                Button("Test Connection") {
                    Task { await testConnection() }
                }
                .disabled(isTransferring)

                Text("Example: 192.168.1.25")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Photos and Videos") {
                PhotosPicker(
                    selection: $selectedPhotos,
                    maxSelectionCount: 50,
                    matching: .any(of: [.images, .videos]),
                    photoLibrary: .shared()
                ) {
                    Label("Select Photos", systemImage: "photo.on.rectangle")
                }

                Text("\(selectedPhotos.count) selected")
                    .foregroundStyle(.secondary)

                if !selectedPhotos.isEmpty {
                    Button("Transfer Photos") {
                        Task { await transferPhotos() }
                    }
                    .disabled(isTransferring)
                }
            }

            Section("Files") {
                Button {
                    showFileImporter = true
                } label: {
                    Label("Select Files", systemImage: "folder")
                }
                .disabled(isTransferring)

                Text("\(selectedFileURLs.count) selected")
                    .foregroundStyle(.secondary)

                if !selectedFileURLs.isEmpty {
                    Button("Transfer Files") {
                        Task { await transferFiles() }
                    }
                    .disabled(isTransferring)
                }
            }

            if isTransferring {
                Section {
                    ProgressView()
                }
            }

            if !statusMessage.isEmpty {
                Section("Status") {
                    Text(statusMessage)
                }
            }
        }
        .navigationTitle("Transfer to PC")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.item],
            allowsMultipleSelection: true
        ) { result in
            if case .success(let urls) = result {
                selectedFileURLs = urls
            }
        }
    }

    private var port: Int? {
        Int(portText)
    }

    private func saveSettings() {
        UserDefaults.standard.set(host, forKey: "transfer.host")
        UserDefaults.standard.set(portText, forKey: "transfer.port")
        UserDefaults.standard.set(token, forKey: "transfer.token")
    }

    private func testConnection() async {
        saveSettings()

        guard let port else {
            await updateStatus("Enter a valid port.")
            return
        }

        isTransferring = true
        defer { isTransferring = false }

        do {
            try await transferClient.ping(host: host, port: port, token: token)
            await updateStatus("Connected to the PC.")
        } catch {
            await updateStatus(error.localizedDescription)
        }
    }

    private func transferPhotos() async {
        saveSettings()

        guard let port else {
            await updateStatus("Enter a valid port.")
            return
        }

        isTransferring = true
        defer { isTransferring = false }

        do {
            for (index, item) in selectedPhotos.enumerated() {
                await updateStatus(
                    "Loading photo \(index + 1)/\(selectedPhotos.count)..."
                )

                guard let data = try await item.loadTransferable(type: Data.self) else {
                    await updateStatus("One selected photo could not be loaded.")
                    continue
                }

                let preferredType = item.supportedContentTypes.first
                let extensionName = preferredType?.preferredFilenameExtension ?? "dat"

                let filename =
                    "photo-\(index + 1)-\(UUID().uuidString).\(extensionName)"

                await updateStatus(
                    "Uploading photo \(index + 1)/\(selectedPhotos.count)..."
                )

                try await transferClient.upload(
                    data: data,
                    filename: filename,
                    host: host,
                    port: port,
                    token: token
                )
            }

            await updateStatus("Photos transferred.")
        } catch {
            await updateStatus(error.localizedDescription)
        }
    }

    private func transferFiles() async {
        saveSettings()

        guard let port else {
            await updateStatus("Enter a valid port.")
            return
        }

        isTransferring = true
        defer { isTransferring = false }

        do {
            for (index, url) in selectedFileURLs.enumerated() {
                let accessed = url.startAccessingSecurityScopedResource()
                defer {
                    if accessed {
                        url.stopAccessingSecurityScopedResource()
                    }
                }

                await updateStatus(
                    "Uploading file \(index + 1)/\(selectedFileURLs.count)..."
                )

                let data = try Data(contentsOf: url)

                try await transferClient.upload(
                    data: data,
                    filename: url.lastPathComponent,
                    host: host,
                    port: port,
                    token: token
                )
            }

            await updateStatus("Files transferred.")
        } catch {
            await updateStatus(error.localizedDescription)
        }
    }

    @MainActor
    private func updateStatus(_ message: String) {
        statusMessage = message
    }
}
