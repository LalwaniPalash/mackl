// Prints the QR code of its argument as rows of 0 and 1, made the way the Mac app makes it (CoreImage, level M).
import AppKit
import CoreImage.CIFilterBuiltins

let filter = CIFilter.qrCodeGenerator()
filter.message = Data(CommandLine.arguments[1].utf8)
filter.correctionLevel = "M"
let image = filter.outputImage!
let bitmap = NSBitmapImageRep(cgImage: CIContext().createCGImage(image, from: image.extent)!)
for y in 0..<bitmap.pixelsHigh {
  print((0..<bitmap.pixelsWide).map { bitmap.colorAt(x: $0, y: y)!.redComponent < 0.5 ? "1" : "0" }.joined())
}
