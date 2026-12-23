import AppKit

// Renders the Macflix app icon at a given pixel size and writes a PNG.
let args = CommandLine.arguments
let size = CGFloat(Double(args[1])!)
let out = args[2]
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size), bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                           bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let inset = size * 0.09
let rect = NSRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
let path = NSBezierPath(roundedRect: rect, xRadius: size * 0.2, yRadius: size * 0.2)
NSGradient(colors: [NSColor(red: 0.13, green: 0.13, blue: 0.16, alpha: 1), NSColor(red: 0.03, green: 0.03, blue: 0.04, alpha: 1)])!
    .draw(in: path, angle: -90)
let font = NSFont.systemFont(ofSize: size * 0.62, weight: .black)
let text = NSAttributedString(string: "M", attributes: [
    .font: font, .foregroundColor: NSColor(red: 0.90, green: 0.07, blue: 0.13, alpha: 1)])
let ts = text.size()
text.draw(at: NSPoint(x: (size - ts.width) / 2, y: (size - ts.height) / 2))
NSGraphicsContext.current = nil
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
