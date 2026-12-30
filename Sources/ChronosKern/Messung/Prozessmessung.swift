// Prozessmessung.swift – CPU und RAM des eigenen bzw. eines anderen Prozesses
// Kontext: Benutzerkontext. Prozesse desselben Benutzers lassen sich ohne Admin abfragen.
// CPU in Prozent EINES Kerns (wie die Aktivitätsanzeige). RAM = phys_footprint (wie "Speicher" dort).

import Darwin
import Foundation

public enum Prozessmessung {
    /// CPU-Sekunden (Benutzer + System) des eigenen Prozesses.
    public static func eigeneCPUSekunden() -> Double {
        var r = rusage()
        getrusage(RUSAGE_SELF, &r)
        func s(_ t: timeval) -> Double { Double(t.tv_sec) + Double(t.tv_usec) / 1_000_000 }
        return s(r.ru_utime) + s(r.ru_stime)
    }

    /// Speicherverbrauch des eigenen Prozesses in Bytes.
    public static func eigenerFootprint() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return kr == KERN_SUCCESS ? info.phys_footprint : 0
    }

    /// Speicherverbrauch eines anderen Prozesses (gleicher Benutzer) in Bytes.
    public static func footprint(pid: pid_t) -> UInt64? {
        var ri = rusage_info_v4()
        let rc = withUnsafeMutablePointer(to: &ri) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        return rc == 0 ? ri.ri_phys_footprint : nil
    }

    public static func laeuft(pid: pid_t) -> Bool { pid > 0 && kill(pid, 0) == 0 }
}

/// Belegter Platz einer Datei oder eines Ordners (rekursiv) in Bytes.
public func belegterPlatz(_ url: URL) -> Int64 {
    let fm = FileManager.default
    let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .isRegularFileKey]
    var isDir: ObjCBool = false
    guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }
    func groesse(_ u: URL) -> Int64 {
        let v = try? u.resourceValues(forKeys: Set(keys))
        return Int64(v?.totalFileAllocatedSize ?? v?.fileAllocatedSize ?? 0)
    }
    if !isDir.boolValue { return groesse(url) }
    var total: Int64 = 0
    if let e = fm.enumerator(at: url, includingPropertiesForKeys: keys) {
        for case let u as URL in e where (try? u.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true {
            total += groesse(u)
        }
    }
    return total
}

public func formatBytes(_ b: Int64) -> String {
    let e = ["B", "KB", "MB", "GB", "TB"]
    var v = Double(b), i = 0
    while v >= 1000 && i < e.count - 1 { v /= 1000; i += 1 }
    return i == 0 ? "\(b) B" : String(format: v >= 100 ? "%.0f %@" : "%.1f %@", v, e[i])
}
