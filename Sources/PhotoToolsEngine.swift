import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import PDFKit
import UIKit
import UniformTypeIdentifiers

// MARK: - Tool 6: Batch Image Compress & Resize Engine

enum ImageOutputFormat: String, CaseIterable, Identifiable {
    case jpeg = "JPEG (高相容)"
    case heic = "HEIC (極致省空間)"
    case png = "PNG (無損透明)"
    var id: String { rawValue }

    var utType: UTType {
        switch self {
        case .jpeg: return .jpeg
        case .heic: return .heic
        case .png: return .png
        }
    }

    var fileExtension: String {
        switch self {
        case .jpeg: return "jpg"
        case .heic: return "heic"
        case .png: return "png"
        }
    }
}

enum PhotoBatchEngine {
    static func processBatch(
        urls: [URL],
        scalePercent: Double,
        quality: Double,
        format: ImageOutputFormat,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws -> [URL] {
        guard !urls.isEmpty else {
            throw MediaBoxError.invalidParameters(L("請至少選擇一張圖片"))
        }

        var outputs: [URL] = []
        for (index, url) in urls.enumerated() {
            if Task.isCancelled {
                for u in outputs { try? FileManager.default.removeItem(at: u) }
                throw CancellationError()
            }
            try autoreleasepool {
                guard let img = UIImage(contentsOfFile: url.path) else {
                    throw MediaBoxError.imageLoadFailed
                }

                let targetSize = CGSize(
                    width: max(1, round(img.size.width * scalePercent)),
                    height: max(1, round(img.size.height * scalePercent))
                )

                let rendererFormat = UIGraphicsImageRendererFormat()
                rendererFormat.scale = 1.0
                let renderer = UIGraphicsImageRenderer(size: targetSize, format: rendererFormat)
                let resized = renderer.image { _ in
                    img.draw(in: CGRect(origin: .zero, size: targetSize))
                }

                guard let cgImage = resized.cgImage else {
                    throw MediaBoxError.imageLoadFailed
                }

                let outURL = FileManager.default.temporaryDirectory
                    .appendingPathComponent("PixelBatch-\(index + 1)-\(UUID().uuidString).\(format.fileExtension)")
                guard let dest = CGImageDestinationCreateWithURL(
                    outURL as CFURL, format.utType.identifier as CFString, 1, nil
                ) else {
                    throw MediaBoxError.compositionFailed
                }

                let options: [CFString: Any] = [
                    kCGImageDestinationLossyCompressionQuality: quality
                ]
                CGImageDestinationAddImage(dest, cgImage, options as CFDictionary)
                guard CGImageDestinationFinalize(dest) else {
                    throw MediaBoxError.exportFailed(L("圖片儲存失敗"))
                }

                outputs.append(outURL)
                onProgress(Double(index + 1) / Double(urls.count))
            }
        }
        return outputs
    }
}

// MARK: - Tool 7: Privacy EXIF Inspector & Stripper Engine

struct PhotoMetadataReport {
    var dimensions: String = L("未知")
    var cameraMakeModel: String = L("無相機資訊")
    var dateTimeOriginal: String = L("無拍攝時間")
    var lensInfo: String = L("無鏡頭資訊")
    var gpsCoordinates: String?
    var hasSensitiveMetadata: Bool = false
    var rawSummary: [(String, String)] = []
}

enum PrivacyExifEngine {
    static func inspect(url: URL) -> PhotoMetadataReport {
        var report = PhotoMetadataReport()
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
            return report
        }

        if let w = props[kCGImagePropertyPixelWidth] as? Int,
           let h = props[kCGImagePropertyPixelHeight] as? Int {
            report.dimensions = "\(w) × \(h) px"
            report.rawSummary.append((L("解析度"), report.dimensions))
        }

        if let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            let make = tiff[kCGImagePropertyTIFFMake] as? String ?? ""
            let model = tiff[kCGImagePropertyTIFFModel] as? String ?? ""
            let combined = [make, model].filter { !$0.isEmpty }.joined(separator: " ")
            if !combined.isEmpty {
                report.cameraMakeModel = combined
                report.hasSensitiveMetadata = true
                report.rawSummary.append((L("裝置型號"), combined))
            }
            if let software = tiff[kCGImagePropertyTIFFSoftware] as? String, !software.isEmpty {
                report.rawSummary.append((L("系統/軟體"), software))
            }
        }

        if let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            if let dt = exif[kCGImagePropertyExifDateTimeOriginal] as? String {
                report.dateTimeOriginal = dt
                report.hasSensitiveMetadata = true
                report.rawSummary.append((L("拍攝時間"), dt))
            }
            if let lens = exif[kCGImagePropertyExifLensModel] as? String {
                report.lensInfo = lens
                report.rawSummary.append((L("鏡頭規格"), lens))
            }
            if let iso = (exif[kCGImagePropertyExifISOSpeedRatings] as? [Int])?.first {
                report.rawSummary.append(("ISO", "\(iso)"))
            }
            if let fNum = exif[kCGImagePropertyExifFNumber] as? Double {
                report.rawSummary.append((L("光圈"), String(format: "f/%.1f", fNum)))
            }
        }

        if let gps = props[kCGImagePropertyGPSDictionary] as? [CFString: Any],
           let lat = gps[kCGImagePropertyGPSLatitude] as? Double,
           let lon = gps[kCGImagePropertyGPSLongitude] as? Double {
            let latRef = (gps[kCGImagePropertyGPSLatitudeRef] as? String) ?? "N"
            let lonRef = (gps[kCGImagePropertyGPSLongitudeRef] as? String) ?? "E"
            let coord = String(format: "%.5f° %@, %.5f° %@", lat, latRef, lon, lonRef)
            report.gpsCoordinates = coord
            report.hasSensitiveMetadata = true
            report.rawSummary.insert((L("GPS 精確定位"), coord), at: 0)
        }

        return report
    }

    static func stripMetadata(url: URL) throws -> URL {
        guard let img = UIImage(contentsOfFile: url.path) else {
            throw MediaBoxError.imageLoadFailed
        }

        // Re-rendering pixels onto a fresh CGContext strips all EXIF, GPS, TIFF, and MakerNotes
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        let renderer = UIGraphicsImageRenderer(size: img.size, format: format)
        let cleanImage = renderer.image { _ in
            img.draw(in: CGRect(origin: .zero, size: img.size))
        }

        guard let jpegData = cleanImage.jpegData(compressionQuality: 0.95) else {
            throw MediaBoxError.exportFailed(L("無中繼資料影像編碼失敗"))
        }

        let outURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("PixelClean-\(UUID().uuidString).jpg")
        try jpegData.write(to: outURL)
        return outURL
    }
}

// MARK: - Tool 8: Long Screenshot Stitch & Pixel Watermark Engine

enum StitchDirection: String, CaseIterable, Identifiable {
    case vertical = "垂直長圖拼接"
    case horizontal = "水平橫向拼接"
    var id: String { rawValue }
}

enum PhotoStitchWatermarkEngine {
    static func stitchAndWatermark(
        urls: [URL],
        direction: StitchDirection,
        spacing: CGFloat,
        watermarkText: String,
        watermarkOpacity: Double
    ) throws -> URL {
        let images = urls.compactMap { UIImage(contentsOfFile: $0.path) }
        guard !images.isEmpty else {
            throw MediaBoxError.invalidParameters(L("請至少選擇一張圖片"))
        }

        let canvasSize: CGSize
        var drawRects: [CGRect] = []

        if direction == .vertical {
            let targetWidth = images.map(\.size.width).max() ?? 1080
            var totalHeight: CGFloat = 0
            for (idx, img) in images.enumerated() {
                let scale = targetWidth / max(1, img.size.width)
                let h = img.size.height * scale
                drawRects.append(CGRect(x: 0, y: totalHeight, width: targetWidth, height: h))
                totalHeight += h + (idx < images.count - 1 ? spacing : 0)
            }
            canvasSize = CGSize(width: targetWidth, height: max(1, totalHeight))
        } else {
            let targetHeight = images.map(\.size.height).max() ?? 1080
            var totalWidth: CGFloat = 0
            for (idx, img) in images.enumerated() {
                let scale = targetHeight / max(1, img.size.height)
                let w = img.size.width * scale
                drawRects.append(CGRect(x: totalWidth, y: 0, width: w, height: targetHeight))
                totalWidth += w + (idx < images.count - 1 ? spacing : 0)
            }
            canvasSize = CGSize(width: max(1, totalWidth), height: targetHeight)
        }

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        let renderer = UIGraphicsImageRenderer(size: canvasSize, format: format)
        let stitched = renderer.image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(origin: .zero, size: canvasSize))

            for (img, rect) in zip(images, drawRects) {
                img.draw(in: rect)
            }

            let trimmedWatermark = watermarkText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedWatermark.isEmpty {
                let fontSize = max(22, min(canvasSize.width, canvasSize.height) * 0.032)
                let font = UIFont.monospacedSystemFont(ofSize: fontSize, weight: .bold)
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: font,
                    .foregroundColor: UIColor.white.withAlphaComponent(watermarkOpacity)
                ]
                let nsText = trimmedWatermark as NSString
                let textSize = nsText.size(withAttributes: attrs)
                let padX: CGFloat = fontSize * 0.65
                let padY: CGFloat = fontSize * 0.35
                let margin: CGFloat = fontSize * 0.8

                let badgeRect = CGRect(
                    x: canvasSize.width - textSize.width - padX * 2 - margin,
                    y: canvasSize.height - textSize.height - padY * 2 - margin,
                    width: textSize.width + padX * 2,
                    height: textSize.height + padY * 2
                )

                UIColor.black.withAlphaComponent(watermarkOpacity * 0.65).setFill()
                let badgePath = UIBezierPath(roundedRect: badgeRect, cornerRadius: 8)
                badgePath.fill()

                nsText.draw(
                    at: CGPoint(x: badgeRect.minX + padX, y: badgeRect.minY + padY),
                    withAttributes: attrs
                )
            }
        }

        guard let jpegData = stitched.jpegData(compressionQuality: 0.92) else {
            throw MediaBoxError.exportFailed(L("長圖合成失敗"))
        }

        let outURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("PixelStitch-\(UUID().uuidString).jpg")
        try jpegData.write(to: outURL)
        return outURL
    }
}

// MARK: - Tool 9: Images to PDF & Document Scan Enhancement Engine

enum PDFPagePreset: String, CaseIterable, Identifiable {
    case a4Fit = "A4 標準文件 (白邊留白)"
    case fullBleed = "原圖滿版 (無白邊)"
    var id: String { rawValue }
}

enum ImagesToPDFEngine {
    static func createPDF(
        urls: [URL],
        preset: PDFPagePreset,
        scanEnhance: Bool
    ) throws -> URL {
        let images = urls.compactMap { UIImage(contentsOfFile: $0.path) }
        guard !images.isEmpty else {
            throw MediaBoxError.invalidParameters(L("請至少選擇一張圖片"))
        }

        let pdfData = NSMutableData()
        UIGraphicsBeginPDFContextToData(pdfData, .zero, [
            kCGPDFContextCreator as String: "B2nd PixelBox"
        ])

        let a4Bounds = CGRect(x: 0, y: 0, width: 595.2, height: 841.8) // 72 DPI A4

        for rawImg in images {
            let img = scanEnhance ? applyScanContrast(rawImg) : rawImg
            switch preset {
            case .a4Fit:
                UIGraphicsBeginPDFPageWithInfo(a4Bounds, nil)
                let margin: CGFloat = 28
                let printable = a4Bounds.insetBy(dx: margin, dy: margin)
                let scale = min(
                    printable.width / max(1, img.size.width),
                    printable.height / max(1, img.size.height)
                )
                let w = img.size.width * scale
                let h = img.size.height * scale
                let drawRect = CGRect(
                    x: a4Bounds.midX - w / 2,
                    y: a4Bounds.midY - h / 2,
                    width: w,
                    height: h
                )
                img.draw(in: drawRect)

            case .fullBleed:
                let pageRect = CGRect(origin: .zero, size: img.size)
                UIGraphicsBeginPDFPageWithInfo(pageRect, nil)
                img.draw(in: pageRect)
            }
        }

        UIGraphicsEndPDFContext()

        let outURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("PixelScan-\(UUID().uuidString).pdf")
        try pdfData.write(to: outURL, options: .atomic)
        return outURL
    }

    private static func applyScanContrast(_ image: UIImage) -> UIImage {
        guard let ciImage = CIImage(image: image),
              let filter = CIFilter(name: "CIColorControls") else {
            return image
        }
        filter.setValue(ciImage, forKey: kCIInputImageKey)
        filter.setValue(1.25, forKey: kCIInputContrastKey)
        filter.setValue(0.05, forKey: kCIInputBrightnessKey)
        filter.setValue(0.85, forKey: kCIInputSaturationKey)

        let context = CIContext()
        guard let output = filter.outputImage,
              let cgImg = context.createCGImage(output, from: output.extent) else {
            return image
        }
        return UIImage(cgImage: cgImg)
    }
}
