#!/usr/bin/env swift
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: make-icon.swift <output.icns>\n", stderr)
    exit(1)
}

let outURL = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)

func renderPNGData(pixelSize: Int) throws -> Data {
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    guard let ctx = CGContext(
        data: nil,
        width: pixelSize,
        height: pixelSize,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        throw NSError(domain: "IconGen", code: 1)
    }

    let w = CGFloat(pixelSize)
    let rect = CGRect(x: 0, y: 0, width: w, height: w)
    let inset = w * 0.08
    let cardRect = rect.insetBy(dx: inset, dy: inset)
    let corner = cardRect.width * 0.22

    let cardPath = CGPath(roundedRect: cardRect, cornerWidth: corner, cornerHeight: corner, transform: nil)
    ctx.saveGState()
    ctx.addPath(cardPath)
    ctx.clip()

    let colors = [
        CGColor(colorSpace: colorSpace, components: [0.08, 0.11, 0.16, 1.0])!,
        CGColor(colorSpace: colorSpace, components: [0.15, 0.20, 0.28, 1.0])!,
    ] as CFArray
    if let grad = CGGradient(colorsSpace: colorSpace, colors: colors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(
            grad,
            start: CGPoint(x: cardRect.minX, y: cardRect.maxY),
            end: CGPoint(x: cardRect.maxX, y: cardRect.minY),
            options: []
        )
    }
    ctx.restoreGState()

    ctx.addPath(cardPath)
    ctx.setStrokeColor(CGColor(colorSpace: colorSpace, components: [1.0, 1.0, 1.0, 0.16])!)
    ctx.setLineWidth(max(1.0, w * 0.014))
    ctx.strokePath()

    let palette: [CGColor] = [
        CGColor(colorSpace: colorSpace, components: [0.14, 0.18, 0.24, 1.0])!,
        CGColor(colorSpace: colorSpace, components: [0.07, 0.36, 0.20, 1.0])!,
        CGColor(colorSpace: colorSpace, components: [0.14, 0.62, 0.29, 1.0])!,
        CGColor(colorSpace: colorSpace, components: [0.22, 0.85, 0.38, 1.0])!,
    ]
    let levels: [[Int]] = [
        [1, 2, 1, 3],
        [0, 3, 2, 2],
        [2, 1, 3, 3],
        [1, 2, 2, 3],
    ]
    let pad = cardRect.width * 0.18
    let inner = cardRect.insetBy(dx: pad, dy: pad)
    let gap = inner.width * 0.08
    let cell = (inner.width - gap * 3) / 4.0
    let cellRadius = cell * 0.24

    for r in 0..<4 {
        for c in 0..<4 {
            let x = inner.minX + CGFloat(c) * (cell + gap)
            let y = inner.minY + CGFloat(r) * (cell + gap)
            let cellRect = CGRect(x: x, y: y, width: cell, height: cell)
            let cellPath = CGPath(roundedRect: cellRect, cornerWidth: cellRadius, cornerHeight: cellRadius, transform: nil)
            ctx.addPath(cellPath)
            ctx.setFillColor(palette[levels[r][c]])
            ctx.fillPath()
        }
    }

    guard let cgImage = ctx.makeImage() else { throw NSError(domain: "IconGen", code: 2) }
    let mutableData = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(mutableData as CFMutableData, UTType.png.identifier as CFString, 1, nil) else {
        throw NSError(domain: "IconGen", code: 3)
    }
    CGImageDestinationAddImage(dest, cgImage, nil)
    guard CGImageDestinationFinalize(dest) else {
        throw NSError(domain: "IconGen", code: 4)
    }
    return mutableData as Data
}

// Standard macOS ICNS container embedding PNG chunks (icp4..ic10)
let icnsEntries: [(String, Int)] = [
    ("icp4", 16),
    ("icp5", 32),
    ("ic11", 32),
    ("icp6", 64),
    ("ic12", 64),
    ("ic07", 128),
    ("ic13", 256),
    ("ic08", 256),
    ("ic14", 512),
    ("ic09", 512),
    ("ic10", 1024),
]

func appendBE32(_ data: inout Data, _ val: UInt32) {
    var be = val.bigEndian
    withUnsafeBytes(of: &be) { data.append(contentsOf: $0) }
}

var body = Data()
for (fourCC, px) in icnsEntries {
    let png = try renderPNGData(pixelSize: px)
    body.append(fourCC.data(using: .ascii)!)
    appendBE32(&body, UInt32(8 + png.count))
    body.append(png)
}

var icns = Data()
icns.append("icns".data(using: .ascii)!)
appendBE32(&icns, UInt32(8 + body.count))
icns.append(body)
try icns.write(to: outURL, options: .atomic)
