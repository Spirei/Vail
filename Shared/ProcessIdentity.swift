import Foundation

struct ProcessIdentity: Hashable, Codable, Sendable {
    let pid: pid_t
    let seconds: UInt64
    let microseconds: UInt64

    init?(_ pid: pid_t) {
        guard pid > 0 else { return nil }
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size,
              info.pbi_status != SZOMB else { return nil }
        self.pid = pid
        seconds = info.pbi_start_tvsec
        microseconds = info.pbi_start_tvusec
    }

    static func path(for pid: pid_t) -> String? {
        var bytes = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        guard pid > 0, proc_pidpath(pid, &bytes, UInt32(bytes.count)) > 0 else { return nil }
        return String(cString: bytes)
    }
}
