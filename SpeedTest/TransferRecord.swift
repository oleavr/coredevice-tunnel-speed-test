import Foundation

struct TransferRecord: Identifiable {
    let id = UUID()
    let when: Date
    let peer: String
    let bytes: Int
    let duration: TimeInterval
    let mbps: Double

    var formattedBytes: String {
        let mb = Double(bytes) / 1_000_000.0
        return String(format: "%.2f MB", mb)
    }

    var formattedDuration: String {
        String(format: "%.3f s", duration)
    }

    var formattedMBps: String {
        String(format: "%.2f MB/s", mbps)
    }
}
