import AppKit
import Metal

/// Cell indices into the 16x16-cell sprite atlas. All art is generated in code.
enum Spr {
    static let white = 0, soilTop = 1, soil = 2, bedrock = 3, ladder = 4, rope = 5
    static let crystal0 = 6, crystal1 = 7, exit0 = 8, exit1 = 9, backwall = 10
    static let player = 16      // + Pose.rawValue
    static let warden = 32      // + Pose.rawValue
}

struct Canvas {
    static let size = 256
    var data = [UInt8](repeating: 0, count: size * size * 4)

    /// Colors are 0xRRGGBBAA.
    mutating func set(_ cell: Int, _ x: Int, _ y: Int, _ c: UInt32) {
        guard x >= 0, x < 16, y >= 0, y < 16 else { return }
        let gx = (cell % 16) * 16 + x, gy = (cell / 16) * 16 + y
        let i = (gy * Canvas.size + gx) * 4
        data[i] = UInt8(c >> 24)
        data[i + 1] = UInt8((c >> 16) & 0xff)
        data[i + 2] = UInt8((c >> 8) & 0xff)
        data[i + 3] = UInt8(c & 0xff)
    }

    mutating func fill(_ cell: Int, _ x: Int, _ y: Int, _ w: Int, _ h: Int, _ c: UInt32) {
        for yy in y..<(y + h) { for xx in x..<(x + w) { set(cell, xx, yy, c) } }
    }
}

enum Atlas {
    static func makeSprites(device: MTLDevice) -> MTLTexture {
        var c = Canvas()
        c.fill(Spr.white, 0, 0, 16, 16, 0xffffffff)
        drawSoil(&c)
        drawBedrock(&c)
        drawLadderAndRope(&c)
        drawCrystals(&c)
        drawExit(&c)
        for (x, y) in [(2, 3), (11, 6), (6, 12), (14, 14)] { c.set(Spr.backwall, x, y, 0x20223aff) }
        for (x, y) in [(7, 1), (3, 9), (12, 10)] { c.set(Spr.backwall, x, y, 0x181a2cff) }
        for pose in 0...Pose.dig.rawValue {
            drawBot(&c, cell: Spr.player + pose, pose: Pose(rawValue: pose)!, warden: false)
            drawBot(&c, cell: Spr.warden + pose, pose: Pose(rawValue: pose)!, warden: true)
        }
        return texture(device: device, width: Canvas.size, height: Canvas.size, bytes: c.data)
    }

    private static func drawSoil(_ c: inout Canvas) {
        for cell in [Spr.soilTop, Spr.soil] {
            for y in 0..<16 {
                for x in 0..<16 {
                    let h = (x * 7 + y * 13 + x * y * 3 + (x ^ y) * 5) % 17
                    var col: UInt32 = 0x7a4a2bff
                    if h < 3 { col = 0x5e3720ff } else if h == 7 || h == 11 { col = 0x8f5a36ff }
                    c.set(cell, x, y, col)
                }
            }
            // a few embedded pebbles
            c.fill(cell, 3, 6, 2, 2, 0x9a8672ff)
            c.fill(cell, 10, 10, 3, 2, 0x8d7a68ff)
            c.set(cell, 12, 4, 0x9a8672ff)
            // darker edge so tiles read as blocks
            for i in 0..<16 { c.set(cell, i, 15, 0x4c2c19ff); c.set(cell, 15, i, 0x5e3720ff) }
        }
        // mossy cap on exposed soil
        c.fill(Spr.soilTop, 0, 0, 16, 2, 0x5fae4aff)
        for x in 0..<16 {
            if x % 3 == 0 { c.set(Spr.soilTop, x, 2, 0x4a8f3aff) }
            if x % 5 == 1 { c.set(Spr.soilTop, x, 0, 0x8fd66aff) }
        }
    }

    private static func drawBedrock(_ c: inout Canvas) {
        let cell = Spr.bedrock
        c.fill(cell, 0, 0, 16, 16, 0x565d72ff)
        c.fill(cell, 0, 0, 16, 1, 0x8189a3ff)
        c.fill(cell, 0, 0, 1, 16, 0x707892ff)
        c.fill(cell, 0, 15, 16, 1, 0x343949ff)
        c.fill(cell, 15, 0, 1, 16, 0x3d4356ff)
        for (x, y) in [(4, 4), (5, 5), (6, 5), (7, 6), (10, 9), (11, 10), (11, 11), (3, 11), (12, 3)] {
            c.set(cell, x, y, 0x3d4356ff)
        }
        for (x, y) in [(5, 4), (8, 6), (11, 9), (4, 11)] { c.set(cell, x, y, 0x6b7389ff) }
    }

    private static func drawLadderAndRope(_ c: inout Canvas) {
        c.fill(Spr.ladder, 3, 0, 2, 16, 0xd9a441ff)
        c.fill(Spr.ladder, 11, 0, 2, 16, 0xd9a441ff)
        c.fill(Spr.ladder, 4, 0, 1, 16, 0xa87a26ff)
        c.fill(Spr.ladder, 12, 0, 1, 16, 0xa87a26ff)
        for y in stride(from: 2, to: 16, by: 4) {
            c.fill(Spr.ladder, 5, y, 6, 1, 0xf0c468ff)
            c.fill(Spr.ladder, 5, y + 1, 6, 1, 0x8a6420ff)
        }
        for x in 0..<16 {
            c.set(Spr.rope, x, 2, x % 4 < 2 ? 0xd8c49aff : 0xb39c70ff)
            c.set(Spr.rope, x, 3, x % 4 < 2 ? 0x9c875eff : 0x7d6a46ff)
        }
    }

    private static func drawCrystals(_ c: inout Canvas) {
        for cell in [Spr.crystal0, Spr.crystal1] {
            for y in 4...13 {
                let hw = min(y - 3, 14 - y)
                for x in (8 - hw)..<(8 + hw) {
                    var col: UInt32 = x < 8 ? 0x8ff0ffff : 0x2fb9e0ff
                    if y > 9 { col = x < 8 ? 0x4fd0f0ff : 0x1c86b8ff }
                    c.set(cell, x, y, col)
                }
            }
            c.set(cell, 6, 6, 0xffffffff)
            c.set(cell, 5, 7, 0xffffffff)
            c.set(cell, 6, 7, 0xd8fbffff)
        }
        for (x, y) in [(12, 2), (12, 3), (12, 4), (11, 3), (13, 3), (3, 11), (2, 12), (4, 12), (3, 13), (3, 12)] {
            c.set(Spr.crystal1, x, y, 0xffffffff)
        }
    }

    private static func drawExit(_ c: inout Canvas) {
        for (n, cell) in [Spr.exit0, Spr.exit1].enumerated() {
            c.fill(cell, 2, 1, 12, 15, 0x3fd67aff)
            c.fill(cell, 3, 0, 10, 1, 0x3fd67aff)
            c.fill(cell, 2, 1, 1, 15, 0x9af5baff)
            c.fill(cell, 13, 1, 1, 15, 0x1f8a4aff)
            c.fill(cell, 4, 3, 8, 13, 0x0b2416ff)
            for y in 3..<16 {
                for x in 4..<12 where (x + y * 2 + n * 3) % 6 == 0 {
                    c.set(cell, x, y, 0x7dffb0ff)
                }
                for x in 4..<12 where (x * 2 + y + n * 2) % 7 == 0 {
                    c.set(cell, x, y, 0x2f9a5eff)
                }
            }
        }
    }

    /// Draws a robot facing right. The player and the wardens share a skeleton
    /// but have different heads, proportions and palettes.
    private static func drawBot(_ c: inout Canvas, cell: Int, pose: Pose, warden: Bool) {
        let body: UInt32 = warden ? 0x4d2a70ff : 0xf08a2cff
        let bodyDark: UInt32 = warden ? 0x33194dff : 0xb85f14ff
        let head: UInt32 = warden ? 0x8a48b8ff : 0xcfe8ecff
        let limb: UInt32 = warden ? 0xa868d8ff : 0x6f8f9aff
        let accent: UInt32 = warden ? 0xff4a3aff : 0xffe04aff

        // (x, y, height) for each 2px-wide limb
        var legL = (5, 12, 4), legR = (9, 12, 4)
        var armL = (3, 7, 4), armR = (11, 7, 4)
        switch pose {
        case .stand: break
        case .run0: legL = (4, 12, 3); legR = (10, 12, 4); armL = (3, 8, 3); armR = (11, 6, 3)
        case .run1: legL = (6, 12, 4); legR = (8, 12, 3); armL = (3, 7, 3); armR = (11, 8, 3)
        case .run2: legL = (5, 12, 4); legR = (10, 12, 3); armL = (3, 6, 3); armR = (11, 8, 3)
        case .climb0: legL = (5, 12, 4); legR = (9, 12, 2); armL = (3, 3, 5); armR = (11, 7, 4)
        case .climb1: legL = (5, 12, 2); legR = (9, 12, 4); armL = (3, 7, 4); armR = (11, 3, 5)
        case .hang0: legL = (6, 12, 4); legR = (8, 12, 4); armL = (3, 1, 7); armR = (11, 1, 7)
        case .hang1: legL = (5, 12, 3); legR = (9, 12, 4); armL = (3, 1, 7); armR = (11, 1, 7)
        case .fall: legL = (4, 12, 3); legR = (10, 12, 3); armL = (2, 4, 4); armR = (12, 4, 4)
        case .dig: armR = (11, 9, 2)
        }
        c.fill(cell, legL.0, legL.1, 2, legL.2, limb)
        c.fill(cell, legR.0, legR.1, 2, legR.2, limb)
        c.fill(cell, armL.0, armL.1, 2, armL.2, limb)
        c.fill(cell, armR.0, armR.1, 2, armR.2, limb)
        c.fill(cell, 5, 7, 6, 5, body)
        c.fill(cell, 5, 11, 6, 1, bodyDark)

        if warden {
            c.fill(cell, 4, 2, 8, 5, head)
            c.fill(cell, 5, 1, 6, 1, head)
            c.set(cell, 4, 0, accent); c.set(cell, 4, 1, head)
            c.set(cell, 11, 0, accent); c.set(cell, 11, 1, head)
            c.fill(cell, 7, 3, 4, 2, 0x1a0a22ff)
            c.fill(cell, 8, 3, 2, 2, accent)
            c.set(cell, 9, 3, 0xffe08aff)
            c.fill(cell, 5, 9, 6, 1, bodyDark)
        } else {
            c.fill(cell, 5, 2, 6, 5, head)
            c.fill(cell, 7, 0, 1, 2, limb)
            c.set(cell, 7, 0, accent)
            c.fill(cell, 7, 3, 4, 2, 0x16303aff)
            c.set(cell, 9, 3, 0x7df5ffff)
            c.set(cell, 10, 3, 0x7df5ffff)
            c.fill(cell, 7, 8, 2, 2, accent)
        }
        if pose == .dig {
            // melter beam angled down and forward
            c.fill(cell, 13, 9, 1, 2, accent)
            c.fill(cell, 14, 11, 1, 2, accent)
            c.fill(cell, 15, 13, 1, 3, 0xffffffff)
        }
    }

    // MARK: Font

    static let fontCellW = 32, fontCellH = 48, fontCols = 16, fontRows = 6

    /// Renders printable ASCII into a grid texture. Returns the texture and the
    /// glyph advance in texture pixels.
    static func makeFont(device: MTLDevice) -> (MTLTexture, Float) {
        let w = fontCellW * fontCols, h = fontCellH * fontRows
        var data = [UInt8](repeating: 0, count: w * h * 4)
        let font = NSFont.monospacedSystemFont(ofSize: 34, weight: .heavy)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.white]
        let advance = ("M" as NSString).size(withAttributes: attrs).width
        data.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            let ns = NSGraphicsContext(cgContext: ctx, flipped: false)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = ns
            for code in 32...126 {
                let i = code - 32
                let col = i % fontCols, row = i / fontCols
                let s = String(UnicodeScalar(UInt8(code))) as NSString
                let x = CGFloat(col * fontCellW) + (CGFloat(fontCellW) - advance) / 2
                let y = CGFloat(h - (row + 1) * fontCellH) + 3
                s.draw(at: NSPoint(x: x, y: y), withAttributes: attrs)
            }
            NSGraphicsContext.restoreGraphicsState()
        }
        // Keep coverage in alpha only so tinting works with straight-alpha blending.
        for i in stride(from: 0, to: data.count, by: 4) {
            data[i] = 255; data[i + 1] = 255; data[i + 2] = 255
        }
        return (texture(device: device, width: w, height: h, bytes: data), Float(advance))
    }

    private static func texture(device: MTLDevice, width: Int, height: Int, bytes: [UInt8]) -> MTLTexture {
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: width,
                                                            height: height, mipmapped: false)
        desc.usage = .shaderRead
        let tex = device.makeTexture(descriptor: desc)!
        bytes.withUnsafeBytes { buf in
            tex.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0,
                        withBytes: buf.baseAddress!, bytesPerRow: width * 4)
        }
        return tex
    }
}
