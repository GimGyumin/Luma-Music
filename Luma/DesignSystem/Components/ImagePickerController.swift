// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import ImageIO
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Presents the system photo picker for library sources and `UIImagePickerController` for the
/// camera, and reports one picked image (or a cancel) back to SwiftUI.
struct ImagePickerController: UIViewControllerRepresentable {
    let sourceType: UIImagePickerController.SourceType
    /// UIImagePickerController's built-in square crop is clunky — callers that crop themselves pass `false`.
    var allowsEditing: Bool = true
    let onPick: (UIImage) -> Void
    let onCancel: () -> Void

    init(
        sourceType: UIImagePickerController.SourceType = .photoLibrary,
        allowsEditing: Bool = true,
        onPick: @escaping (UIImage) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.onPick = onPick
        self.onCancel = onCancel
        self.sourceType = sourceType
        self.allowsEditing = allowsEditing
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onPick: onPick, onCancel: onCancel)
    }

    func makeUIViewController(context: Context) -> UIViewController {
        let delegate = context.coordinator
        guard picksFromLibrary else { return cameraController(delegate: delegate) }
        return libraryController(delegate: delegate)
    }

    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {}

    /// Library sources go through PHPicker, which needs no photo-library permission.
    private var picksFromLibrary: Bool {
        switch sourceType {
        case .photoLibrary, .savedPhotosAlbum: true
        default: false
        }
    }

    private func libraryController(delegate: Coordinator) -> PHPickerViewController {
        var options = PHPickerConfiguration()
        options.selectionLimit = 1
        options.filter = .images
        options.preferredAssetRepresentationMode = .current

        let controller = PHPickerViewController(configuration: options)
        controller.delegate = delegate
        return controller
    }

    private func cameraController(delegate: Coordinator) -> UIImagePickerController {
        let controller = UIImagePickerController()
        controller.sourceType = sourceType
        controller.allowsEditing = allowsEditing
        controller.delegate = delegate
        return controller
    }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate, PHPickerViewControllerDelegate {
        let onPick: (UIImage) -> Void
        let onCancel: () -> Void

        init(onPick: @escaping (UIImage) -> Void, onCancel: @escaping () -> Void) {
            self.onPick = onPick
            self.onCancel = onCancel
        }

        // MARK: Camera

        func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            // Prefer the user's edit when editing was allowed, otherwise take the original capture.
            let captured = (info[.editedImage] as? UIImage) ?? (info[.originalImage] as? UIImage)
            if let captured {
                onPick(captured)
            }
            picker.dismiss(animated: true)
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            reportCancel(dismissing: picker)
        }

        // MARK: Photo library

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            guard let provider = results.first?.itemProvider,
                  provider.canLoadObject(ofClass: UIImage.self)
            else {
                reportCancel(dismissing: picker)
                return
            }

            // Library photos can be 48 MP HEICs; a full decode briefly needs ~190 MB, enough to get
            // the app terminated while the picker is still animating away. The crop screen never
            // needs more than ~1024 px, so ask for the raw bytes and downsample them on the
            // provider's own background queue.
            provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { [onPick, onCancel, weak picker] bytes, _ in
                guard let bytes, let downsampled = Self.downsampledImage(from: bytes) else {
                    // No raw bytes on offer (for example an iCloud asset that is streamed in):
                    // fall back to loading the image object directly.
                    provider.loadObject(ofClass: UIImage.self) { [onPick, onCancel] loaded, _ in
                        let fallbackImage = loaded as? UIImage
                        DispatchQueue.main.async {
                            if let fallbackImage {
                                onPick(fallbackImage)
                            } else {
                                onCancel()
                            }
                            picker?.dismiss(animated: true)
                        }
                    }
                    return
                }
                DispatchQueue.main.async {
                    onPick(downsampled)
                    picker?.dismiss(animated: true)
                }
            }
        }

        private func reportCancel(dismissing controller: UIViewController) {
            onCancel()
            controller.dismiss(animated: true)
        }

        /// Decodes at most `maxPixelSize` on the longest side through ImageIO, applying the EXIF
        /// orientation. `nonisolated` because the item provider calls back on its own queue.
        private nonisolated static func downsampledImage(from data: Data, maxPixelSize: Int = 2_048) -> UIImage? {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
            let decodeOptions: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
                kCGImageSourceShouldCacheImmediately: true,
            ]
            guard let decoded = CGImageSourceCreateThumbnailAtIndex(source, 0, decodeOptions as CFDictionary) else {
                return nil
            }
            return UIImage(cgImage: decoded)
        }
    }
}
