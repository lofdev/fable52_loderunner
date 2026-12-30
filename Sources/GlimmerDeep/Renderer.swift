import AppKit
import MetalKit

let screenW: Float = 384
let screenH: Float = 256

private let shaderSource = """
#include <metal_stdlib>
using namespace metal;

struct Inst { float4 rect; float4 uv; float4 color; };
struct VOut { float4 pos [[position]]; float2 uv; float4 color; };

vertex VOut vmain(uint vid [[vertex_id]], uint iid [[instance_id]],
                  const device Inst *insts [[buffer(0)]],
                  constant float2 &screen [[buffer(1)]]) {
    float2 c = float2(vid & 1, (vid >> 1) & 1);
    Inst i = insts[iid];
    float2 p = i.rect.xy + c * i.rect.zw;
    VOut o;
    o.pos = float4(p.x / screen.x * 2.0 - 1.0, 1.0 - p.y / screen.y * 2.0, 0.0, 1.0);
    o.uv = mix(i.uv.xy, i.uv.zw, c);
    o.color = i.color;
    return o;
}

fragment float4 fmain(VOut in [[stage_in]], texture2d<float> tex [[texture(0)]],
                      sampler smp [[sampler(0)]]) {
    return tex.sample(smp, in.uv) * in.color;
}
"""

struct Inst {
    var rect: SIMD4<Float>
    var uv: SIMD4<Float>
    var color: SIMD4<Float>
}

typealias RGBA = SIMD4<Float>

final class Renderer: NSObject, MTKViewDelegate {
    let device: MTLDevice
    let queue: MTLCommandQueue
    let pipeline: MTLRenderPipelineState
    let nearest: MTLSamplerState
    let linear: MTLSamplerState
    let atlas: MTLTexture
    let font: MTLTexture
    let fontAdvance: Float
    let game: Game

    private var sprites: [Inst] = []
    private var texts: [Inst] = []
    private var lastTime = CACurrentMediaTime()

    init(device: MTLDevice, game: Game) {
        self.device = device
        self.game = game
        queue = device.makeCommandQueue()!
        let lib = try! device.makeLibrary(source: shaderSource, options: nil)
        let pd = MTLRenderPipelineDescriptor()
        pd.vertexFunction = lib.makeFunction(name: "vmain")
        pd.fragmentFunction = lib.makeFunction(name: "fmain")
        let ca = pd.colorAttachments[0]!
        ca.pixelFormat = .bgra8Unorm
        ca.isBlendingEnabled = true
        ca.sourceRGBBlendFactor = .sourceAlpha
        ca.destinationRGBBlendFactor = .oneMinusSourceAlpha
        ca.sourceAlphaBlendFactor = .one
        ca.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        pipeline = try! device.makeRenderPipelineState(descriptor: pd)

        let sd = MTLSamplerDescriptor()
        sd.minFilter = .nearest
        sd.magFilter = .nearest
        nearest = device.makeSamplerState(descriptor: sd)!
        sd.minFilter = .linear
        sd.magFilter = .linear
        linear = device.makeSamplerState(descriptor: sd)!

        atlas = Atlas.makeSprites(device: device)
        (font, fontAdvance) = Atlas.makeFont(device: device)
        super.init()
    }

    // MARK: MTKViewDelegate

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        let now = CACurrentMediaTime()
        let dt = min(now - lastTime, 1.0 / 20.0)
        lastTime = now
        game.update(dt)
        guard let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
              let cb = queue.makeCommandBuffer() else { return }
        encode(cb, pass: pass, width: Double(view.drawableSize.width), height: Double(view.drawableSize.height))
        cb.present(drawable)
        cb.commit()
    }

    func encode(_ cb: MTLCommandBuffer, pass: MTLRenderPassDescriptor, width: Double, height: Double) {
        buildScene()
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        guard let enc = cb.makeRenderCommandEncoder(descriptor: pass) else { return }
        let scale = min(width / Double(screenW), height / Double(screenH))
        let vw = Double(screenW) * scale, vh = Double(screenH) * scale
        enc.setViewport(MTLViewport(originX: (width - vw) / 2, originY: (height - vh) / 2,
                                    width: vw, height: vh, znear: 0, zfar: 1))
        let all = sprites + texts
        if !all.isEmpty, let buf = device.makeBuffer(bytes: all, length: MemoryLayout<Inst>.stride * all.count) {
            var screen = SIMD2<Float>(screenW, screenH)
            enc.setRenderPipelineState(pipeline)
            enc.setVertexBuffer(buf, offset: 0, index: 0)
            enc.setVertexBytes(&screen, length: MemoryLayout<SIMD2<Float>>.stride, index: 1)
            if !sprites.isEmpty {
                enc.setFragmentTexture(atlas, index: 0)
                enc.setFragmentSamplerState(nearest, index: 0)
                enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4,
                                   instanceCount: sprites.count, baseInstance: 0)
            }
            if !texts.isEmpty {
                enc.setFragmentTexture(font, index: 0)
                enc.setFragmentSamplerState(linear, index: 0)
                enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4,
                                   instanceCount: texts.count, baseInstance: sprites.count)
            }
        }
        enc.endEncoding()
    }

    /// Renders one frame to an offscreen texture (used by --snapshot).
    func snapshot(width: Int, height: Int) -> CGImage? {
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width,
                                                            height: height, mipmapped: false)
        desc.usage = [.renderTarget, .shaderRead]
        desc.storageMode = .managed
        guard let target = device.makeTexture(descriptor: desc), let cb = queue.makeCommandBuffer() else { return nil }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].storeAction = .store
        encode(cb, pass: pass, width: Double(width), height: Double(height))
        if let blit = cb.makeBlitCommandEncoder() {
            blit.synchronize(resource: target)
            blit.endEncoding()
        }
        cb.commit()
        cb.waitUntilCompleted()
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        target.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        let info = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: info), provider: provider,
                       decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    // MARK: Draw helpers

    private func sprite(_ cell: Int, _ x: Float, _ y: Float, w: Float = 16, h: Float = 16,
                        flip: Bool = false, color: RGBA = RGBA(1, 1, 1, 1)) {
        let e: Float = 0.02
        let cx = Float(cell % 16) * 16, cy = Float(cell / 16) * 16
        var u0 = (cx + e) / 256, u1 = (cx + 16 - e) / 256
        if flip { swap(&u0, &u1) }
        sprites.append(Inst(rect: SIMD4(x, y, w, h),
                            uv: SIMD4(u0, (cy + e) / 256, u1, (cy + 16 - e) / 256), color: color))
    }

    /// Draws the bottom `f` fraction of a tile (for melting / regrowing soil).
    private func spriteBottom(_ cell: Int, _ x: Float, _ y: Float, _ f: Float) {
        let e: Float = 0.02
        let cx = Float(cell % 16) * 16, cy = Float(cell / 16) * 16
        let top = 16 * (1 - f)
        sprites.append(Inst(rect: SIMD4(x, y + top, 16, 16 - top),
                            uv: SIMD4((cx + e) / 256, (cy + top + e) / 256, (cx + 16 - e) / 256, (cy + 16 - e) / 256),
                            color: RGBA(1, 1, 1, 1)))
    }

    private func rect(_ x: Float, _ y: Float, _ w: Float, _ h: Float, _ color: RGBA) {
        sprite(Spr.white, x, y, w: w, h: h, color: color)
    }

    private func textWidth(_ s: String, _ h: Float) -> Float {
        Float(s.count) * h * fontAdvance / Float(Atlas.fontCellH)
    }

    private func text(_ s: String, _ x: Float, _ y: Float, _ h: Float, _ color: RGBA = RGBA(1, 1, 1, 1)) {
        let cw = Float(Atlas.fontCellW), ch = Float(Atlas.fontCellH)
        let tw = cw * Float(Atlas.fontCols), th = ch * Float(Atlas.fontRows)
        let step = h * fontAdvance / ch
        let quadW = h * cw / ch
        var pen = x - (quadW - step) / 2
        for u in s.unicodeScalars {
            let code = Int(u.value)
            if code > 32 && code <= 126 {
                let i = code - 32
                let u0 = Float(i % Atlas.fontCols) * cw / tw, v0 = Float(i / Atlas.fontCols) * ch / th
                texts.append(Inst(rect: SIMD4(pen, y, quadW, h),
                                  uv: SIMD4(u0, v0, u0 + cw / tw, v0 + ch / th), color: color))
            }
            pen += step
        }
    }

    private func textCentered(_ s: String, _ y: Float, _ h: Float, _ color: RGBA = RGBA(1, 1, 1, 1)) {
        let x = (screenW - textWidth(s, h)) / 2
        text(s, x + 1, y + 1, h, RGBA(0, 0, 0, 0.7 * color.w))
        text(s, x, y, h, color)
    }

    // MARK: Scene

    private func buildScene() {
        sprites.removeAll(keepingCapacity: true)
        texts.removeAll(keepingCapacity: true)
        rect(0, 0, screenW, screenH, RGBA(0.035, 0.04, 0.085, 1))
        if game.state == .title {
            drawTitle()
        } else {
            drawLevel()
            drawHUD()
            drawOverlay()
        }
    }

    private func drawLevel() {
        let g = game
        let time = Float(g.time)
        for y in 0..<GH {
            for x in 0..<GW {
                let i = y * GW + x
                let fx = Float(x * 16), fy = Float(y * 16)
                sprite(Spr.backwall, fx, fy)
                switch g.tiles[i] {
                case .soil:
                    let above = y > 0 ? g.tiles[i - GW] : Tile.empty
                    let cell = (above == .soil || above == .bedrock) ? Spr.soil : Spr.soilTop
                    if let age = g.holes[i] {
                        var f: Float = 0
                        if age < holeOpen {
                            f = Float(1 - age / holeOpen)
                        } else if age > holeLife - holeClose {
                            f = Float((age - (holeLife - holeClose)) / holeClose)
                        }
                        if f > 0 { spriteBottom(cell, fx, fy, f) }
                    } else {
                        sprite(cell, fx, fy)
                    }
                case .bedrock: sprite(Spr.bedrock, fx, fy)
                case .ladder: sprite(Spr.ladder, fx, fy)
                case .rope: sprite(Spr.rope, fx, fy)
                case .crystal:
                    let sparkle = Int(time * 4 + Float(x * 3 + y)) % 5 == 0
                    sprite(sparkle ? Spr.crystal1 : Spr.crystal0, fx, fy + sin(time * 3 + Float(x)) * 1.2)
                case .exit:
                    let pulse = 0.8 + 0.2 * sin(time * 6)
                    sprite(Int(time * 6) % 2 == 0 ? Spr.exit0 : Spr.exit1, fx, fy, color: RGBA(pulse, 1, pulse, 1))
                default: break
                }
            }
        }

        for w in g.wardens where w.alive {
            let a = w.a
            var x = Float(a.px * 16), y = Float(a.py * 16)
            var pose = g.pose(of: a)
            if w.inHole && !w.escaping {
                pose = .fall
                x += sin(time * 22) * 0.7
                y += 1
            }
            sprite(Spr.warden + pose.rawValue, x, y, flip: a.facing < 0)
            if w.carrying { sprite(Spr.crystal0, x + 4, y - 7, w: 8, h: 8) }
        }

        let p = g.player
        let px = Float(p.px * 16), py = Float(p.py * 16)
        if g.state == .dying {
            let k = Float(min(g.stateTime / 0.6, 1))
            if k < 1 {
                let s = 16 * (1 - k)
                sprite(Spr.player + Pose.fall.rawValue, px + (16 - s) / 2, py + (16 - s) / 2, w: s, h: s,
                       color: RGBA(1, 1 - k, 1 - k, 1))
            }
        } else if g.state == .clear {
            let k = Float(min(g.stateTime / 0.8, 1))
            sprite(Spr.player + Pose.stand.rawValue, px, py - k * 6, color: RGBA(1, 1, 1, 1 - k))
        } else {
            let pose = g.pose(of: p, digging: g.digTimer > 0)
            sprite(Spr.player + pose.rawValue, px, py, flip: p.facing < 0)
        }

        for pt in g.particles {
            var c = pt.color
            c.w = max(0, pt.life / pt.maxLife)
            rect(pt.x - pt.size / 2, pt.y - pt.size / 2, pt.size, pt.size, c)
        }
    }

    private func drawHUD() {
        let g = game
        let y0 = Float(GH * 16)
        rect(0, y0, screenW, screenH - y0, RGBA(0.07, 0.075, 0.13, 1))
        rect(0, y0, screenW, 1, RGBA(0.25, 0.28, 0.42, 1))
        let h: Float = 10, ty = y0 + 3.5
        text("SCORE " + String(format: "%06d", g.score), 6, ty, h, RGBA(1, 0.88, 0.4, 1))
        let mid = "LEVEL \(g.levelIndex + 1)  \(levels[g.levelIndex].name)"
        text(mid, (screenW - textWidth(mid, h)) / 2, ty, h, RGBA(0.8, 0.85, 0.95, 1))
        let right = "x\(g.crystalsLeft)   x\(max(g.lives, 0))"
        let rx = screenW - 6 - textWidth(right, h)
        text(right, rx, ty, h, RGBA(0.75, 0.95, 1, 1))
        sprite(Spr.crystal0, rx - 12, y0 + 2, w: 12, h: 12)
        let livesX = rx + textWidth("x\(g.crystalsLeft)   ", h)
        sprite(Spr.player + Pose.stand.rawValue, livesX - 12, y0 + 2, w: 12, h: 12)
    }

    private func banner(_ title: String, _ sub: String?, _ color: RGBA) {
        rect(0, 92, screenW, 52, RGBA(0, 0, 0, 0.72))
        rect(0, 92, screenW, 1, color * RGBA(1, 1, 1, 0.6))
        rect(0, 143, screenW, 1, color * RGBA(1, 1, 1, 0.6))
        textCentered(title, sub == nil ? 107 : 100, 22, color)
        if let sub { textCentered(sub, 126, 10, RGBA(0.85, 0.88, 0.95, 1)) }
    }

    private func drawOverlay() {
        let g = game
        if g.paused {
            banner("PAUSED", "PRESS P TO RESUME", RGBA(1, 1, 1, 1))
            return
        }
        switch g.state {
        case .ready:
            banner("LEVEL \(g.levelIndex + 1)", levels[g.levelIndex].name, RGBA(0.6, 0.95, 1, 1))
        case .clear:
            banner("LEVEL CLEAR", "+500 BONUS", RGBA(0.5, 1, 0.65, 1))
        case .gameOver:
            banner("GAME OVER", "SCORE \(g.score)   PRESS SPACE", RGBA(1, 0.45, 0.35, 1))
        case .won:
            banner("YOU ESCAPED!", "FINAL SCORE \(g.score)   PRESS SPACE", RGBA(1, 0.88, 0.4, 1))
        case .playing:
            if g.exitOpen && g.stateTime.truncatingRemainder(dividingBy: 1) < 0.6 {
                textCentered("THE EXIT IS OPEN", 3, 9, RGBA(0.5, 1, 0.65, 0.9))
            }
        default: break
        }
    }

    private func drawTitle() {
        let time = Float(game.time)
        for x in 0..<GW {
            sprite(Spr.soilTop, Float(x * 16), 208)
            sprite(Spr.soil, Float(x * 16), 224)
            sprite(Spr.bedrock, Float(x * 16), 240)
        }
        for (n, x) in [40, 120, 248, 328].enumerated() {
            sprite(Spr.crystal0, Float(x), 190 + sin(time * 3 + Float(n)) * 2)
        }
        let span = screenW + 140
        let rx = (time * 62).truncatingRemainder(dividingBy: span) - 20
        let runs = [Pose.run0, .run1, .run2, .run1]
        sprite(Spr.player + runs[Int(time * 12) % 4].rawValue, rx, 192)
        sprite(Spr.warden + runs[Int(time * 10) % 4].rawValue, rx - 50, 192)
        sprite(Spr.warden + runs[Int(time * 10 + 2) % 4].rawValue, rx - 76, 192)

        textCentered("GLIMMER DEEP", 26, 42, RGBA(0.55, 0.93, 1, 1))
        textCentered("GATHER EVERY CRYSTAL, THEN REACH THE EXIT", 76, 10, RGBA(0.85, 0.88, 0.95, 1))
        let keys: [(String, String)] = [
            ("ARROWS / WASD", "RUN, CLIMB, DROP"),
            ("Z  /  X", "MELT THE FLOOR LEFT / RIGHT"),
            ("P    R    ESC", "PAUSE, RETRY LEVEL, QUIT TO TITLE"),
        ]
        for (n, k) in keys.enumerated() {
            let y = 100 + Float(n) * 15
            text(k.0, 150 - textWidth(k.0, 10), y, 10, RGBA(1, 0.88, 0.4, 1))
            text(k.1, 164, y, 10, RGBA(0.8, 0.85, 0.95, 1))
        }
        if time.truncatingRemainder(dividingBy: 1) < 0.65 {
            textCentered("PRESS SPACE TO START", 160, 14, RGBA(1, 1, 1, 1))
        }
    }
}
