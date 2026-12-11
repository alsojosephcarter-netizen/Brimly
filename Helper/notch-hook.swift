// notch-hook: Claude Code runs this for each hook event. It passes the event to Notch over a
// private socket. For a permission request it waits for your Allow / Deny in the notch and prints
// Claude Code's answer.
//
// It always fails open: if Notch isn't running, or you don't answer, it prints nothing and exits 0,
// so Claude Code just asks you the normal way.
import Foundation
import Darwin

let sockPath = NSHomeDirectory() + "/Library/Application Support/Notch/claude.sock"

/// The app this Claude Code runs inside (Terminal, iTerm, VS Code, Cursor, Claude…), found by
/// walking up the parent processes. Claude Code's own wrapper is skipped.
func hostApp() -> String? {
    var pid = getppid()
    for _ in 0..<40 where pid > 1 {
        var buf = [CChar](repeating: 0, count: 4096)
        if proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 {
            let path = String(cString: buf)
            if let r = path.range(of: ".app/") {
                let app = String(path[..<r.lowerBound]) + ".app"
                // Claude Code's own wrapper ("claude.app", lowercase) isn't the app you look at.
                if (app as NSString).lastPathComponent != "claude.app" { return app }
            }
        }
        var info = proc_bsdinfo()
        let n = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size))
        if n <= 0 { break }
        pid = pid_t(info.pbi_ppid)
    }
    return nil
}

let input = FileHandle.standardInput.readDataToEndOfFile()
guard let hook = try? JSONSerialization.jsonObject(with: input) as? [String: Any] else { exit(0) }
let event = hook["hook_event_name"] as? String ?? ""
// Claude Code's permission prompt waits; so does any hook Notch registered with --wait (Cursor).
let waits = event == "PermissionRequest" || CommandLine.arguments.contains("--wait")

var msg: [String: Any] = ["hook": hook]
if let h = hostApp() { msg["host"] = h }
if waits { msg["wait"] = true }
guard var data = try? JSONSerialization.data(withJSONObject: msg) else { exit(0) }
data.append(0x0A)

let fd = socket(AF_UNIX, SOCK_STREAM, 0)
guard fd >= 0 else { exit(0) }
var addr = sockaddr_un()
addr.sun_family = sa_family_t(AF_UNIX)
let pathBytes = Array(sockPath.utf8)
guard pathBytes.count < MemoryLayout.size(ofValue: addr.sun_path) else { exit(0) }
withUnsafeMutableBytes(of: &addr.sun_path) { p in
    for (i, b) in pathBytes.enumerated() { p[i] = b }
}
let ok = withUnsafePointer(to: &addr) {
    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
}
guard ok == 0 else { exit(0) }      // Notch isn't running: carry on as normal.

var nosig: Int32 = 1
setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &nosig, socklen_t(MemoryLayout<Int32>.size))
data.withUnsafeBytes { p in
    var off = 0
    while off < p.count {
        let w = write(fd, p.baseAddress! + off, p.count - off)
        if w <= 0 { exit(0) }
        off += w
    }
}
guard waits else { close(fd); exit(0) }

// Wait for the answer (Claude Code gives this hook up to 10 minutes; stop a bit before).
var tv = timeval(tv_sec: 590, tv_usec: 0)
setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
var reply = Data()
var buf = [UInt8](repeating: 0, count: 4096)
while true {
    let n = read(fd, &buf, buf.count)
    if n <= 0 { break }
    reply.append(contentsOf: buf[0..<n])
}
close(fd)
// Only pass on a real decision; anything else means "ask in Claude Code as usual".
if let obj = try? JSONSerialization.jsonObject(with: reply) as? [String: Any], obj["hookSpecificOutput"] != nil || obj["permission"] != nil {
    FileHandle.standardOutput.write(reply)
}
exit(0)
