import Foundation
import IOKit

/// Température lue sans sudo.
/// - Capteurs HID privés d'Apple Silicon (page 0xff00, usage 5) → « PMU tdie* » (SoC/CPU).
/// - Sinon (Mac Intel compris) : `nil` (l'app retombe sur la pression thermique seule).
struct Reading {
    var max: Double
    var average: Double
}

final class ThermalSensor {
    private var hidClient: CFTypeRef?

    init() {
        guard let c = IOHIDEventSystemClientCreate(kCFAllocatorDefault)?.takeRetainedValue() else { return }
        let match: [String: Int] = ["PrimaryUsagePage": 0xff00, "PrimaryUsage": 5]
        _ = IOHIDEventSystemClientSetMatching(c, match as CFDictionary)
        hidClient = c
    }

    func read() -> Reading? {
        let ok = readHID().filter { $0 > 5 && $0 < 150 }
        guard let m = ok.max() else { return nil }
        return Reading(max: m, average: ok.reduce(0, +) / Double(ok.count))
    }

    private func readHID() -> [Double] {
        guard let client = hidClient,
              let list = IOHIDEventSystemClientCopyServices(client)?.takeRetainedValue() as [AnyObject]?
        else { return [] }
        var out: [Double] = []
        for s in list {
            guard let name = IOHIDServiceClientCopyProperty(s, "Product" as CFString)?
                .takeRetainedValue() as? String, name.contains("tdie") else { continue }
            if let e = IOHIDServiceClientCopyEvent(s, 15, 0, 0)?.takeRetainedValue() {
                out.append(IOHIDEventGetFloatValue(e, 15 << 16))
            }
        }
        return out
    }
}

// MARK: - API HID privées (IOKit)

@_silgen_name("IOHIDEventSystemClientCreate")
private func IOHIDEventSystemClientCreate(_ a: CFAllocator?) -> Unmanaged<CFTypeRef>?
@_silgen_name("IOHIDEventSystemClientSetMatching")
private func IOHIDEventSystemClientSetMatching(_ c: CFTypeRef, _ m: CFDictionary) -> Int32
@_silgen_name("IOHIDEventSystemClientCopyServices")
private func IOHIDEventSystemClientCopyServices(_ c: CFTypeRef) -> Unmanaged<CFArray>?
@_silgen_name("IOHIDServiceClientCopyProperty")
private func IOHIDServiceClientCopyProperty(_ s: CFTypeRef, _ k: CFString) -> Unmanaged<CFTypeRef>?
@_silgen_name("IOHIDServiceClientCopyEvent")
private func IOHIDServiceClientCopyEvent(_ s: CFTypeRef, _ t: Int64, _ o: Int32, _ o2: Int64) -> Unmanaged<CFTypeRef>?
@_silgen_name("IOHIDEventGetFloatValue")
private func IOHIDEventGetFloatValue(_ e: CFTypeRef, _ f: Int32) -> Double
