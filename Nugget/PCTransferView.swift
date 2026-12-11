import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct PCTransferView: View {
    @AppStorage("transfer.mode") private var mode = "manual"
    @AppStorage("transfer.host") private var host = ""
    @AppStorage("transfer.port") private var portText = "8000"
    @AppStorage("transfer.token") private var token = ""

    @State private var selectedPhotos: [PhotosPickerItem] = []
    @State private var selectedFiles: [URL] = []
    @State private var showFileImporter = false
    @State private var isTransferring = false
    @State private var statusMessage = ""

    private let client = LocalTransferClient()

    private var port: Int? {
        Int(portText)
    }

    var body: some View {
        Form {
            Section("Transfer mode") {
                Picker("Mode", selection: $mode) {
                    Text("Manual").tag("manual")
                    Text("Automatic").tag("automatic")
                }
                .pickerStyle(.segmented)
                .onChange(of: mode) { _, _ in
                    updateAutomaticTransfer()
                }

                Text(mode == "automatic"
                     ? "Transfers accessible photos and videos while Nugget is open. iOS may pause transfers in the background."
                     : "Choose Photos or Files items, then tap Transfer.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("PC receiver") {
                TextField("PC IP address", text: $host)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                TextField("Port", text: $portText)
                    .keyboardType(.numberPad)

                SecureField("Pairing token", text: $token)

                Button("Test connection") {
                    Task { await testConnection() }
                }
                .disabled(isTransferring)

                Text("Use the PC's local IP address, for example 192.168.1.25. Nugget and the PC must be on the same Wi-Fi.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if mode == "manual" {
                Section("Photos and videos") {
                    PhotosPicker(
                        selection: $selectedPhotos,
                        maxSelectionCount: 50,
                        matching: .any(of: [.images, .videos])
                    ) {
                        Label("Select photos or videos", systemImage: "photo.on.rectangle")
                    }

                    Text("\(selectedPhotos.count) selected")
                        .foregroundStyle(.secondary)

                    Button("Transfer selected Photos items") {
                        Task { await transferPhotos() }
                    }
                    .disabled(selectedPhotos.isEmpty || isTransferring)
                }

                Section("Files app") {
                    Button {
                        showFileImporter = true
                    } label: {
                        Label("Choose files", systemImage: "folder")
                    }
                    .disabled(isTransferring)

                    Text("\(selectedFiles.count) selected")
                        .foregroundStyle(.secondary)

                    Button("Transfer selected files") {
                        Task { await transferFiles() }
                    }
                    .disabled(selectedFiles.isEmpty || isTransferring)
                }
            } else {
                Section("Automatic Photos transfer") {
                    Text("Automatic transfer needs Photos access. iOS may offer full or limited access. Nugget transfers only items that Photos makes available to it.")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Button("Enable and scan Photos now") {
                        Task {
                            await AutomaticPhotoTransfer.shared.update(isForeground: true)
                            statusMessage = "Automatic transfer started. Keep Nugget open while it runs."
                        }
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
            switch result {
            case .success(let urls):
                selectedFiles = urls
            case .failure(let error):
                statusMessage = error.localizedDescription
            }
        }
        .onChange(of: host) { _, _ in updateAutomaticTransfer() }
        .onChange(of: portText) { _, _ in updateAutomaticTransfer() }
        .onChange(of: token) { _, _ in updateAutomaticTransfer() }
        .onDisappear {
            Task {
                await AutomaticPhotoTransfer.shared.update(isForeground: false)
            }
        }
    }

    private func updateAutomaticTransfer() {
        guard mode == "automatic" else { return }
        Task {
            await AutomaticPhotoTransfer.shared.update(isForeground: true)
        }
    }

    private func testConnection() async {
        guard let port else {
            statusMessage = "Enter a valid port."
            return
        }

        isTransferring = true
        defer { isTransferring = false }

        do {
            try await client.testConnection(host: host, port: port, token: token)
            statusMessage = "Connected to the PC receiver."
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    private func transferPhotos() async {
        guard let port else {
            statusMessage = "Enter a valid port."
            return
        }

        isTransferring = true
        defer { isTransferring = false }

        do {
            for (index, item) in selectedPhotos.enumerated() {
                statusMessage = "Loading item \(index + 1) of \(selectedPhotos.count)..."

                guard let data = try await item.loadTransferable(type: Data.self) else {
                    throw NSError(
                        domain: "NuggetTransfer",
                        code: 2,
                        userInfo: [NSLocalizedDescriptionKey: "Could not load a selected Photos item."]
                    )
                }

                let fileExtension = item.supportedContentTypes.first?
                    .preferredFilenameExtension ?? "dat"
                let filename = "photo-\(UUID().uuidString).\(fileExtension)"

                statusMessage = "Transferring item \(index + 1) of \(selectedPhotos.count)..."
                try await client.upload(
                    data: data,
                    filename: filename,
                    host: host,
                    port: port,
                    token: token
                )
            }

            statusMessage = "Selected Photos items transferred."
            selectedPhotos = []
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    private func transferFiles() async {
        guard let port else {
            statusMessage = "Enter a valid port."
            return
        }

        isTransferring = true
        defer { isTransferring = false }

        do {
            for (index, url) in selectedFiles.enumerated() {
                statusMessage = "Transferring file \(index + 1) of \(selectedFiles.count)..."

                let hasAccess = url.startAccessingSecurityScopedResource()
                defer {
                    if hasAccess {
                        url.stopAccessingSecurityScopedResource()
                    }
                }

                try await client.upload(
                    fileURL: url,
                    filename: url.lastPathComponent,
                    host: host,
                    port: port,
                    token: token
                )
            }

            statusMessage = "Selected Files items transferred."
            selectedFiles = []
        } catch {
            statusMessage = error.localizedDescription
        }
    }
}
