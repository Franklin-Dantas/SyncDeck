import AppKit

/// Feeds still images through the renderer and draws the resulting keyboard and mouse, without hardware.
enum Simulator {
    static func run(_ inputs: [String], output: String) {
        var renderer = Renderer(), now = 0.0
        let cell = NSSize(width: 480, height: 440)
        let columns = 4, rows = (inputs.count + columns - 1) / columns
        let canvas = NSImage(size: NSSize(width: cell.width * Double(columns), height: cell.height * Double(rows)))
        canvas.lockFocus()
        NSColor.black.setFill()
        NSRect(origin: .zero, size: canvas.size).fill()
        for (index, path) in inputs.enumerated() {
            guard let image = NSImage(contentsOfFile: path), let frame = load(image) else { print("cannot read \(path)"); continue }
            var out = renderer.render(frame, now: now, gameEffects: true)
            for _ in 0..<15 { now += 0.04; out = renderer.render(frame, now: now, gameEffects: true) }
            print((path as NSString).lastPathComponent, renderer.state, "mouse", out.mouse.map { "\($0.r),\($0.g),\($0.b)" })
            let origin = NSPoint(x: Double(index % columns) * cell.width, y: canvas.size.height - Double(index / columns + 1) * cell.height)
            image.draw(in: NSRect(x: origin.x + 5, y: origin.y + 170, width: 470, height: 265))
            func dot(_ c: RGB, _ x: Double, _ y: Double) {
                NSColor(srgbRed: Double(c.r) / 255, green: Double(c.g) / 255, blue: Double(c.b) / 255, alpha: 1).setFill()
                NSRect(x: origin.x + x, y: origin.y + y, width: 20, height: 20).fill()
            }
            for key in Layout.keys where key.led.group == 1 { dot(out.keys[key.led]!, 5 + key.x * 400, 140 - key.y * 135) }
            dot(out.mouse[0], 445, 90)
            dot(out.mouse[1], 445, 40)
        }
        canvas.unlockFocus()
        let png = NSBitmapImageRep(data: canvas.tiffRepresentation!)!.representation(using: .png, properties: [:])!
        try! png.write(to: URL(fileURLWithPath: output))
    }

    private static func load(_ image: NSImage) -> Frame? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let w = 640, h = 360
        var data = [UInt8](repeating: 0, count: w * h * 4)
        let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        CGContext(data: &data, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info)?
            .draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        return Frame(width: w, height: h, stride: w * 4, data: data)
    }
}
