import Foundation
import Photos

@MainActor
final class AutomaticPhotoTransfer: NSObject, PHPhotoLibraryChangeObserver {
    static let shared = AutomaticPhotoTransfer()

    private let client = LocalTransferClient()
    private var isObserving = false
    private var isScanning = false
    private var isForeground = false

    private let modeKey = "transfer.mode"
    private let hostKey = "transfer.host"
    private let portKey = "transfer.port"
    private let tokenKey = "transfer.token"
    private let completedAssetsKey = "transfer.completedPhotoAssetIDs"

    private override init() {
        super.init()
    }

    func update(isForeground: Bool) async {
        self.isForeground = isForeground

        let defaults = UserDefaults.standard
        let automaticMode = defaults.string(forKey: modeKey) == "automatic"
        let host = defaults.string(forKey: hostKey) ?? ""
        let port = Int(defaults.string(forKey: portKey) ?? "") ?? 0
        let token = defaults.string(forKey: tokenKey) ?? ""

        guard isForeground, automaticMode,
              !host.isEmpty, (1...65535).contains(port), !token.isEmpty else {
            stopObserving()
            return
        }

        let status = await requestPhotoAuthorization()
        guard status == .authorized || status == .limited else {
            stopObserving()
            return
        }

        if !isObserving {
            PHPhotoLibrary.shared().register(self)
            isObserving = true
        }

        await scanAndTransfer()
    }

    nonisolated func photoLibraryDidChange(_ changeInstance: PHChange) {
        Task { @MainActor [weak self] in
            guard let self, self.isForeground else { return }
            await self.scanAndTransfer()
        }
    }

    private func requestPhotoAuthorization() async -> PHAuthorizationStatus {
        let current = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard current == .notDetermined else { return current }

        return await withCheckedContinuation { continuation in
            PHPhotoLibrary.requestAuthorization(for: .readWrite) { status in
                continuation.resume(returning: status)
            }
        }
    }

    private func stopObserving() {
        guard isObserving else { return }
        PHPhotoLibrary.shared().unregisterChangeObserver(self)
        isObserving = false
    }

    private func scanAndTransfer() async {
        guard !isScanning, isForeground else { return }

        let defaults = UserDefaults.standard
        let host = defaults.string(forKey: hostKey) ?? ""
        let port = Int(defaults.string(forKey: portKey) ?? "") ?? 0
        let token = defaults.string(forKey: tokenKey) ?? ""

        guard !host.isEmpty, (1...65535).contains(port), !token.isEmpty else {
            return
        }

        isScanning = true
        defer { isScanning = false }

        let options = PHFetchOptions()
        options.sortDescriptors = [
            NSSortDescriptor(key: "creationDate", ascending: true)
        ]

        let assets = PHAsset.fetchAssets(with: options)
        var completedIDs = Set(defaults.stringArray(forKey: completedAssetsKey) ?? [])

        for index in 0..<assets.count {
            guard isForeground else { return }

            let asset = assets.object(at: index)
            guard asset.mediaType == .image || asset.mediaType == .video else {
                continue
            }
            guard !completedIDs.contains(asset.localIdentifier) else {
                continue
            }

            do {
                let fileURL = try await PhotoAssetExporter.export(asset)
                defer { try? FileManager.default.removeItem(at: fileURL) }

                let filename = PhotoAssetExporter.filename(for: asset, fileURL: fileURL)
                try await client.upload(
                    fileURL: fileURL,
                    filename: filename,
                    host: host,
                    port: port,
                    token: token
                )

                completedIDs.insert(asset.localIdentifier)
                defaults.set(Array(completedIDs), forKey: completedAssetsKey)
            } catch {
                // Leave it unmarked so a later scan can retry.
                print("Automatic photo transfer failed: \(error.localizedDescription)")
            }
        }
    }
}
