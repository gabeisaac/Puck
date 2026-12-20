import AppKit

func drawIcon(size: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    let canvas = CGFloat(size)
    ctx.translateBy(x: 0, y: canvas)
    ctx.scaleBy(x: 1, y: -1)
    draw(in: ctx, size: canvas)
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

func draw(in ctx: CGContext, size: CGFloat) {
    let colors = [
        CGColor(srgbRed: 0x85 / 255, green: 0x59 / 255, blue: 0xA5 / 255, alpha: 1),
        CGColor(srgbRed: 0x59 / 255, green: 0xA5 / 255, blue: 0x9A / 255, alpha: 1)
    ] as CFArray
    let gradient = CGGradient(
        colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
        colors: colors,
        locations: [0.10, 0.90]
    )!
    ctx.drawLinearGradient(
        gradient,
        start: CGPoint(x: 0, y: size / 2),
        end: CGPoint(x: size, y: size / 2),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )

    ctx.setFillColor(CGColor(gray: 1, alpha: 1))
    ctx.beginPath()
    ctx.move(to: CGPoint(x: size * 0.30, y: size * 0.18))
    ctx.addLine(to: CGPoint(x: size * 0.30, y: size * 0.78))
    ctx.addLine(to: CGPoint(x: size * 0.46, y: size * 0.63))
    ctx.addLine(to: CGPoint(x: size * 0.57, y: size * 0.82))
    ctx.addLine(to: CGPoint(x: size * 0.68, y: size * 0.75))
    ctx.addLine(to: CGPoint(x: size * 0.56, y: size * 0.56))
    ctx.addLine(to: CGPoint(x: size * 0.74, y: size * 0.56))
    ctx.closePath()
    ctx.fillPath()
}

let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let rep = drawIcon(size: 1024)
let data = rep.representation(using: .png, properties: [:])!
try data.write(to: root.appendingPathComponent("icon_1024.png"))
print("wrote icon")
