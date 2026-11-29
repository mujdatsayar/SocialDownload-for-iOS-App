import Foundation
import Photos
import UIKit

enum PhotoLibraryError: LocalizedError {
    case permissionDenied
    case saveFailed(String)

    var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "Galeriye kaydetmek için Fotoğraflar izni gerekiyor."
        case .saveFailed(let msg):
            return "Galeriye kaydedilemedi: \(msg)"
        }
    }
}

enum PhotoLibrarySaver {
    static func saveMedia(at fileURL: URL) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw PhotoLibraryError.permissionDenied
        }

        let ext = fileURL.pathExtension.lowercased()
        let isImage = ["jpg", "jpeg", "png", "webp", "heic"].contains(ext)

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            PHPhotoLibrary.shared().performChanges({
                if isImage, let image = UIImage(contentsOfFile: fileURL.path) {
                    PHAssetChangeRequest.creationRequestForAsset(from: image)
                } else {
                    PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: fileURL)
                }
            }) { success, error in
                if success {
                    continuation.resume()
                } else {
                    continuation.resume(
                        throwing: PhotoLibraryError.saveFailed(error?.localizedDescription ?? "Bilinmeyen hata")
                    )
                }
            }
        }
    }
}
