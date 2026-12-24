import Foundation

/// Charge CPU globale (0–100 %), calculée entre deux lectures des compteurs du noyau.
final class CPUUsage {
    /// Compteurs bruts de tous les cœurs. 32 bits : ils repassent par zéro après de longs mois sans redémarrer,
    /// d'où les écarts calculés compteur par compteur avec débordement (&-).
    private var last: [UInt32] = []

    func read() -> Int? {
        var count: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &count, &info, &infoCount) == KERN_SUCCESS,
              let info else { return nil }
        defer { vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: info)), vm_size_t(infoCount) * vm_size_t(MemoryLayout<integer_t>.size)) }

        let now = (0..<Int(infoCount)).map { UInt32(bitPattern: info[$0]) }
        defer { last = now }
        return Self.load(from: last, to: now)
    }

    static func load(from last: [UInt32], to now: [UInt32]) -> Int? {
        guard !last.isEmpty, last.count == now.count else { return nil }
        var busy: UInt64 = 0, total: UInt64 = 0
        for i in now.indices {
            let d = UInt64(now[i] &- last[i])
            total += d
            if i % Int(CPU_STATE_MAX) != Int(CPU_STATE_IDLE) { busy += d }
        }
        guard total > 0 else { return nil }
        return min(100, Int((Double(busy) / Double(total) * 100).rounded()))
    }
}
