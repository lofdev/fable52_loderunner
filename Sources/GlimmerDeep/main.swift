import AppKit
import ImageIO
import MetalKit

// MARK: - Developer modes (no window)

/// Plays every level with random input to shake out crashes.
func runSmoke() {
    let g = Game()
    for n in levels.indices {
        g.lives = 99
        g.loadLevel(n)
        g.state = .playing
        var deaths = 0
        for frame in 0..<(60 * 90) {
            if frame % 12 == 0 {
                g.input = Input(left: Bool.random(), right: Bool.random(), up: Bool.random(), down: Bool.random())
                if Int.random(in: 0..<6) == 0 { g.press(Bool.random() ? .digLeft : .digRight) }
            }
            let before = g.state
            g.update(1.0 / 60.0)
            if before == .playing && g.state == .dying { deaths += 1 }
            if g.state == .clear || g.state == .won || g.state == .gameOver {
                g.loadLevel(n)
                g.state = .playing
            }
        }
        print("smoke level \(n + 1): \(deaths) deaths, score \(g.score), crystals left \(g.crystalsLeft)")
    }
}

func runSnapshot(path: String, level: Int, seconds: Double) {
    guard let device = MTLCreateSystemDefaultDevice() else { print("no Metal device"); exit(1) }
    let g = Game()
    let r = Renderer(device: device, game: g)
    if level >= 0 {
        g.newGame()
        g.loadLevel(min(level, levels.count - 1))
        var frame = 0
        var t = 0.0
        while t < seconds {
            if frame % 20 == 0 {
                g.input = Input(left: Bool.random(), right: Bool.random(), up: Bool.random(), down: false)
                if frame % 60 == 20 { g.press(.digRight) }
            }
            g.update(1.0 / 60.0)
            if g.state == .dying { break }
            t += 1.0 / 60.0
            frame += 1
        }
    } else {
        g.update(seconds)
    }
    guard let image = r.snapshot(width: 1152, height: 768),
          let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL,
                                                     "public.png" as CFString, 1, nil) else {
        print("snapshot failed"); exit(1)
    }
    CGImageDestinationAddImage(dest, image, nil)
    CGImageDestinationFinalize(dest)
    print("wrote \(path)")
}

let args = CommandLine.arguments
if args.contains("--check") { exit(runLevelCheck() ? 0 : 1) }
if args.contains("--smoke") { runSmoke(); exit(0) }
if let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count {
    let level = i + 2 < args.count ? Int(args[i + 2]) ?? -1 : -1
    let seconds = i + 3 < args.count ? Double(args[i + 3]) ?? 2 : 2
    runSnapshot(path: args[i + 1], level: level, seconds: seconds)
    exit(0)
}

// MARK: - App

final class GameView: MTKView {
    var game: Game!
    private var held = Set<UInt16>()

    override var acceptsFirstResponder: Bool { true }

    private func sync() {
        game.input = Input(left: held.contains(123) || held.contains(0),
                           right: held.contains(124) || held.contains(2),
                           up: held.contains(126) || held.contains(13),
                           down: held.contains(125) || held.contains(1))
    }

    override func keyDown(with e: NSEvent) {
        if e.modifierFlags.contains(.command) { super.keyDown(with: e); return }
        held.insert(e.keyCode)
        sync()
        if e.isARepeat { return }
        switch e.keyCode {
        case 49, 36: game.press(.start)             // space, return
        case 6, 12: game.press(.digLeft)            // Z, Q
        case 7, 14: game.press(.digRight)           // X, E
        case 35: game.press(.pause)                 // P
        case 15: game.press(.restart)               // R
        case 53: game.press(.escape)
        default: break
        }
    }

    override func keyUp(with e: NSEvent) {
        held.remove(e.keyCode)
        sync()
    }

    func releaseAllKeys() {
        held.removeAll()
        sync()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    var window: NSWindow!
    var view: GameView!
    var renderer: Renderer!
    let game = Game()

    func applicationDidFinishLaunching(_ note: Notification) {
        guard let device = MTLCreateSystemDefaultDevice() else {
            let alert = NSAlert()
            alert.messageText = "Metal is not available on this Mac."
            alert.runModal()
            NSApp.terminate(nil)
            return
        }
        let size = NSSize(width: 1152, height: 768)
        window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
        window.title = "Glimmer Deep"
        window.contentAspectRatio = size
        window.contentMinSize = NSSize(width: 576, height: 384)
        window.delegate = self

        view = GameView(frame: NSRect(origin: .zero, size: size), device: device)
        view.game = game
        view.colorPixelFormat = .bgra8Unorm
        view.preferredFramesPerSecond = 60
        renderer = Renderer(device: device, game: game)
        view.delegate = renderer

        window.contentView = view
        window.center()
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(view)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowDidResignKey(_ note: Notification) {
        view.releaseAllKeys()
        if game.state == .playing && !game.paused { game.press(.pause) }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)

let menu = NSMenu()
let appItem = NSMenuItem()
menu.addItem(appItem)
let appMenu = NSMenu()
appMenu.addItem(NSMenuItem(title: "Quit Glimmer Deep", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
appItem.submenu = appMenu
let windowItem = NSMenuItem()
menu.addItem(windowItem)
let windowMenu = NSMenu(title: "Window")
windowMenu.addItem(NSMenuItem(title: "Enter Full Screen", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f"))
windowItem.submenu = windowMenu
app.mainMenu = menu

let delegate = AppDelegate()
app.delegate = delegate
app.run()
