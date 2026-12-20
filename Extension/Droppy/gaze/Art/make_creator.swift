// Renders Assets/Creator.png, the creator avatar, from Gaze's unlock mark:
// the mark in the app icon's blue on the icon's light ground, square and
// unrounded (every surface clips it to a circle), sized to read at 20pt.
//
//     swift Art/make_creator.swift Art/unlock-mark.svg Assets/Creator.png

import AppKit

let arguments = CommandLine.arguments
guard arguments.count == 3, let mark = NSImage(contentsOfFile: arguments[1]) else {
    FileHandle.standardError.write(Data("usage: make_creator.swift <unlock-mark.svg> <Creator.png>\n".utf8))
    exit(2)
}

let side = 512
let space = CGColorSpace(name: CGColorSpace.displayP3)!
guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                              space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { exit(1) }

func gradient(_ top: [CGFloat], _ bottom: [CGFloat]) -> CGGradient {
    CGGradient(colorSpace: space, colorComponents: top + [1] + bottom + [1], locations: [0, 1], count: 2)!
}

// The icon's ground: white to a cool 96%, top to bottom.
context.drawLinearGradient(gradient([1, 1, 1], [0.96, 0.96, 0.97]),
                           start: CGPoint(x: 0, y: side), end: .zero, options: [])

// The mark's own box on its 1024 grid is about 194 to 830; at 0.58 of the
// side its corners stay well inside the circle the avatar is clipped to.
let scale = CGFloat(side) * 0.58 / 636
let box = CGRect(x: 0, y: 0, width: 1024 * scale, height: 1024 * scale)
let origin = CGPoint(x: (CGFloat(side) - box.width) / 2, y: (CGFloat(side) - box.height) / 2)
var rect = CGRect(origin: origin, size: box.size)
guard let maskImage = mark.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { exit(1) }

context.saveGState()
context.clip(to: CGRect(origin: origin, size: box.size), mask: maskImage)
context.drawLinearGradient(gradient([0.25, 0.64, 1.0], [0.06, 0.42, 0.98]),
                           start: CGPoint(x: 0, y: origin.y + box.height), end: CGPoint(x: 0, y: origin.y), options: [])
context.restoreGState()

guard let image = context.makeImage() else { exit(1) }
let rep = NSBitmapImageRep(cgImage: image)
guard let png = rep.representation(using: .png, properties: [:]) else { exit(1) }
try png.write(to: URL(fileURLWithPath: arguments[2]))
print("wrote \(arguments[2]) (\(side)x\(side))")
