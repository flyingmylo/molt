// 生成应用图标源图（1024×1024 PNG）：swift Scripts/make_icon.swift out.png
import Foundation
import AppKit
import CoreGraphics
import CoreText
import ImageIO
import UniformTypeIdentifiers

let out = URL(fileURLWithPath: CommandLine.arguments[1])
let size = 1024
let cs = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                    space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!

// macOS 风格的圆角底板（不铺满，留出系统要求的边距）
let inset: CGFloat = 1024 * 0.10
let plate = CGRect(x: inset, y: inset, width: 1024 - inset * 2, height: 1024 - inset * 2)
let radius = plate.width * 0.2237
ctx.addPath(CGPath(roundedRect: plate, cornerWidth: radius, cornerHeight: radius, transform: nil))
ctx.clip()

let colors = [CGColor(red: 0.30, green: 0.31, blue: 0.86, alpha: 1),
              CGColor(red: 0.72, green: 0.36, blue: 0.96, alpha: 1)] as CFArray
let gradient = CGGradient(colorsSpace: cs, colors: colors, locations: [0, 1])!
ctx.drawLinearGradient(gradient, start: CGPoint(x: plate.minX, y: plate.maxY), end: CGPoint(x: plate.maxX, y: plate.minY), options: [])

func draw(_ text: String, size fontSize: CGFloat, weight: CGFloat, atY y: CGFloat) {
    let base = CTFontCreateWithName("HelveticaNeue" as CFString, fontSize, nil)
    let font = CTFontCreateCopyWithSymbolicTraits(base, fontSize, nil, .traitBold, weight > 0 ? [.traitBold] : [])
    let attributed = NSAttributedString(string: text, attributes: [
        .font: font ?? base,
        .foregroundColor: CGColor(red: 1, green: 1, blue: 1, alpha: 1),
    ])
    let line = CTLineCreateWithAttributedString(attributed)
    let width = CTLineGetTypographicBounds(line, nil, nil, nil)
    ctx.textPosition = CGPoint(x: (1024 - width) / 2, y: y)
    CTLineDraw(line, ctx)
}

// 上半部分：一个"唱片"，中间挖孔；下半部分：NCM → FLAC 字样
let discCenter = CGPoint(x: 512, y: 640)
let discRadius: CGFloat = 190
ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.18))
ctx.fillEllipse(in: CGRect(x: discCenter.x - discRadius, y: discCenter.y - discRadius, width: discRadius * 2, height: discRadius * 2))
ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.95))
ctx.setLineWidth(14)
ctx.strokeEllipse(in: CGRect(x: discCenter.x - discRadius + 7, y: discCenter.y - discRadius + 7, width: discRadius * 2 - 14, height: discRadius * 2 - 14))
ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
let holeR: CGFloat = 34
ctx.fillEllipse(in: CGRect(x: discCenter.x - holeR, y: discCenter.y - holeR, width: holeR * 2, height: holeR * 2))

// 箭头：从唱片指向右下方
ctx.setLineWidth(22); ctx.setLineCap(.round)
ctx.move(to: CGPoint(x: 706, y: 596)); ctx.addLine(to: CGPoint(x: 806, y: 496))
ctx.strokePath()
ctx.move(to: CGPoint(x: 806, y: 496)); ctx.addLine(to: CGPoint(x: 752, y: 496))
ctx.move(to: CGPoint(x: 806, y: 496)); ctx.addLine(to: CGPoint(x: 806, y: 550))
ctx.strokePath()

draw("NCM", size: 150, weight: 1, atY: 300)
draw("FLAC", size: 118, weight: 1, atY: 165)

let image = ctx.makeImage()!
let dest = CGImageDestinationCreateWithURL(out as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(dest, image, nil)
CGImageDestinationFinalize(dest)
print("wrote \(out.path)")
