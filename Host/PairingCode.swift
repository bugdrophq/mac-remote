import CoreImage.CIFilterBuiltins

enum PairingCode {
    private static let context = CIContext()

    static func render(_ payload: String) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(payload.utf8)
        filter.correctionLevel = "M"
        guard let image = filter.outputImage else { return nil }
        return context.createCGImage(image, from: image.extent)
    }
}
