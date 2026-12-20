//
//  GazeMark.swift
//  Gaze
//
//  Gaze's unlock mark, the face in brackets from its app icon, as a SwiftUI
//  shape so it stays sharp at every size and takes any colour. The path is the
//  icon's own layer (Resources/AppIcon.icon/Assets/unlock-mark.svg in Gaze's
//  repository), outlined strokes on a 1024 grid.
//

import SwiftUI

struct GazeMark: Shape {
    func path(in rect: CGRect) -> Path {
        let bounds = Self.unit.boundingRect
        guard bounds.width > 0, bounds.height > 0 else { return Path() }
        let scale = min(rect.width / bounds.width, rect.height / bounds.height)
        let x = rect.midX - bounds.midX * scale
        let y = rect.midY - bounds.midY * scale
        return Self.unit.applying(CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: x, ty: y))
    }

    /// The mark, parsed once.
    private static let unit: Path = parse(svgPath)

    /// Absolute M, L, C and Z only, which is all the icon's path uses.
    private static func parse(_ data: String) -> Path {
        var path = Path()
        var numbers: [CGFloat] = []
        var command: Character = "M"

        func flush() {
            switch command {
            case "M":
                var index = 0
                while index + 1 < numbers.count {
                    let point = CGPoint(x: numbers[index], y: numbers[index + 1])
                    if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
                    index += 2
                }
            case "L":
                var index = 0
                while index + 1 < numbers.count {
                    path.addLine(to: CGPoint(x: numbers[index], y: numbers[index + 1]))
                    index += 2
                }
            case "C":
                var index = 0
                while index + 5 < numbers.count {
                    path.addCurve(
                        to: CGPoint(x: numbers[index + 4], y: numbers[index + 5]),
                        control1: CGPoint(x: numbers[index], y: numbers[index + 1]),
                        control2: CGPoint(x: numbers[index + 2], y: numbers[index + 3]))
                    index += 6
                }
            default:
                break
            }
            numbers = []
        }

        var token = ""
        func endToken() {
            if let value = Double(token) { numbers.append(CGFloat(value)) }
            token = ""
        }
        for character in data {
            if character == "Z" {
                endToken()
                flush()
                path.closeSubpath()
                command = "_"
            } else if "MLC".contains(character) {
                endToken()
                flush()
                command = character
            } else if character == " " || character == "," {
                endToken()
            } else {
                token.append(character)
            }
        }
        endToken()
        flush()
        return path
    }

    private static let svgPath = """
    M359.2 228.8C359.2 242.1 348.5 252.8 335.2 252.8L297.6 252.8C258.1 252.8 242.4 268.5 242.4 308.0L242.4 346.4C242.4 359.7 231.7 370.4 218.4 370.4C205.1 370.4 194.4 359.7 194.4 346.4L194.4 308.0C194.4 241.9 231.5 204.8 297.6 204.8L335.2 204.8C348.5 204.8 359.2 215.5 359.2 228.8ZM829.6 308.0L829.6 346.4C829.6 359.7 818.9 370.4 805.6 370.4C792.3 370.4 781.6 359.7 781.6 346.4L781.6 308.0C781.6 268.5 765.9 252.8 726.4 252.8L688.8 252.8C675.5 252.8 664.8 242.1 664.8 228.8C664.8 215.5 675.5 204.8 688.8 204.8L726.4 204.8C792.5 204.8 829.6 241.9 829.6 308.0ZM242.4 677.6L242.4 716.0C242.4 755.5 258.1 771.2 297.6 771.2L335.2 771.2C348.5 771.2 359.2 781.9 359.2 795.2C359.2 808.5 348.5 819.2 335.2 819.2L297.6 819.2C231.5 819.2 194.4 782.1 194.4 716.0L194.4 677.6C194.4 664.3 205.1 653.6 218.4 653.6C231.7 653.6 242.4 664.3 242.4 677.6ZM829.6 677.6L829.6 716.0C829.6 782.1 792.5 819.2 726.4 819.2L688.8 819.2C675.5 819.2 664.8 808.5 664.8 795.2C664.8 781.9 675.5 771.2 688.8 771.2L726.4 771.2C765.9 771.2 781.6 755.5 781.6 716.0L781.6 677.6C781.6 664.3 792.3 653.6 805.6 653.6C818.9 653.6 829.6 664.3 829.6 677.6ZM542.2 354.9C554.8 359.2 561.4 372.9 557.1 385.4L517.1 501.4L545.9 518.6C557.3 525.4 561.0 540.1 554.2 551.5C547.4 562.9 532.7 566.6 521.3 559.8L475.7 532.6C465.9 526.8 461.6 514.9 465.3 504.2L511.7 369.8C516.0 357.2 529.7 350.6 542.2 354.9ZM670.8 605.1C679.1 615.5 677.3 630.6 666.9 638.8C564.8 719.3 459.2 719.3 357.1 638.8C346.7 630.6 344.9 615.5 353.2 605.1C361.4 594.7 376.5 592.9 386.9 601.2C471.5 667.9 552.5 667.9 637.1 601.2C647.5 592.9 662.6 594.7 670.8 605.1ZM404.4 372.4L404.4 446.0C404.4 459.3 393.7 470.0 380.4 470.0C367.1 470.0 356.4 459.3 356.4 446.0L356.4 372.4C356.4 359.1 367.1 348.4 380.4 348.4C393.7 348.4 404.4 359.1 404.4 372.4ZM679.6 372.4L679.6 446.0C679.6 459.3 668.9 470.0 655.6 470.0C642.3 470.0 631.6 459.3 631.6 446.0L631.6 372.4C631.6 359.1 642.3 348.4 655.6 348.4C668.9 348.4 679.6 359.1 679.6 372.4Z
    """
}

/// The mark at a size, in a colour, named for VoiceOver.
struct GazeMarkGlyph: View {
    var size: CGFloat
    var color: Color

    var body: some View {
        GazeMark()
            .fill(color)
            .frame(width: size, height: size)
            .accessibilityLabel(Text(verbatim: "Gaze"))
    }
}
