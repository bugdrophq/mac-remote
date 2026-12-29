import CoreMedia
import Foundation

// AVCC access unit with the two parameter sets needed to recreate its format.
// Each parameter set is prefixed with a two-byte big-endian length.
enum H264 {
    enum Failure: Error { case malformed, format, sample, size }
    static let maximumBytes = 4 * 1024 * 1024

    static func pack(_ sample: CMSampleBuffer) throws -> Data {
        guard let format = sample.formatDescription, let buffer = sample.dataBuffer,
              CMFormatDescriptionGetMediaSubType(format) == kCMVideoCodecType_H264,
              buffer.dataLength > 0, buffer.dataLength < maximumBytes else { throw Failure.sample }
        var bytes = Data()
        for index in 0...1 {
            var pointer: UnsafePointer<UInt8>?
            var size = 0
            var length: Int32 = 0
            guard CMVideoFormatDescriptionGetH264ParameterSetAtIndex(format, parameterSetIndex: index,
                  parameterSetPointerOut: &pointer, parameterSetSizeOut: &size, parameterSetCountOut: nil,
                  nalUnitHeaderLengthOut: &length) == noErr, let pointer, length == 4,
                  (1...65535).contains(size) else { throw Failure.format }
            bytes.append(contentsOf: [UInt8(size >> 8), UInt8(size & 255)])
            bytes.append(pointer, count: size)
        }
        guard bytes.count + buffer.dataLength <= maximumBytes else { throw Failure.size }
        let start = bytes.count
        bytes.count += buffer.dataLength
        let status = bytes.withUnsafeMutableBytes { raw in
            CMBlockBufferCopyDataBytes(buffer, atOffset: 0, dataLength: buffer.dataLength,
                                       destination: raw.baseAddress!.advanced(by: start))
        }
        guard status == noErr else { throw Failure.sample }
        return bytes
    }

    static func unpack(_ data: Data) throws -> CMSampleBuffer {
        guard data.count <= maximumBytes else { throw Failure.size }
        var format: CMVideoFormatDescription?
        var offset = 0
        try data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let bytes = raw.bindMemory(to: UInt8.self)
            var sets: [UnsafePointer<UInt8>] = []
            var sizes: [Int] = []
            for _ in 0...1 {
                guard offset + 2 <= bytes.count else { throw Failure.malformed }
                let count = Int(bytes[offset]) * 256 + Int(bytes[offset + 1])
                offset += 2
                guard count > 0, offset + count < bytes.count else { throw Failure.malformed }
                sets.append(bytes.baseAddress!.advanced(by: offset))
                sizes.append(count)
                offset += count
            }
            guard CMVideoFormatDescriptionCreateFromH264ParameterSets(allocator: kCFAllocatorDefault,
                parameterSetCount: sets.count, parameterSetPointers: &sets, parameterSetSizes: &sizes,
                nalUnitHeaderLength: 4, formatDescriptionOut: &format) == noErr else { throw Failure.format }
        }
        guard let format else { throw Failure.format }
        let dimensions = CMVideoFormatDescriptionGetDimensions(format)
        guard (1...1920).contains(dimensions.width), (1...1080).contains(dimensions.height) else {
            throw Failure.size
        }
        var size = data.count - offset
        var block: CMBlockBuffer?
        guard size > 4, CMBlockBufferCreateWithMemoryBlock(allocator: kCFAllocatorDefault,
            memoryBlock: nil, blockLength: size, blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil, offsetToData: 0, dataLength: size, flags: 0,
            blockBufferOut: &block) == noErr, let block else { throw Failure.sample }
        let status = data.withUnsafeBytes { raw in
            CMBlockBufferReplaceDataBytes(with: raw.baseAddress!.advanced(by: offset), blockBuffer: block,
                                          offsetIntoDestination: 0, dataLength: size)
        }
        guard status == noErr else { throw Failure.sample }
        var sample: CMSampleBuffer?
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()),
                                        decodeTimeStamp: .invalid)
        guard CMSampleBufferCreateReady(allocator: kCFAllocatorDefault, dataBuffer: block,
            formatDescription: format, sampleCount: 1, sampleTimingEntryCount: 1,
            sampleTimingArray: &timing, sampleSizeEntryCount: 1, sampleSizeArray: &size,
            sampleBufferOut: &sample) == noErr, let sample else { throw Failure.sample }
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true),
              let attributes = (attachments as NSArray).firstObject as? NSMutableDictionary else {
            throw Failure.sample
        }
        attributes[kCMSampleAttachmentKey_DisplayImmediately] = true
        return sample
    }
}
