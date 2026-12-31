import CoreMedia
import CoreVideo
import SwiftUI

/// Turns a SwiftUI view into a video frame: rendered at one pixel per point, copied into a
/// pooled pixel buffer, and stamped to be shown the moment it arrives.
///
/// A full `ImageRenderer` pass on the main thread, 15–20 ms on an iPhone Air, so it is
/// called for a frame someone will see and not otherwise.
final class FloatingFrameEncoder {
    private let width: Int
    private let height: Int
    private lazy var pool = makePool()

    init(size: CGSize) {
        width = Int(size.width)
        height = Int(size.height)
    }

    func encode(_ frame: some View) -> CMSampleBuffer? {
        // The renderer takes nothing from the app's own environment.
        let renderer = ImageRenderer(content: frame.environment(\.locale, .current))
        renderer.scale = 1
        renderer.isOpaque = true
        guard let image = renderer.cgImage, let buffer = makeBuffer(), draw(image, into: buffer) else { return nil }

        // There is no timebase driving the layer — one frame a second, each shown on
        // arrival.
        let timing = CMSampleTimingInfo(duration: .invalid,
                                        presentationTimeStamp: CMClock.hostTimeClock.time,
                                        decodeTimeStamp: .invalid)
        guard let format = try? CMVideoFormatDescription(imageBuffer: buffer),
              let sample = try? CMSampleBuffer(imageBuffer: buffer, formatDescription: format, sampleTiming: timing)
        else { return nil }
        sample.sampleAttachments[0][.displayImmediately] = true
        return sample
    }

    private func draw(_ image: CGImage, into buffer: CVPixelBuffer) -> Bool {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer),
                                      width: width,
                                      height: height,
                                      bitsPerComponent: 8,
                                      bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue
                                          | CGBitmapInfo.byteOrder32Little.rawValue) else { return false }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return true
    }

    private func makeBuffer() -> CVPixelBuffer? {
        guard let pool else { return nil }
        var buffer: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess else { return nil }
        return buffer
    }

    private func makePool() -> CVPixelBufferPool? {
        let attributes: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey: width,
            kCVPixelBufferHeightKey: height,
            kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
        ]
        var pool: CVPixelBufferPool?
        guard CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &pool) == kCVReturnSuccess else { return nil }
        return pool
    }
}
