// Genera Resources/AppIcon.icns: swift scripts/make-icon.swift
import AppKit

let size: CGFloat = 1024
let img = NSImage(size: NSSize(width: size, height: size))
img.lockFocus()
let ctx = NSGraphicsContext.current!.cgContext

// Squircle de macOS (margen de 100 px como los iconos del sistema).
let inset: CGFloat = 100
let rect = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
let radius = rect.width * 0.225
let shape = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)

// Sombra suave
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 36, color: NSColor.black.withAlphaComponent(0.45).cgColor)
ctx.addPath(shape)
ctx.setFillColor(NSColor.black.cgColor)
ctx.fillPath()
ctx.restoreGState()

// Fondo: degradado grafito
ctx.saveGState()
ctx.addPath(shape)
ctx.clip()
let bg = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [
    NSColor(red: 0.20, green: 0.21, blue: 0.26, alpha: 1).cgColor,
    NSColor(red: 0.09, green: 0.10, blue: 0.13, alpha: 1).cgColor,
] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(bg, start: CGPoint(x: rect.midX, y: rect.maxY), end: CGPoint(x: rect.midX, y: rect.minY), options: [])

// Brillo cálido en la esquina superior derecha
let glow = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [
    NSColor(red: 0.85, green: 0.47, blue: 0.34, alpha: 0.30).cgColor,
    NSColor(red: 0.85, green: 0.47, blue: 0.34, alpha: 0).cgColor,
] as CFArray, locations: [0, 1])!
ctx.drawRadialGradient(glow, startCenter: CGPoint(x: rect.maxX - 150, y: rect.maxY - 150), startRadius: 0,
                       endCenter: CGPoint(x: rect.maxX - 150, y: rect.maxY - 150), endRadius: 520, options: [])
ctx.restoreGState()

// Borde interior sutil
ctx.addPath(CGPath(roundedRect: rect.insetBy(dx: 2, dy: 2), cornerWidth: radius - 2, cornerHeight: radius - 2, transform: nil))
ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.10).cgColor)
ctx.setLineWidth(4)
ctx.strokePath()

// Prompt "›"
ctx.setLineCap(.round)
ctx.setLineJoin(.round)
ctx.setStrokeColor(NSColor(white: 0.93, alpha: 1).cgColor)
ctx.setLineWidth(62)
ctx.move(to: CGPoint(x: 300, y: 650))
ctx.addLine(to: CGPoint(x: 445, y: 512))
ctx.addLine(to: CGPoint(x: 300, y: 374))
ctx.strokePath()

// Cursor "_" naranja
ctx.setStrokeColor(NSColor(red: 0.85, green: 0.47, blue: 0.34, alpha: 1).cgColor)
ctx.move(to: CGPoint(x: 510, y: 374))
ctx.addLine(to: CGPoint(x: 690, y: 374))
ctx.strokePath()

// Chispa de 4 puntas
func spark(center c: CGPoint, r: CGFloat, waist: CGFloat) -> CGPath {
    let p = CGMutablePath()
    p.move(to: CGPoint(x: c.x, y: c.y + r))
    p.addQuadCurve(to: CGPoint(x: c.x + r, y: c.y), control: CGPoint(x: c.x + waist, y: c.y + waist))
    p.addQuadCurve(to: CGPoint(x: c.x, y: c.y - r), control: CGPoint(x: c.x + waist, y: c.y - waist))
    p.addQuadCurve(to: CGPoint(x: c.x - r, y: c.y), control: CGPoint(x: c.x - waist, y: c.y - waist))
    p.addQuadCurve(to: CGPoint(x: c.x, y: c.y + r), control: CGPoint(x: c.x - waist, y: c.y + waist))
    return p
}
ctx.addPath(spark(center: CGPoint(x: 690, y: 655), r: 95, waist: 14))
ctx.setFillColor(NSColor(red: 0.91, green: 0.55, blue: 0.40, alpha: 1).cgColor)
ctx.fillPath()

img.unlockFocus()

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "build/icon-1024.png"
let rep = NSBitmapImageRep(data: img.tiffRepresentation!)!
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print(out)
