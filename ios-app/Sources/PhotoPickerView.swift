import SwiftUI
import PhotosUI
import UIKit

/// Trình chọn ảnh chuẩn iOS 15+ (PHPickerViewController) dùng cho Avatar, Ảnh bìa, Gửi ảnh Chat & Đăng bài.
struct ImagePickerSheet: UIViewControllerRepresentable {
    let onPicked: (UIImage) -> Void
    @Environment(\.presentationMode) private var presentationMode

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var config = PHPickerConfiguration(photoLibrary: .shared())
        config.filter = .images
        config.selectionLimit = 1
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: PHPickerViewController, context: Context) {}

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let parent: ImagePickerSheet
        init(_ parent: ImagePickerSheet) { self.parent = parent }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            parent.presentationMode.wrappedValue.dismiss()
            guard let provider = results.first?.itemProvider,
                  provider.canLoadObject(ofClass: UIImage.self) else { return }
            provider.loadObject(ofClass: UIImage.self) { object, _ in
                if let img = object as? UIImage {
                    DispatchQueue.main.async {
                        self.parent.onPicked(img)
                    }
                }
            }
        }
    }
}

extension UIImage {
    /// Nén & thu gọn ảnh về kích thước hợp lý (<= 1080px, JPEG 0.78) để upload cực nhanh.
    func resizedBase64JPEG(maxDimension: CGFloat = 1080, quality: CGFloat = 0.78) -> String? {
        let maxSide = max(size.width, size.height)
        let targetImage: UIImage
        if maxSide > maxDimension {
            let scale = maxDimension / maxSide
            let newSize = CGSize(width: size.width * scale, height: size.height * scale)
            let renderer = UIGraphicsImageRenderer(size: newSize)
            targetImage = renderer.image { _ in
                self.draw(in: CGRect(origin: .zero, size: newSize))
            }
        } else {
            targetImage = self
        }
        return targetImage.jpegData(compressionQuality: quality)?.base64EncodedString()
    }
}
