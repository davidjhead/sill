import Foundation

var checks = 0, failures = 0
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    checks += 1
    if !ok { failures += 1; print("FAIL (line \(line)): \(what)") }
}
let a = StreamSource.window(1), b = StreamSource.window(2)
var c = ClosedHere()
check(c.opens(a, locked: false), "never closed: opens")
c.closed(a, listed: true)
check(!c.opens(a, locked: false), "closed here: its late stream opens nothing")
check(!c.opens(a, locked: false), "nor a second one")
check(!c.opens(a, locked: true), "nor on a locked Mac")
check(c.opens(b, locked: false), "another window opens")
c.opened(a)
check(c.opens(a, locked: false), "chosen again: opens")
c.closed(a, listed: true); c.closed(b, listed: true)
c.launched(windows: [1])
check(c.opens(a, locked: false) && !c.opens(b, locked: false), "its app launched: opens; another app's does not")
c.closed(b, listed: false)
check(c.opens(b, locked: false), "closed on the other Mac: forgotten")
c.closed(.desktop, listed: true)
check(!c.opens(.desktop, locked: false), "the Desktop closed here stays closed")
check(c.opens(.desktop, locked: true), "but the lock screen opens")
c.closed(a, listed: true); c.forgetAll()
check(c.opens(a, locked: false) && c.opens(.desktop, locked: false), "a new session: all forgotten")
print("closed-here: \(checks) checks, \(failures) failed")
exit(failures == 0 ? 0 : 1)
