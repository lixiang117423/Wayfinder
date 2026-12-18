// 程序化生成 Wayfinder macOS 原生矢量风格应用图标 PNG（1024x1024）

import AppKit
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: swift generate_icon.swift <output_png_path>\n", stderr)
    exit(1)
}

let outputPath = CommandLine.arguments[1]
let size = NSSize(width: 1024, height: 1024)

let image = NSImage(size: size)
image.lockFocus()

let rect = NSRect(origin: .zero, size: size)
let insetRect = rect.insetBy(dx: 76, dy: 76)
let bgPath = NSBezierPath(roundedRect: insetRect, xRadius: 210, yRadius: 210)

// 深邃现代蓝渐变背景（符合 macOS Squircle 图标质感）
let gradient = NSGradient(
    colors: [
        NSColor(calibratedRed: 0.08, green: 0.44, blue: 0.92, alpha: 1.0),
        NSColor(calibratedRed: 0.04, green: 0.24, blue: 0.62, alpha: 1.0)
    ]
)!
gradient.draw(in: bgPath, angle: -65)

// 顶部柔和光泽
let highlightPath = NSBezierPath(
    roundedRect: NSRect(x: 112, y: 520, width: 800, height: 390),
    xRadius: 170,
    yRadius: 170
)
NSColor.white.withAlphaComponent(0.10).setFill()
highlightPath.fill()

// 简洁双栏文件夹轮廓卡片
let folderBack = NSBezierPath(
    roundedRect: NSRect(x: 210, y: 260, width: 604, height: 420),
    xRadius: 56,
    yRadius: 56
)
NSColor.white.withAlphaComponent(0.22).setFill()
folderBack.fill()

// 左窗格卡片
let leftPane = NSBezierPath(
    roundedRect: NSRect(x: 242, y: 292, width: 254, height: 344),
    xRadius: 34,
    yRadius: 34
)
NSColor.white.withAlphaComponent(0.92).setFill()
leftPane.fill()

// 右窗格卡片
let rightPane = NSBezierPath(
    roundedRect: NSRect(x: 528, y: 292, width: 254, height: 344),
    xRadius: 34,
    yRadius: 34
)
NSColor.white.withAlphaComponent(0.76).setFill()
rightPane.fill()

// 指南针菱形指针（象征 Wayfinder）
let center = NSPoint(x: 512, y: 464)
let northNeedle = NSBezierPath()
northNeedle.move(to: NSPoint(x: center.x, y: center.y + 150))
northNeedle.line(to: NSPoint(x: center.x - 48, y: center.y))
northNeedle.line(to: NSPoint(x: center.x + 48, y: center.y))
northNeedle.close()
NSColor(calibratedRed: 0.05, green: 0.36, blue: 0.86, alpha: 1.0).setFill()
northNeedle.fill()

let southNeedle = NSBezierPath()
southNeedle.move(to: NSPoint(x: center.x, y: center.y - 150))
southNeedle.line(to: NSPoint(x: center.x - 48, y: center.y))
southNeedle.line(to: NSPoint(x: center.x + 48, y: center.y))
southNeedle.close()
NSColor(calibratedRed: 0.96, green: 0.42, blue: 0.22, alpha: 1.0).setFill()
southNeedle.fill()

let hub = NSBezierPath(ovalIn: NSRect(x: center.x - 24, y: center.y - 24, width: 48, height: 48))
NSColor.white.setFill()
hub.fill()

image.unlockFocus()

guard let tiff = image.tiffRepresentation,
      let rep = NSBitmapImageRep(data: tiff),
      let pngData = rep.representation(using: .png, properties: [:]) else {
    fputs("Failed to render icon PNG\n", stderr)
    exit(1)
}

try pngData.write(to: URL(fileURLWithPath: outputPath))
print("Generated icon PNG: \(outputPath)")
