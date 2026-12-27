#!/usr/bin/env swift
// make_env_icon.swift — overlays a visible, labeled border frame on the app icon
// for non-production builds (REQ-012). Unframed icon = production.
// Usage: swift tools/icons/make_env_icon.swift <base.png> <LABEL> <RRGGBB> <out.png>
// Geometry matches tools/icons/make_icon.swift: 1024 canvas, 824 squircle art, radius 185.

import AppKit
import CoreGraphics

let a = CommandLine.arguments
guard a.count == 5, let base = NSImage(contentsOfFile: a[1]) else {
    FileHandle.standardError.write(Data("usage: make_env_icon.swift <base.png> <LABEL> <RRGGBB> <out.png>\n".utf8)); exit(2)
}
let label = a[2], hex = UInt32(a[3], radix: 16) ?? 0xFF9500
let color = NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
                    blue: CGFloat(hex & 255) / 255, alpha: 1)

let size = 1024, art: CGFloat = 824, margin = (1024 - art) / 2, radius: CGFloat = 185, stroke: CGFloat = 44
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                           bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
base.draw(in: NSRect(x: 0, y: 0, width: size, height: size))

// Border: stroked along the inside edge of the squircle art area.
let frame = NSRect(x: margin, y: margin, width: art, height: art).insetBy(dx: stroke / 2, dy: stroke / 2)
let path = NSBezierPath(roundedRect: frame, xRadius: radius - stroke / 2, yRadius: radius - stroke / 2)
path.lineWidth = stroke
color.setStroke()
path.stroke()

// Label pill centred on the bottom edge of the border.
let pill = NSRect(x: 1024 / 2 - 190, y: margin + 6, width: 380, height: 150)
color.setFill()
NSBezierPath(roundedRect: pill, xRadius: 75, yRadius: 75).fill()
let attrs: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: 104, weight: .heavy), .foregroundColor: NSColor.white, .kern: 6]
let text = NSAttributedString(string: label, attributes: attrs)
let ts = text.size()
text.draw(at: NSPoint(x: pill.midX - ts.width / 2, y: pill.midY - ts.height / 2))
NSGraphicsContext.restoreGraphicsState()

try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: a[4]))
