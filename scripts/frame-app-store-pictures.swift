#!/usr/bin/env swift
import AppKit
import CoreGraphics
import CoreImage
import CoreText
import Foundation

struct PictureSpec {
  let index: Int
  let file: String
  let largeTop: String
  let largeBottom: String
  let small: String
  let topCut: CGFloat
  let proMaxTopCut: CGFloat?
  let scale: CGFloat
  let screenTopY: CGFloat
  let isDark: Bool
  let hasLipsBehindScreen: Bool

  init(
    index: Int,
    file: String,
    largeTop: String,
    largeBottom: String,
    small: String,
    topCut: CGFloat,
    proMaxTopCut: CGFloat? = nil,
    scale: CGFloat,
    screenTopY: CGFloat,
    isDark: Bool,
    hasLipsBehindScreen: Bool
  ) {
    self.index = index
    self.file = file
    self.largeTop = largeTop
    self.largeBottom = largeBottom
    self.small = small
    self.topCut = topCut
    self.proMaxTopCut = proMaxTopCut
    self.scale = scale
    self.screenTopY = screenTopY
    self.isDark = isDark
    self.hasLipsBehindScreen = hasLipsBehindScreen
  }
}

let specs: [PictureSpec] = [
  PictureSpec(
    index: 1, file: "01-talk-naturally.png",
    largeTop: "Talk naturally.", largeBottom: "Capture perfectly.",
    small: "In the apps you already use",
    topCut: 610, proMaxTopCut: 676, scale: 0.93, screenTopY: 918, isDark: false,
    hasLipsBehindScreen: true),
  PictureSpec(
    index: 2, file: "02-polished-eg1.png",
    largeTop: "Keep your meaning.", largeBottom: "Lose the clutter.",
    small: "Polished on your iPhone by EG-1",
    topCut: 470, proMaxTopCut: 470, scale: 0.93, screenTopY: 918, isDark: false,
    hasLipsBehindScreen: true),
  PictureSpec(
    index: 3, file: "03-voice-stays.png",
    largeTop: "Your voice never", largeBottom: "leaves your iPhone",
    small: "Speech becomes text right here",
    topCut: 250, proMaxTopCut: 274, scale: 0.90, screenTopY: 565, isDark: false,
    hasLipsBehindScreen: false),
  PictureSpec(
    index: 4, file: "04-dictionary.png",
    largeTop: "Stop correcting", largeBottom: "the same names",
    small: "Fix one once and it remembers",
    topCut: 340, proMaxTopCut: 340, scale: 0.93, screenTopY: 918, isDark: false,
    hasLipsBehindScreen: true),
  PictureSpec(
    index: 5, file: "05-snippets.png",
    largeTop: "Say a few words.", largeBottom: "Skip the typing.",
    small: "Your address, a link, a reply",
    topCut: 340, proMaxTopCut: 340, scale: 0.93, screenTopY: 918, isDark: false,
    hasLipsBehindScreen: true),
  PictureSpec(
    index: 6, file: "06-lock-screen.png",
    largeTop: "Put your voice", largeBottom: "to work on the go",
    small: "Start with the Action button",
    topCut: 225, proMaxTopCut: 255, scale: 0.84, screenTopY: 918, isDark: true,
    hasLipsBehindScreen: true),
  PictureSpec(
    index: 7, file: "07-words-wait.png",
    largeTop: "Switch apps.", largeBottom: "Your words wait",
    small: "Tap Insert when you are back",
    topCut: 610, proMaxTopCut: 676, scale: 0.93, screenTopY: 918, isDark: false,
    hasLipsBehindScreen: true),
  PictureSpec(
    index: 8, file: "08-full-keyboard.png",
    largeTop: "A full", largeBottom: "keyboard, too",
    small: "Swipe, suggestions, autocorrect, emoji",
    topCut: 610, proMaxTopCut: 676, scale: 0.93, screenTopY: 918, isDark: true,
    hasLipsBehindScreen: true),
]

func fail(_ message: String) -> Never {
  fputs("error: \(message)\n", stderr)
  exit(1)
}

func color(_ hex: UInt32, alpha: CGFloat = 1.0) -> CGColor {
  let r = CGFloat((hex >> 16) & 0xFF) / 255.0
  let g = CGFloat((hex >> 8) & 0xFF) / 255.0
  let b = CGFloat(hex & 0xFF) / 255.0
  let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
  return CGColor(colorSpace: space, components: [r, g, b, alpha])!
}

func nsColor(_ hex: UInt32) -> NSColor {
  let r = CGFloat((hex >> 16) & 0xFF) / 255.0
  let g = CGFloat((hex >> 8) & 0xFF) / 255.0
  let b = CGFloat(hex & 0xFF) / 255.0
  return NSColor(srgbRed: r, green: g, blue: b, alpha: 1.0)
}

func loadCustomFont(url: URL, size: CGFloat) -> NSFont {
  guard
    let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL)
      as? [CTFontDescriptor],
    let first = descriptors.first
  else {
    fail("could not load font at \(url.path)")
  }
  return CTFontCreateWithFontDescriptor(first, size, nil) as NSFont
}

func loadCGImage(at url: URL) -> CGImage {
  guard let image = NSImage(contentsOf: url),
    let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
  else {
    fail("could not load PNG at \(url.path)")
  }
  return cg
}

func topRect(x: CGFloat, topY: CGFloat, w: CGFloat, h: CGFloat, canvasH: CGFloat) -> CGRect {
  CGRect(x: x, y: canvasH - topY - h, width: w, height: h)
}

func drawBars(
  into ctx: CGContext, canvasH: CGFloat, screenTopY: CGFloat, unitScale: CGFloat, alpha: CGFloat
) {
  let aboveHeights: [CGFloat] = [84, 191, 320, 207, 102, 207, 320, 191, 84]
  let hexes: [UInt32] = [
    0xFF2A40, 0xFF8C00, 0xFFD700, 0xADFF2F, 0x00FA9A, 0x00FFFF, 0x1E90FF, 0x4169E1, 0x8A2BE2,
  ]
  for n in 0..<9 {
    let x = (17.0 + 134.0 * CGFloat(n)) * unitScale
    let w = 100.0 * unitScale
    let above = aboveHeights[n] * unitScale
    let h = above + 300.0 * unitScale
    let barTop = screenTopY * unitScale - above
    let rect = topRect(x: x, topY: barTop, w: w, h: h, canvasH: canvasH)
    let r = 33.0 * unitScale
    let path = CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil)
    ctx.setFillColor(color(hexes[n], alpha: alpha))
    ctx.addPath(path)
    ctx.fillPath()
  }
}

func topRoundedRectPath(rect: CGRect, radius: CGFloat) -> CGPath {
  let path = CGMutablePath()
  let minX = rect.minX
  let maxX = rect.maxX
  let minY = rect.minY
  let maxY = rect.maxY
  path.move(to: CGPoint(x: minX, y: minY))
  path.addLine(to: CGPoint(x: maxX, y: minY))
  path.addLine(to: CGPoint(x: maxX, y: maxY - radius))
  path.addArc(
    center: CGPoint(x: maxX - radius, y: maxY - radius),
    radius: radius, startAngle: 0, endAngle: .pi / 2, clockwise: false)
  path.addLine(to: CGPoint(x: minX + radius, y: maxY))
  path.addArc(
    center: CGPoint(x: minX + radius, y: maxY - radius),
    radius: radius, startAngle: .pi / 2, endAngle: .pi, clockwise: false)
  path.closeSubpath()
  return path
}

struct ManifestEntry: Encodable {
  let index: Int
  let file: String
  let theme: String
  let large: String
  let small: String
}

struct Manifest: Encodable {
  let device: String
  let pixelSize: String
  let direction: String
  let pictures: [ManifestEntry]
}

let args = CommandLine.arguments
if args.count == 2 && args[1] == "--list-files" {
  for spec in specs { print(spec.file) }
  exit(0)
}
if args.count == 4 && args[1] == "--manifest" {
  let manifest = Manifest(
    device: args[2],
    pixelSize: args[3],
    direction: "B",
    pictures: specs.map {
      ManifestEntry(
        index: $0.index,
        file: $0.file,
        theme: $0.isDark ? "dark" : "light",
        large: "\($0.largeTop) / \($0.largeBottom)",
        small: $0.small)
    })
  let encoder = JSONEncoder()
  encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
  guard let json = try? encoder.encode(manifest) else {
    fail("could not encode manifest JSON")
  }
  FileHandle.standardOutput.write(json)
  FileHandle.standardOutput.write(Data("\n".utf8))
  exit(0)
}

guard args.count == 6,
  let width = Int(args[4]),
  let height = Int(args[5]),
  width > 0, height > 0
else {
  fail(
    "usage: frame-app-store-pictures.swift (--list-files | --manifest <device> <size> | <raw-dir> <framed-dir> <font-ttf> <width> <height>)"
  )
}

let rawDir = URL(fileURLWithPath: args[1], isDirectory: true)
let framedDir = URL(fileURLWithPath: args[2], isDirectory: true)
let fontURL = URL(fileURLWithPath: args[3])
try FileManager.default.createDirectory(at: framedDir, withIntermediateDirectories: true)

let canvasW = CGFloat(width)
let canvasH = CGFloat(height)
let unitScale = canvasW / 1206.0
let rgbSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
let ciContext = CIContext(options: [.workingColorSpace: rgbSpace])
// One size for all eight pictures: the largest, up to 142, at which the widest line keeps its margin.
let largeKern = -4.0 * unitScale
let largeFont: NSFont = {
  let full = loadCustomFont(url: fontURL, size: 142.0 * unitScale)
  let widest =
    specs.flatMap { [$0.largeTop, $0.largeBottom] }
    .map {
      NSAttributedString(string: $0, attributes: [.font: full, .kern: largeKern]).size().width
    }
    .max() ?? 0
  let room = canvasW - 2.0 * 72.0 * unitScale
  return widest <= room
    ? full : loadCustomFont(url: fontURL, size: 142.0 * unitScale * room / widest)
}()
let smallFont = NSFont.systemFont(ofSize: 54.0 * unitScale, weight: .medium)

for spec in specs {
  let rawURL = rawDir.appendingPathComponent(spec.file)
  let rawCG = loadCGImage(at: rawURL)

  guard
    let ctx = CGContext(
      data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
      space: rgbSpace,
      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
  else {
    fail("could not allocate canvas for \(spec.file)")
  }
  ctx.interpolationQuality = .high

  // 1. Night wall
  ctx.setFillColor(color(0x0D0B14))
  ctx.fill(CGRect(x: 0, y: 0, width: canvasW, height: canvasH))

  // 2. Rainbow glow + 3. Rainbow bars behind screen (omitted on #3)
  if spec.hasLipsBehindScreen {
    guard
      let barCtx = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
        space: rgbSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
          | CGBitmapInfo.byteOrder32Big.rawValue)
    else {
      fail("could not allocate glow buffer for \(spec.file)")
    }
    drawBars(
      into: barCtx, canvasH: canvasH, screenTopY: spec.screenTopY, unitScale: unitScale, alpha: 0.60
    )
    if let barsImage = barCtx.makeImage() {
      let ciBars = CIImage(cgImage: barsImage)
      if let blur = CIFilter(name: "CIGaussianBlur") {
        blur.setValue(ciBars, forKey: kCIInputImageKey)
        blur.setValue(80.0 * unitScale, forKey: kCIInputRadiusKey)
        if let blurred = blur.outputImage,
          let glowCG = ciContext.createCGImage(
            blurred, from: CGRect(x: 0, y: 0, width: canvasW, height: canvasH))
        {
          ctx.draw(glowCG, in: CGRect(x: 0, y: 0, width: canvasW, height: canvasH))
        }
      }
    }
    drawBars(
      into: ctx, canvasH: canvasH, screenTopY: spec.screenTopY, unitScale: unitScale, alpha: 1.0)
  }

  // 4. Outer border ring + clipped phone capture
  let screenW = canvasW * spec.scale
  let screenX = (canvasW - screenW) / 2.0
  let screenYTop = spec.screenTopY * unitScale
  let boxH = canvasH - screenYTop + 60.0 * unitScale
  let screenRect = topRect(x: screenX, topY: screenYTop, w: screenW, h: boxH, canvasH: canvasH)
  let topRadius = 112.0 * unitScale
  let edgeWidth = (spec.isDark ? 4.0 : 14.0) * unitScale
  let edgeColor = color(spec.isDark ? 0x4B4460 : 0x0D0B14)

  let outerRect = screenRect.insetBy(dx: -edgeWidth / 2.0, dy: -edgeWidth / 2.0)
  ctx.saveGState()
  ctx.setStrokeColor(edgeColor)
  ctx.setLineWidth(edgeWidth)
  ctx.addPath(topRoundedRectPath(rect: outerRect, radius: topRadius + edgeWidth / 2.0))
  ctx.strokePath()
  ctx.restoreGState()

  ctx.saveGState()
  ctx.addPath(topRoundedRectPath(rect: screenRect, radius: topRadius))
  ctx.clip()
  let rawW = CGFloat(rawCG.width)
  let rawH = CGFloat(rawCG.height)
  let drawScale = screenW / rawW
  let drawH = rawH * drawScale
  let cropInRaw =
    rawH >= 2800
    ? (spec.proMaxTopCut ?? spec.topCut * (rawH / 2622.0)) : spec.topCut * (rawH / 2622.0)
  let imgTopY = screenYTop - cropInRaw * drawScale
  let drawRect = topRect(x: screenX, topY: imgTopY, w: screenW, h: drawH, canvasH: canvasH)
  ctx.draw(rawCG, in: drawRect)
  ctx.restoreGState()

  // 5. Captions (flipped coordinates relative to top-left for exact layout matching)
  ctx.saveGState()
  ctx.translateBy(x: 0, y: canvasH)
  ctx.scaleBy(x: 1, y: -1)
  let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: true)
  NSGraphicsContext.saveGraphicsState()
  NSGraphicsContext.current = nsCtx

  let largeAttrs: [NSAttributedString.Key: Any] = [
    .font: largeFont,
    .foregroundColor: NSColor.white,
    .kern: largeKern,
  ]
  let line1 = NSAttributedString(string: spec.largeTop, attributes: largeAttrs)
  let line2 = NSAttributedString(string: spec.largeBottom, attributes: largeAttrs)
  // Align glyph cap/line box consistently with 152 px line height at top y=100.
  let largeTopOffset = (152.0 * unitScale - largeFont.ascender + largeFont.descender) / 2.0
  line1.draw(at: NSPoint(x: 72.0 * unitScale, y: 100.0 * unitScale + largeTopOffset))
  line2.draw(at: NSPoint(x: 72.0 * unitScale, y: 252.0 * unitScale + largeTopOffset))

  let smallAttrs: [NSAttributedString.Key: Any] = [
    .font: smallFont,
    .foregroundColor: nsColor(0xC9C2DC),
  ]
  let smallStr = NSAttributedString(string: spec.small, attributes: smallAttrs)
  smallStr.draw(at: NSPoint(x: 76.0 * unitScale, y: 422.0 * unitScale))

  NSGraphicsContext.restoreGraphicsState()
  ctx.restoreGState()

  guard let finalCG = ctx.makeImage() else {
    fail("could not finalize CGImage for \(spec.file)")
  }
  let rep = NSBitmapImageRep(cgImage: finalCG)
  guard let pngData = rep.representation(using: .png, properties: [:]) else {
    fail("could not encode PNG for \(spec.file)")
  }
  try pngData.write(to: framedDir.appendingPathComponent(spec.file), options: .atomic)
  print("FRAMED \(spec.file) (\(width)x\(height))")
}
