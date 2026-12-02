import AppKit.NSImage
import Foundation
import ImageIO

struct ImageDimensions: Equatable, Sendable {
  let width: Int
  let height: Int

  init(width: Int, height: Int) {
    self.width = width
    self.height = height
  }

  init?(data: Data) {
    let options = [kCGImageSourceShouldCache: false] as CFDictionary
    guard let source = CGImageSourceCreateWithData(data as CFData, options),
          let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
          let width = properties[kCGImagePropertyPixelWidth] as? NSNumber,
          let height = properties[kCGImagePropertyPixelHeight] as? NSNumber,
          width.intValue > 0,
          height.intValue > 0 else {
      return nil
    }

    self.width = width.intValue
    self.height = height.intValue
  }

  var displayValue: String { "\(width)×\(height)" }
}

// Based on https://stackoverflow.com/questions/73062803/resizing-nsimage-keeping-aspect-ratio-reducing-the-image-size-while-trying-to-sc.
extension NSImage {
  static func downsampled(data: Data, to targetSize: NSSize) -> NSImage? {
    guard let sourceImage = NSImage(data: data) else {
      return nil
    }

    let ratio = min(targetSize.width / sourceImage.size.width, targetSize.height / sourceImage.size.height)
    guard ratio < 1 else {
      return sourceImage
    }

    guard let cgImage = downsampledCGImage(data: data, to: targetSize) else {
      return nil
    }

    return NSImage(
      cgImage: cgImage,
      size: NSSize(width: sourceImage.size.width * ratio, height: sourceImage.size.height * ratio)
    )
  }

  static func downsampledCGImage(data: Data, to targetSize: NSSize) -> CGImage? {
    let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
    guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions) else {
      return nil
    }

    let maxPixelSize = thumbnailMaxPixelSize(source: source, targetSize: targetSize)
    guard maxPixelSize > 0 else {
      return nil
    }

    let options = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceShouldCacheImmediately: true,
      kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
    ] as CFDictionary

    return CGImageSourceCreateThumbnailAtIndex(source, 0, options)
  }

  // Preserve point size of Retina TIFFs without constructing a full-size NSImage.
  static func thumbnailPointSize(data: Data, thumbnail: CGImage, limit: NSSize) -> NSSize {
    let fallback = NSSize(width: thumbnail.width, height: thumbnail.height)
    let options = [kCGImageSourceShouldCache: false] as CFDictionary
    guard let source = CGImageSourceCreateWithData(data as CFData, options),
          let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
          let pixelsWide = properties[kCGImagePropertyPixelWidth] as? CGFloat,
          let pixelsHigh = properties[kCGImagePropertyPixelHeight] as? CGFloat else { return fallback }
    let dpiX = properties[kCGImagePropertyDPIWidth] as? CGFloat ?? 72
    let dpiY = properties[kCGImagePropertyDPIHeight] as? CGFloat ?? 72
    guard dpiX > 0, dpiY > 0, pixelsWide > 0, pixelsHigh > 0 else { return fallback }
    var width = pixelsWide * 72 / dpiX
    var height = pixelsHigh * 72 / dpiY
    if (5...8).contains(properties[kCGImagePropertyOrientation] as? Int ?? 1) { swap(&width, &height) }
    let scale = min(1, limit.width / width, limit.height / height)
    return NSSize(width: width * scale, height: height * scale)
  }

  private static func thumbnailMaxPixelSize(source: CGImageSource, targetSize: NSSize) -> Int {
    guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
          let width = properties[kCGImagePropertyPixelWidth] as? CGFloat,
          let height = properties[kCGImagePropertyPixelHeight] as? CGFloat,
          width > 0,
          height > 0 else {
      return Int(max(targetSize.width, targetSize.height).rounded(.down))
    }

    let ratio = min(targetSize.width / width, targetSize.height / height)
    guard ratio < 1 else {
      return Int(max(width, height).rounded(.up))
    }

    return Int(max(width * ratio, height * ratio).rounded(.up))
  }

  func resized(to newSize: NSSize) -> NSImage {
    let ratioX = newSize.width / size.width
    let ratioY = newSize.height / size.height
    let ratio = ratioX < ratioY ? ratioX : ratioY
    let newHeight = size.height * ratio
    let newWidth = size.width * ratio
    let newSize = NSSize(width: newWidth, height: newHeight)

    // Don't attempt to size up.
    if newSize.height >= size.height {
      return self
    }

    return NSImage(size: newSize, flipped: false) { destRect in
      if let context = NSGraphicsContext.current {
        context.imageInterpolation = .high
        self.draw(in: destRect, from: NSRect.zero, operation: .copy, fraction: 1)
      }

      return true
    }
  }
}
