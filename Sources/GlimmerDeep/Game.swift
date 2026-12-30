import Foundation

let GW = 24
let GH = 15

let holeLife = 7.0      // seconds a melted hole stays open
let holeOpen = 0.25     // melt animation
let holeClose = 0.7     // regrow animation

enum Tile { case empty, soil, bedrock, ladder, rope, crystal, hiddenLadder, hiddenExit, exit }
enum Pose: Int { case stand, run0, run1, run2, climb0, climb1, hang0, hang1, fall, dig }
enum GameState { case title, ready, playing, dying, clear, gameOver, won }
enum Press { case start, digLeft, digRight, pause, restart, escape }

struct Input {
    var left = false, right = false, up = false, down = false
}

struct Particle {
    var x: Float, y: Float, vx: Float, vy: Float
    var life: Float, maxLife: Float
    var color: SIMD4<Float>
    var size: Float
}

/// Something that moves from tile to tile with interpolation.
final class Actor {
    var x = 0, y = 0, tx = 0, ty = 0
    var t = 0.0
    var speed = 1.0
    var moving = false
    var falling = false
    var facing = 1
    var animTime = 0.0

    var px: Double { moving ? Double(x) + Double(tx - x) * t : Double(x) }
    var py: Double { moving ? Double(y) + Double(ty - y) * t : Double(y) }

    func place(_ nx: Int, _ ny: Int) {
        x = nx; y = ny; tx = nx; ty = ny
        t = 0; moving = false; falling = false
    }

    func start(_ nx: Int, _ ny: Int, speed s: Double, falling f: Bool = false) {
        tx = nx; ty = ny; t = 0; speed = s; moving = true; falling = f
    }

    /// Advances the current move and returns the time left over.
    func step(_ dt: Double) -> Double {
        let need = (1 - t) / speed
        if dt >= need {
            x = tx; y = ty; t = 0; moving = false
            return dt - need
        }
        t += dt * speed
        return 0
    }
}

final class Warden {
    let a = Actor()
    var inHole = false
    var escaping = false
    var carrying = false
    var trapped = 0.0
    var dead = 0.0
    var alive: Bool { dead <= 0 }
}

final class Game {
    var tiles = [Tile](repeating: .empty, count: GW * GH)
    var holes: [Int: Double] = [:]          // tile index -> age
    let player = Actor()
    var wardens: [Warden] = []
    var particles: [Particle] = []

    var state = GameState.title
    var stateTime = 0.0
    var time = 0.0
    var paused = false

    var levelIndex = 0
    var lives = 3
    var score = 0
    var crystalsLeft = 0
    var exitOpen = false

    var input = Input()
    var digQueued = 0
    var digQueueTime = 0.0
    var digTimer = 0.0

    let playerSpeed = 7.0
    let fallSpeed = 9.5
    var wardenSpeed: Double { 4.0 + 0.15 * Double(levelIndex) }

    // MARK: Map queries

    func idx(_ x: Int, _ y: Int) -> Int { y * GW + x }

    func base(_ x: Int, _ y: Int) -> Tile {
        if x < 0 || x >= GW || y >= GH { return .bedrock }
        if y < 0 { return .empty }
        return tiles[idx(x, y)]
    }

    func solid(_ x: Int, _ y: Int) -> Bool {
        switch base(x, y) {
        case .bedrock: return true
        case .soil: return holes[idx(x, y)] == nil
        default: return false
        }
    }

    func trappedWardenAt(_ x: Int, _ y: Int) -> Bool {
        wardens.contains { $0.alive && $0.inHole && !$0.escaping && $0.a.x == x && $0.a.y == y }
    }

    func supported(_ x: Int, _ y: Int) -> Bool {
        let b = base(x, y)
        if b == .ladder || b == .rope { return true }
        if solid(x, y + 1) || base(x, y + 1) == .ladder { return true }
        return trappedWardenAt(x, y + 1)
    }

    // MARK: Setup

    func newGame() {
        lives = 3
        score = 0
        loadLevel(0)
        state = .ready
        stateTime = 0
    }

    func loadLevel(_ n: Int) {
        levelIndex = n
        tiles = [Tile](repeating: .empty, count: GW * GH)
        holes.removeAll()
        wardens.removeAll()
        particles.removeAll()
        crystalsLeft = 0
        exitOpen = false
        digQueued = 0
        digTimer = 0
        player.place(0, 0)
        player.facing = 1
        for (y, row) in levels[n].rows.enumerated() where y < GH {
            for (x, ch) in row.enumerated() where x < GW {
                var t = Tile.empty
                switch ch {
                case "#": t = .soil
                case "=": t = .bedrock
                case "H": t = .ladder
                case "-": t = .rope
                case "*": t = .crystal; crystalsLeft += 1
                case "^": t = .hiddenLadder
                case "E": t = .hiddenExit
                case "P": player.place(x, y)
                case "W":
                    let w = Warden()
                    w.a.place(x, y)
                    wardens.append(w)
                default: break
                }
                tiles[idx(x, y)] = t
            }
        }
    }

    // MARK: Input events

    func press(_ p: Press) {
        switch p {
        case .start:
            switch state {
            case .title: newGame()
            case .gameOver, .won:
                if stateTime > 0.8 { state = .title; stateTime = 0 }
            default: break
            }
        case .digLeft, .digRight:
            if state == .playing && !paused {
                digQueued = p == .digLeft ? -1 : 1
                digQueueTime = 0.2
            }
        case .pause:
            if state == .playing || state == .ready { paused.toggle() }
        case .restart:
            if state == .playing && !paused { killPlayer() }
        case .escape:
            paused = false
            state = .title
            stateTime = 0
        }
    }

    // MARK: Update

    func update(_ dt: Double) {
        if paused { return }
        time += dt
        stateTime += dt
        updateParticles(Float(dt))
        switch state {
        case .title, .gameOver, .won:
            break
        case .ready:
            if stateTime > 1.3 { state = .playing; stateTime = 0 }
        case .playing:
            updateHoles(dt)
            if state == .playing { updatePlayer(dt) }
            if state == .playing { updateWardens(dt) }
            if state == .playing { checkCollisions() }
        case .dying:
            if stateTime > 1.5 {
                lives -= 1
                if lives <= 0 {
                    state = .gameOver
                } else {
                    loadLevel(levelIndex)
                    state = .ready
                }
                stateTime = 0
            }
        case .clear:
            if stateTime > 2.2 {
                if levelIndex + 1 < levels.count {
                    loadLevel(levelIndex + 1)
                    state = .ready
                } else {
                    state = .won
                }
                stateTime = 0
            }
        }
    }

    private func updateHoles(_ dt: Double) {
        var closed: [Int] = []
        for (i, age) in holes {
            if age + dt >= holeLife { closed.append(i) } else { holes[i] = age + dt }
        }
        for i in closed {
            holes[i] = nil
            let hx = i % GW, hy = i / GW
            burst(Float(hx * 16 + 8), Float(hy * 16 + 8), SIMD4(0.55, 0.36, 0.2, 1), 6)
            for w in wardens where w.alive {
                if Int(w.a.px.rounded()) == hx && Int(w.a.py.rounded()) == hy { killWarden(w) }
            }
            if Int(player.px.rounded()) == hx && Int(player.py.rounded()) == hy { killPlayer() }
        }
    }

    // MARK: Player

    private func updatePlayer(_ dt: Double) {
        let p = player
        p.animTime += dt
        if digQueued != 0 {
            digQueueTime -= dt
            if digQueueTime <= 0 { digQueued = 0 }
        }
        var rem = dt
        var guardCount = 0
        while rem > 0 && guardCount < 6 {
            guardCount += 1
            if !p.moving {
                if digTimer > 0 {
                    let used = min(digTimer, rem)
                    digTimer -= used
                    rem -= used
                    if digTimer > 0 { break }
                    continue
                }
                decidePlayer()
                if !p.moving { break }
            }
            rem = p.step(rem)
            if !p.moving {
                playerArrived()
                if state != .playing { return }
            }
        }
    }

    private func decidePlayer() {
        let p = player
        let x = p.x, y = p.y
        if !supported(x, y) {
            p.start(x, y + 1, speed: fallSpeed, falling: true)
            return
        }
        p.falling = false
        if digQueued != 0, tryDig(digQueued) {
            digQueued = 0
            return
        }
        if input.up, base(x, y) == .ladder, y > 0, !solid(x, y - 1) {
            p.start(x, y - 1, speed: playerSpeed)
            return
        }
        if input.down, y + 1 < GH, !solid(x, y + 1), !trappedWardenAt(x, y + 1) {
            p.start(x, y + 1, speed: playerSpeed)
            return
        }
        if input.left != input.right {
            let d = input.left ? -1 : 1
            p.facing = d
            if !solid(x + d, y) { p.start(x + d, y, speed: playerSpeed) }
        }
    }

    private func tryDig(_ d: Int) -> Bool {
        let hx = player.x + d, hy = player.y + 1
        guard hx >= 0, hx < GW, hy < GH else { return false }
        let i = idx(hx, hy)
        guard tiles[i] == .soil, holes[i] == nil else { return false }
        let above = base(hx, player.y)
        let clear = above == .empty || above == .hiddenLadder || above == .hiddenExit
            || (above == .soil && holes[idx(hx, player.y)] != nil)
        guard clear else { return false }
        holes[i] = 0
        digTimer = 0.22
        player.facing = d
        burst(Float(hx * 16 + 8), Float(hy * 16 + 2), SIMD4(1.0, 0.75, 0.3, 1), 8)
        return true
    }

    private func playerArrived() {
        let p = player
        let i = idx(p.x, p.y)
        if tiles[i] == .crystal {
            tiles[i] = .empty
            score += 100
            crystalsLeft -= 1
            burst(Float(p.x * 16 + 8), Float(p.y * 16 + 8), SIMD4(0.6, 0.95, 1, 1), 10)
            if crystalsLeft == 0 { openExit() }
        } else if tiles[i] == .exit {
            score += 500
            state = .clear
            stateTime = 0
            burst(Float(p.x * 16 + 8), Float(p.y * 16 + 8), SIMD4(0.4, 1, 0.6, 1), 30)
        }
    }

    private func openExit() {
        exitOpen = true
        for i in tiles.indices {
            if tiles[i] == .hiddenLadder {
                tiles[i] = .ladder
            } else if tiles[i] == .hiddenExit {
                tiles[i] = .exit
                burst(Float((i % GW) * 16 + 8), Float((i / GW) * 16 + 8), SIMD4(0.4, 1, 0.6, 1), 24)
            }
        }
    }

    private func killPlayer() {
        guard state == .playing else { return }
        state = .dying
        stateTime = 0
        burst(Float(player.px * 16 + 8), Float(player.py * 16 + 8), SIMD4(1, 0.6, 0.2, 1), 26)
    }

    private func checkCollisions() {
        for w in wardens where w.alive {
            if abs(w.a.px - player.px) < 0.55 && abs(w.a.py - player.py) < 0.55 {
                killPlayer()
                return
            }
        }
    }

    // MARK: Wardens

    private func updateWardens(_ dt: Double) {
        for w in wardens {
            if !w.alive {
                w.dead -= dt
                if w.dead <= 0 { respawn(w) }
                continue
            }
            let a = w.a
            a.animTime += dt
            var rem = dt
            var guardCount = 0
            while rem > 0 && guardCount < 6 && w.alive {
                guardCount += 1
                if !a.moving {
                    if w.inHole && !w.escaping {
                        if w.trapped > 0 {
                            let used = min(w.trapped, rem)
                            w.trapped -= used
                            rem -= used
                            if w.trapped > 0 { break }
                        }
                        if holes[idx(a.x, a.y)] == nil {
                            w.inHole = false
                        } else if a.y > 0 && !solid(a.x, a.y - 1) {
                            w.escaping = true
                            a.start(a.x, a.y - 1, speed: wardenSpeed * 0.8)
                        } else {
                            w.trapped = 0.3
                            break
                        }
                    } else {
                        decideWarden(w)
                    }
                    if !a.moving { break }
                }
                rem = a.step(rem)
                if !a.moving { wardenArrived(w) }
            }
        }
    }

    private func wardenAt(_ x: Int, _ y: Int, except: Warden) -> Bool {
        wardens.contains { o in
            o !== except && o.alive && ((o.a.x == x && o.a.y == y) || (o.a.moving && o.a.tx == x && o.a.ty == y))
        }
    }

    private func decideWarden(_ w: Warden) {
        let a = w.a
        if !supported(a.x, a.y) {
            a.start(a.x, a.y + 1, speed: fallSpeed * 0.8, falling: true)
            return
        }
        a.falling = false
        let gx = player.moving ? player.tx : player.x
        let gy = player.moving ? player.ty : player.y
        guard let (nx, ny) = nextStep(a.x, a.y, gx, gy) else { return }
        if wardenAt(nx, ny, except: w) { return }
        if nx != a.x { a.facing = nx > a.x ? 1 : -1 }
        a.start(nx, ny, speed: wardenSpeed)
    }

    private func wardenArrived(_ w: Warden) {
        let a = w.a
        let i = idx(a.x, a.y)
        if w.escaping {
            // Climbed out of a hole: hop sideways off it, toward the player if possible.
            w.escaping = false
            w.inHole = false
            let d = player.x >= a.x ? 1 : -1
            for dd in [d, -d] where !solid(a.x + dd, a.y) && !wardenAt(a.x + dd, a.y, except: w) {
                a.facing = dd
                a.start(a.x + dd, a.y, speed: wardenSpeed)
                return
            }
            return
        }
        if holes[i] != nil {
            if !w.inHole {
                w.inHole = true
                w.trapped = 3.2
                a.falling = false
                score += 75
                if w.carrying, a.y > 0, tiles[idx(a.x, a.y - 1)] == .empty {
                    tiles[idx(a.x, a.y - 1)] = .crystal
                    w.carrying = false
                }
            }
            return
        }
        if tiles[i] == .crystal, !w.carrying, Double.random(in: 0..<1) < 0.4 {
            tiles[i] = .empty
            w.carrying = true
        } else if w.carrying, tiles[i] == .empty, base(a.x, a.y + 1) == .soil || base(a.x, a.y + 1) == .bedrock,
                  holes[idx(a.x, a.y + 1)] == nil, Double.random(in: 0..<1) < 0.04 {
            tiles[i] = .crystal
            w.carrying = false
        }
    }

    private func killWarden(_ w: Warden) {
        w.dead = 2.5
        w.inHole = false
        w.escaping = false
        w.a.moving = false
        score += 150
        burst(Float(w.a.px * 16 + 8), Float(w.a.py * 16 + 8), SIMD4(0.75, 0.4, 0.95, 1), 16)
    }

    private func respawn(_ w: Warden) {
        w.dead = 0
        let free = (0..<GW).filter { tiles[idx($0, 0)] == .empty }
        let x = free.randomElement() ?? 0
        w.a.place(x, 0)
        burst(Float(x * 16 + 8), 8, SIMD4(0.75, 0.4, 0.95, 1), 12)
    }

    /// Breadth-first search over the level as the wardens see it. They do not
    /// notice melted holes, which is what makes them fall in.
    private func nextStep(_ fx: Int, _ fy: Int, _ gx: Int, _ gy: Int) -> (Int, Int)? {
        func psolid(_ x: Int, _ y: Int) -> Bool {
            if y < 0 { return true }
            let b = base(x, y)
            return b == .soil || b == .bedrock
        }
        func psupported(_ x: Int, _ y: Int) -> Bool {
            let b = base(x, y)
            return b == .ladder || b == .rope || psolid(x, y + 1) || base(x, y + 1) == .ladder
        }
        let start = idx(fx, fy)
        let goal = (gx >= 0 && gx < GW && gy >= 0 && gy < GH) ? idx(gx, gy) : -1
        var prev = [Int](repeating: -1, count: GW * GH)
        prev[start] = start
        var queue = [start]
        var head = 0
        var best = start
        var bestDist = abs(fx - gx) + abs(fy - gy)
        while head < queue.count {
            let c = queue[head]
            head += 1
            let x = c % GW, y = c / GW
            if c == goal { best = c; break }
            let d = abs(x - gx) + abs(y - gy)
            if d < bestDist { bestDist = d; best = c }
            var next: [Int] = []
            if !psupported(x, y) {
                if y + 1 < GH { next.append(idx(x, y + 1)) }
            } else {
                if x > 0, !psolid(x - 1, y) { next.append(idx(x - 1, y)) }
                if x + 1 < GW, !psolid(x + 1, y) { next.append(idx(x + 1, y)) }
                if base(x, y) == .ladder, y > 0, !psolid(x, y - 1) { next.append(idx(x, y - 1)) }
                if y + 1 < GH, !psolid(x, y + 1) { next.append(idx(x, y + 1)) }
            }
            for n in next where prev[n] < 0 {
                prev[n] = c
                queue.append(n)
            }
        }
        if best == start { return nil }
        var c = best
        while prev[c] != start { c = prev[c] }
        return (c % GW, c / GW)
    }

    // MARK: Presentation helpers

    func pose(of a: Actor, digging: Bool = false) -> Pose {
        let cx = Int(a.px.rounded()), cy = Int(a.py.rounded())
        if a.moving && a.falling { return .fall }
        if base(cx, cy) == .rope && (!a.moving || a.ty == a.y) {
            return a.moving && Int(a.animTime * 8) % 2 == 1 ? .hang1 : .hang0
        }
        if a.moving && a.tx == a.x {
            return Int(a.animTime * 8) % 2 == 0 ? .climb0 : .climb1
        }
        if !a.moving && base(a.x, a.y) == .ladder && !solid(a.x, a.y + 1) { return .climb0 }
        if digging { return .dig }
        if a.moving {
            return [Pose.run0, .run1, .run2, .run1][Int(a.animTime * 12) % 4]
        }
        return .stand
    }

    func burst(_ x: Float, _ y: Float, _ color: SIMD4<Float>, _ n: Int) {
        for _ in 0..<n {
            let ang = Float.random(in: 0..<(2 * .pi))
            let sp = Float.random(in: 15..<70)
            let life = Float.random(in: 0.3..<0.8)
            particles.append(Particle(x: x, y: y, vx: cos(ang) * sp, vy: sin(ang) * sp - 20,
                                      life: life, maxLife: life, color: color,
                                      size: Float.random(in: 1..<3)))
        }
    }

    private func updateParticles(_ dt: Float) {
        for i in particles.indices {
            particles[i].x += particles[i].vx * dt
            particles[i].y += particles[i].vy * dt
            particles[i].vy += 140 * dt
            particles[i].life -= dt
        }
        particles.removeAll { $0.life <= 0 }
    }
}
