import Foundation

/// Level legend (24 columns x 15 rows):
///   .  empty          #  soil (can be melted)     =  bedrock (solid)
///   H  ladder         -  rope                     *  crystal
///   P  player start   W  warden start
///   ^  hidden ladder (appears once every crystal is collected)
///   E  exit gate     (appears once every crystal is collected)
struct LevelDef {
    let name: String
    let rows: [String]
}

let levels: [LevelDef] = [
    LevelDef(name: "FIRST LIGHT", rows: [
        "........................",
        ".*..........W.......*.E.",
        "####H###########H#######",
        "....H...........H.......",
        "....H....*......H....*..",
        "#######H###########H####",
        ".......H...........H....",
        "..*....H.....*.....H..W.",
        "###H########H########H##",
        "...H........H........H..",
        "...H...*....H....*...H..",
        "######H###########H#####",
        "......H...........H.....",
        ".*....H.....P.....H...*.",
        "========================",
    ]),
    LevelDef(name: "ROPE BRIDGE", rows: [
        "........................",
        ".*...--------------...*E",
        "###H#..............#H###",
        "...H................H...",
        "...H.......**.......H...",
        "...H......====......H...",
        "...H....W......*....H...",
        "#######H########H#######",
        ".......H--------H.......",
        ".......H........H.......",
        "..*....H...*....H....*W.",
        "#H######========######H#",
        ".H....................H.",
        ".H...*......P.....*...H.",
        "========================",
    ]),
    LevelDef(name: "THE VAULT", rows: [
        "...........E............",
        "...........^............",
        "..*........^.....W...*..",
        "#####H############H#####",
        ".....H............H.....",
        ".....H............H.....",
        ".....H...*..W.*...H.....",
        "#H####################H#",
        ".H.....=........=.....H.",
        ".H.....=........=.....H.",
        ".H..*..=..*..*..=..*..H.",
        "###H################H###",
        "...H................H...",
        "...H..P.....*.......H..W",
        "========================",
    ]),
    LevelDef(name: "HONEYCOMB", rows: [
        "........................",
        "E..*.....W.........*....",
        "######H####..####H######",
        "......H..........H......",
        "..*...H.--------.H...*..",
        "####H###........###H####",
        "....H..............H....",
        "....H.....*..*.....H..W.",
        "##H#####========#####H##",
        "..H..................H..",
        "..H...*....*.....*...H..",
        "#########H####H#########",
        ".........H----H.........",
        "*..P.....H.*..H.....W..*",
        "========================",
    ]),
    LevelDef(name: "DEEP CORE", rows: [
        "............E...........",
        "............^...........",
        "..*....W....^...W....*..",
        "H######==========######H",
        "H......................H",
        "H....*.....**.....*....H",
        "###H################H###",
        "...H....=.....H.....H...",
        "...H....=.....H=....H...",
        ".W.H..*.=.***.H=.*..H.W.",
        "#H######========######H#",
        ".H....................H.",
        ".H--------------------H.",
        ".H...*......P......*..H.",
        "========================",
    ]),
]

// MARK: - Level validation (run with --check)

/// Flood-fills every tile the player can reach, allowing floor melting.
private func reach(_ t: [Tile], _ start: Int) -> Set<Int> {
    func base(_ x: Int, _ y: Int) -> Tile {
        if x < 0 || x >= GW || y >= GH { return .bedrock }
        if y < 0 { return .empty }
        return t[y * GW + x]
    }
    func solid(_ x: Int, _ y: Int) -> Bool { let b = base(x, y); return b == .soil || b == .bedrock }
    func supported(_ x: Int, _ y: Int) -> Bool {
        let b = base(x, y)
        return b == .ladder || b == .rope || solid(x, y + 1) || base(x, y + 1) == .ladder
    }
    var seen: Set<Int> = [start]
    var queue = [start]
    while let c = queue.popLast() {
        let x = c % GW, y = c / GW
        var next: [(Int, Int)] = []
        if t[c] == .soil {
            // Standing inside a freshly melted hole: can only drop through.
            if !solid(x, y + 1) { next.append((x, y + 1)) }
        } else if !supported(x, y) {
            next.append((x, y + 1))
        } else {
            for d in [-1, 1] {
                if !solid(x + d, y) { next.append((x + d, y)) }
                let above = base(x + d, y)
                if base(x + d, y + 1) == .soil, above == .empty || above == .hiddenLadder || above == .hiddenExit {
                    next.append((x + d, y + 1))
                }
            }
            if base(x, y) == .ladder, y > 0, !solid(x, y - 1) { next.append((x, y - 1)) }
            if !solid(x, y + 1) { next.append((x, y + 1)) }
        }
        for (nx, ny) in next where nx >= 0 && nx < GW && ny >= 0 && ny < GH {
            let n = ny * GW + nx
            if seen.insert(n).inserted { queue.append(n) }
        }
    }
    return seen
}

func runLevelCheck() -> Bool {
    var allOK = true
    for (n, lv) in levels.enumerated() {
        var problems: [String] = []
        if lv.rows.count != GH { problems.append("has \(lv.rows.count) rows") }
        for (r, row) in lv.rows.enumerated() where row.count != GW {
            problems.append("row \(r) is \(row.count) wide")
        }
        let joined = lv.rows.joined()
        if joined.filter({ $0 == "P" }).count != 1 { problems.append("needs exactly one P") }
        if joined.filter({ $0 == "E" }).count != 1 { problems.append("needs exactly one E") }
        if problems.isEmpty {
            let g = Game()
            g.loadLevel(n)
            let start = g.player.y * GW + g.player.x
            let before = reach(g.tiles, start)
            let crystals = g.tiles.indices.filter { g.tiles[$0] == .crystal }
            let missing = crystals.filter { !before.contains($0) }
            if !missing.isEmpty {
                problems.append("unreachable crystals at " + missing.map { "(\($0 % GW),\($0 / GW))" }.joined(separator: " "))
            }
            let opened = g.tiles.map { $0 == .hiddenLadder ? Tile.ladder : ($0 == .hiddenExit ? Tile.exit : $0) }
            let after = reach(opened, start)
            if let e = opened.firstIndex(of: .exit), !after.contains(e) { problems.append("exit unreachable") }
            if problems.isEmpty {
                print("level \(n + 1) \(lv.name): OK (\(crystals.count) crystals, \(g.wardens.count) wardens)")
            }
        }
        if !problems.isEmpty {
            allOK = false
            print("level \(n + 1) \(lv.name): FAIL - " + problems.joined(separator: "; "))
        }
    }
    return allOK
}
