import AppKit
import CoreText

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let app = root.appendingPathComponent("DS Video clone/DSM Video")
let brand = app.appendingPathComponent("Assets.xcassets/AppIconTV.brandassets")
let info = try String(contentsOf: app.appendingPathComponent("DSM Video/App/AppInfo.swift"), encoding: .utf8)

func appText(_ name: String) -> String {
  guard let match = info.firstMatch(of: try! Regex("static let \(name) = \"([^\"]+)\"")),
        let text = match.output[1].substring else { fatalError("AppInfo.\(name) not found") }
  return String(text)
}

let space = CGColorSpace(name: CGColorSpace.sRGB)!
func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
  CGColor(colorSpace: space, components: [r / 255, g / 255, b / 255, a])!
}
let red = color(232, 0, 43)

func render(_ width: Int, _ height: Int, opaque: Bool, to path: String, _ draw: (CGContext, CGSize) -> Void) throws {
  let alpha: CGImageAlphaInfo = opaque ? .noneSkipLast : .premultipliedLast
  let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                          space: space, bitmapInfo: alpha.rawValue)!
  context.interpolationQuality = .high
  draw(context, CGSize(width: width, height: height))
  let png = NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
  try png.write(to: brand.appendingPathComponent(path))
}

func radial(_ context: CGContext, _ center: CGPoint, _ radius: CGFloat, _ stops: [(CGFloat, CGColor)],
            extend: Bool = false) {
  let gradient = CGGradient(colorsSpace: space, colors: stops.map(\.1) as CFArray, locations: stops.map(\.0))!
  context.drawRadialGradient(gradient, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius,
                             options: extend ? [.drawsAfterEndLocation] : [])
}

func triangle(center: CGPoint, height: CGFloat) -> CGPath {
  let width = height * 0.875
  let left = center.x - width * 0.42
  let path = CGMutablePath()
  path.move(to: CGPoint(x: left, y: center.y + height / 2))
  path.addLine(to: CGPoint(x: left + width, y: center.y))
  path.addLine(to: CGPoint(x: left, y: center.y - height / 2))
  path.closeSubpath()
  return path
}

func circle(_ center: CGPoint, _ radius: CGFloat) -> CGRect {
  CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
}

func iconBack(_ context: CGContext, _ size: CGSize) {
  radial(context, CGPoint(x: size.width / 2, y: size.height / 2), size.width * 0.6,
         [(0, color(24, 22, 28)), (1, color(9, 9, 12))], extend: true)
}

func iconRing(_ context: CGContext, _ size: CGSize) {
  let center = CGPoint(x: size.width / 2, y: size.height / 2)
  context.setStrokeColor(color(232, 0, 43, 0.6))
  context.setLineWidth(size.height * 0.01)
  context.strokeEllipse(in: circle(center, size.height * 0.34))
}

func iconPlay(_ context: CGContext, _ size: CGSize) {
  let center = CGPoint(x: size.width / 2, y: size.height / 2)
  context.addPath(triangle(center: center, height: size.height * 0.37))
  context.setFillColor(red)
  context.fillPath()
}

func line(_ text: String, _ font: NSFont, _ color: CGColor) -> CTLine {
  CTLineCreateWithAttributedString(NSAttributedString(
    string: text, attributes: [.font: font, .init(kCTForegroundColorAttributeName as String): color]))
}

func shelf(_ context: CGContext, _ size: CGSize) {
  let unit = size.height / 720
  context.setFillColor(color(0, 0, 0))
  context.fill(CGRect(origin: .zero, size: size))

  let name = line(appText("displayName"), .systemFont(ofSize: 150 * unit, weight: .semibold), color(255, 255, 255))
  let tag = line(appText("tagline"), .systemFont(ofSize: 62 * unit, weight: .regular), color(205, 205, 210))
  let textWidth = max(CTLineGetTypographicBounds(name, nil, nil, nil), CTLineGetTypographicBounds(tag, nil, nil, nil))
  let radius = 200 * unit
  let gap = 90 * unit
  let left = (size.width - (radius * 2 + gap + textWidth)) / 2
  let center = CGPoint(x: left + radius, y: size.height / 2)

  radial(context, center, 560 * unit,
         [(0, color(200, 0, 36, 0.55)), (0.45, color(150, 0, 28, 0.28)), (1, color(90, 0, 16, 0))])
  context.setFillColor(color(16, 14, 19))
  context.fillEllipse(in: circle(center, radius))
  context.setStrokeColor(color(232, 0, 43, 0.85))
  context.setLineWidth(6 * unit)
  context.strokeEllipse(in: circle(center, radius))
  context.addPath(triangle(center: center, height: 210 * unit))
  context.setFillColor(red)
  context.fillPath()

  let textLeft = center.x + radius + gap
  context.textPosition = CGPoint(x: textLeft, y: center.y - 6 * unit)
  CTLineDraw(name, context)
  context.textPosition = CGPoint(x: textLeft + 4 * unit, y: center.y - 100 * unit)
  CTLineDraw(tag, context)
}

let icons = [("App Icon - Small", 400, 240, ["", "@2x"]), ("App Icon - App Store", 1280, 768, [""])]
for (icon, width, height, scales) in icons {
  for (index, suffix) in scales.enumerated() {
    let w = width * (index + 1), h = height * (index + 1)
    func layer(_ folder: String, _ file: String) -> String {
      "\(icon).imagestack/\(folder).imagestacklayer/Content.imageset/\(file)\(suffix).png"
    }
    try render(w, h, opaque: true, to: layer("Back", "back"), iconBack)
    try render(w, h, opaque: false, to: layer("Middle", "mid"), iconRing)
    try render(w, h, opaque: false, to: layer("Front", "front"), iconPlay)
  }
}
for (index, suffix) in ["", "@2x"].enumerated() {
  let scale = index + 1
  try render(1920 * scale, 720 * scale, opaque: true, to: "Top Shelf Image.imageset/shelf\(suffix).png", shelf)
  try render(2320 * scale, 720 * scale, opaque: true, to: "Top Shelf Image Wide.imageset/shelf_wide\(suffix).png", shelf)
}
