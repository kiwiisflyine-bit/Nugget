import Foundation
import Photos
import UniformTypeIdentifiers

enum PhotoAssetExporter {
    static func export(_ asset: PHAsset) async throws -> URL {
        let resources = PHAssetResource.assetResources(for: asset)

        let preferredTypes: [PHAssetResourceType]
        if asset.mediaType == .video {
            preferredTypes = [.fullSizeVideo, .video]
        } else {
            preferredTypes = [.fullSizePhoto, .photo, .alternatePhoto]
        }

        guard let resource = preferredTypes.lazy
            .compactMap({ preferredType in
                resources.first { $0.type == preferredType }
            })
            .first
        else {
            throw NSError(
                domain: "NuggetTransfer",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Could not read this photo or video."]
            )
        }

        let fileExtension = resource.originalFilename
            .split(separator: ".")
            .last
            .map(String.init) ?? (asset.mediaType == .video ? "mov" : "jpg")

        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension(fileExtension)

        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true

        try await withCheckedThrowingContinuation {
            (continuation: CheckedContinuation<Void, Error>) in

            PHAssetResourceManager.default().writeData(
                for: resource,
                toFile: destination,
                options: options
            ) { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: ())
                }
            }
        }

        return destination
    }

    static func filename(for asset: PHAsset, fileURL: URL) -> String {
        let prefix = asset.mediaType == .video ? "video" : "photo"
        let date = asset.creationDate ?? Date()
        let timestamp = Int(date.timeIntervalSince1970)
        return "\(prefix)-\(timestamp)-\(UUID().uuidString).\(fileURL.pathExtension)"
    }
}
