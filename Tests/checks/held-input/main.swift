import Foundation

var checks = 0, failures = 0
func check(_ ok: Bool, _ what: @autoclosure () -> String, line: Int = #line) {
    checks += 1
    if !ok { failures += 1; print("FAIL (line \(line)): \(what())") }
}
func key(_ usage: UInt16, _ down: Bool) -> InputEvent { .key(hidUsage: usage, down: down, modifiers: 0) }
func pointer(_ a: PointerAction, _ x: Double = 0.5) -> InputEvent { .pointer(a, x: x, y: 0.5) }

// Not switching: everything goes at once.
var h = HeldInput()
check(h.take(key(4, true), holding: false, now: 0) == key(4, true) && h.events.isEmpty, "no switch: sent at once")

// Switching: it waits, in order, and goes once.
let typed = [key(4, true), key(4, false), key(5, true), key(5, false)]
for e in typed { check(h.take(e, holding: true, now: 0.1) == nil, "\(e) waits") }
check(h.flush() == typed, "what waited goes in order")
check(h.flush().isEmpty, "and only once")

// Dropped: none of it goes.
for e in typed { _ = h.take(e, holding: true, now: 1) }
h.drop()
check(h.flush().isEmpty, "dropped: nothing goes")

// A release whose beginning went out before the switch goes at once; one whose beginning waits, waits.
let spans: [(String, InputEvent, InputEvent)] = [
    ("key", key(4, true), key(4, false)),
    ("left", pointer(.leftDown), pointer(.leftUp)),
    ("right", pointer(.rightDown), pointer(.rightUp)),
    ("middle", pointer(.middleDown), pointer(.middleUp)),
    ("scroll", .scrollGesture(.began, x: 0, y: 0), .scrollGesture(.ended, x: 0, y: 0)),
    ("momentum", .scrollGesture(.momentumBegan, x: 0, y: 0), .scrollGesture(.momentumEnded, x: 0, y: 0)),
    ("magnify", .magnify(.began, x: 0, y: 0, amount: 0), .magnify(.ended, x: 0, y: 0, amount: 0)),
    ("rotate", .rotate(.began, x: 0, y: 0, degrees: 0), .rotate(.ended, x: 0, y: 0, degrees: 0)),
]
for (name, begin, end) in spans {
    var h = HeldInput()
    check(h.take(end, holding: true, now: 0) == end, "\(name): the end of one begun before goes at once")
    check(h.take(begin, holding: true, now: 0) == nil, "\(name): its beginning waits")
    check(h.take(end, holding: true, now: 0) == nil, "\(name): then its end waits behind it")
    check(h.take(end, holding: true, now: 0) == end, "\(name): a second end has nothing waiting")
    check(h.flush() == [begin, end], "\(name): both go together")
}
var other = HeldInput()
_ = other.take(key(4, true), holding: true, now: 0)
check(other.take(key(5, false), holding: true, now: 0) == key(5, false), "another key's press waiting is not this one's")

// Moves collapse to the latest, across nothing else.
var m = HeldInput()
for x in [0.1, 0.2, 0.3] { _ = m.take(pointer(.move, x), holding: true, now: 0) }
_ = m.take(pointer(.leftDown, 0.3), holding: true, now: 0)
_ = m.take(pointer(.move, 0.4), holding: true, now: 0)
check(m.flush() == [pointer(.move, 0.3), pointer(.leftDown, 0.3), pointer(.move, 0.4)], "moves collapse")

// Too old: dropped, unless renewed.
var old = HeldInput()
_ = old.take(key(4, true), holding: true, now: 0)
_ = old.take(key(5, true), holding: true, now: 2)
check(old.events.count == 2, "at 2 s it still waits")
_ = old.take(key(6, true), holding: true, now: 2.1)
check(old.flush() == [key(6, true)], "past 2 s only the new input waits")
_ = old.take(key(4, true), holding: true, now: 10)
old.renew(now: 11.5)
_ = old.take(key(5, true), holding: true, now: 13)
check(old.flush() == [key(4, true), key(5, true)], "renewed, it waits its whole time again")
old.renew(now: 28.5)
_ = old.take(key(4, true), holding: true, now: 30)
_ = old.take(key(5, true), holding: true, now: 31)
check(old.flush().count == 2, "renewing nothing starts no clock")

// Room for 500, and the releases of what waits.
var full = HeldInput()
_ = full.take(key(4, true), holding: true, now: 0)
for i in 0..<600 { _ = full.take(.text("\(i)"), holding: true, now: 0) }
check(full.events.count == HeldInput.most, "at most \(HeldInput.most) wait: \(full.events.count)")
check(full.take(key(4, false), holding: true, now: 0) == nil && full.events.last == key(4, false), "a waiting press's release always has room")

// Random sessions: whatever is held, dropped or sent, nothing stays down on the other Mac once every key
// here is up, and no key sent while holding was pressed for the window that waits.
var seed: UInt64 = 7
func random(_ n: Int) -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int((seed >> 33) % UInt64(n)) }
for session in 0..<2000 {
    var h = HeldInput(), here = Set<UInt16>(), there = Set<UInt16>(), holding = false, now = 0.0
    func send(_ e: InputEvent) {
        if case .key(let k, let down, _) = e { if down { there.insert(k) } else { there.remove(k) } }
    }
    for _ in 0..<60 {
        now += Double(random(30)) / 100
        switch random(8) {
        case 0: if !holding { holding = true }
        case 1: if holding { holding = false; h.flush().forEach(send) }
        case 2: h.drop()
        default:
            let k = UInt16(random(4)), down = !here.contains(k)
            if down { here.insert(k) } else { here.remove(k) }
            if let e = h.take(key(k, down), holding: holding, now: now) {
                check(!holding || !down, "session \(session): a press went out while switching")
                send(e)
            }
        }
    }
    for k in here { if let e = h.take(key(k, false), holding: holding, now: now) { send(e) } }
    if random(2) == 0 { h.drop() } else { h.flush().forEach(send) }
    check(there.isEmpty, "session \(session): left down there: \(there)")
}

print(failures == 0 ? "held-input: \(checks) checks passed" : "held-input: \(failures) of \(checks) FAILED")
exit(failures == 0 ? 0 : 1)
