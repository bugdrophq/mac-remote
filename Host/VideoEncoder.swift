import Foundation
import VideoToolbox

final class VideoEncoder {
    private var session: VTCompressionSession?

    init(width: Int, height: Int) throws {
        guard VTCompressionSessionCreate(allocator: nil, width: Int32(width), height: Int32(height),
            codecType: kCMVideoCodecType_H264, encoderSpecification: nil, imageBufferAttributes: nil,
            compressedDataAllocator: nil, outputCallback: nil, refcon: nil,
            compressionSessionOut: &session) == noErr, let session else { throw H264.Failure.format }
        let options: [CFString: Any] = [
            kVTCompressionPropertyKey_RealTime: true,
            kVTCompressionPropertyKey_AllowFrameReordering: false,
            kVTCompressionPropertyKey_MaxKeyFrameInterval: 30,
            kVTCompressionPropertyKey_ExpectedFrameRate: 30,
            kVTCompressionPropertyKey_AverageBitRate: 6_000_000
        ]
        guard VTSessionSetProperties(session, propertyDictionary: options as CFDictionary) == noErr else {
            throw H264.Failure.format
        }
    }

    func encode(_ buffer: CVPixelBuffer, time: CMTime, completion: @escaping (Data?) -> Void) {
        guard let session else { completion(nil); return }
        let result = VTCompressionSessionEncodeFrame(session, imageBuffer: buffer, presentationTimeStamp: time,
            duration: .invalid, frameProperties: nil, infoFlagsOut: nil) { status, _, sample in
            guard status == noErr, let sample else { completion(nil); return }
            completion(try? H264.pack(sample))
        }
        if result != noErr { completion(nil) }
    }

    deinit {
        if let session { VTCompressionSessionInvalidate(session) }
    }
}
