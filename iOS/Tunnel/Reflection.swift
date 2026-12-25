import Foundation

// Swapping IPv4 endpoints preserves the IP checksum and the TCP pseudo-header sum.
func reflected(_ packet: Data) -> Data? {
    guard packet.count >= 40 else { return nil }
    let p = [UInt8](packet.prefix(20))
    let header = Int(p[0] & 15) * 4
    guard p[0] >> 4 == 4, header >= 20, packet.count >= header + 20,
          Int(p[2]) * 256 + Int(p[3]) == packet.count,
          p[9] == 6, p[6] & 0x3f == 0, p[7] == 0,
          p[12..<16].elementsEqual([10,7,0,2]),
          p[16..<20].elementsEqual([10,7,0,1]) else { return nil }
    var result = packet
    result.swapAt(result.startIndex + 15, result.startIndex + 19)
    return result
}
