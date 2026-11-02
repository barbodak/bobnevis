import Copus
import Foundation

/// Minimal Ogg demuxer + libopus decoding, for `.ogg` / `.opus` files such as
/// Telegram and WhatsApp voice notes, which AVFoundation can't open.
/// Output is mono Float32 at 48 kHz (Opus' native rate).
enum OggOpusDecoder {
    static let outputRate: Double = 48_000
    static let maxFrameSamples = 5760 // 120 ms at 48 kHz

    static func looksLikeOgg(url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        return (try? handle.read(upToCount: 4)) == Data("OggS".utf8)
    }

    static func decode(url: URL) throws -> (samples: [Float], sampleRate: Double) {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        let packets = try OggPacketReader.packets(in: data)
        guard let head = packets.first, head.starts(with: Data("OpusHead".utf8)), head.count >= 19 else {
            if let first = packets.first, first.count > 7, first[first.startIndex + 1 ..< first.startIndex + 7] == Data("vorbis".utf8) {
                throw AudioDecoderError.unsupportedFormat("Ogg Vorbis (only Ogg Opus is supported)")
            }
            throw AudioDecoderError.unsupportedFormat("Ogg stream without Opus audio")
        }
        let base = head.startIndex
        let preSkip = Int(head[base + 10]) | (Int(head[base + 11]) << 8)

        var error: Int32 = 0
        // A mono decoder downmixes multichannel streams for us.
        guard let decoder = opus_decoder_create(Int32(outputRate), 1, &error), error == OPUS_OK else {
            throw AudioDecoderError.readFailed("opus decoder init failed (\(error))")
        }
        defer { opus_decoder_destroy(decoder) }

        var samples: [Float] = []
        samples.reserveCapacity(packets.count * 960)
        var frame = [Float](repeating: 0, count: maxFrameSamples)
        // packets[1] is OpusTags.
        for packet in packets.dropFirst(2) where !packet.isEmpty {
            let decoded: Int32 = packet.withUnsafeBytes { raw in
                frame.withUnsafeMutableBufferPointer { out in
                    opus_decode_float(decoder,
                                      raw.bindMemory(to: UInt8.self).baseAddress!,
                                      Int32(packet.count),
                                      out.baseAddress!,
                                      Int32(maxFrameSamples),
                                      0)
                }
            }
            if decoded < 0 { continue } // skip a corrupt packet rather than failing the file
            samples.append(contentsOf: frame[0 ..< Int(decoded)])
        }
        if preSkip > 0, samples.count > preSkip {
            samples.removeFirst(preSkip)
        }
        return (samples, outputRate)
    }
}

/// Splits an Ogg bitstream into packets (first logical stream only).
enum OggPacketReader {
    static func packets(in data: Data) throws -> [Data] {
        var packets: [Data] = []
        var pending = Data()
        var offset = data.startIndex
        var serial: UInt32?

        while offset + 27 <= data.endIndex {
            guard data[offset ..< offset + 4] == Data("OggS".utf8) else {
                // Resync: look for the next capture pattern.
                offset += 1
                continue
            }
            let pageSerial = data[offset + 14 ..< offset + 18].enumerated()
                .reduce(UInt32(0)) { $0 | (UInt32($1.element) << (8 * UInt32($1.offset))) }
            let segmentCount = Int(data[offset + 26])
            let tableStart = offset + 27
            guard tableStart + segmentCount <= data.endIndex else { break }
            let lacing = data[tableStart ..< tableStart + segmentCount]
            var bodyOffset = tableStart + segmentCount
            let pageEnd = bodyOffset + lacing.reduce(0) { $0 + Int($1) }
            guard pageEnd <= data.endIndex else { break }

            if serial == nil { serial = pageSerial }
            if pageSerial == serial {
                for value in lacing {
                    let len = Int(value)
                    pending.append(data[bodyOffset ..< bodyOffset + len])
                    bodyOffset += len
                    if value < 255 {
                        packets.append(pending)
                        pending = Data()
                    }
                }
            }
            offset = pageEnd
        }
        if packets.isEmpty { throw AudioDecoderError.unsupportedFormat("not a valid Ogg file") }
        return packets
    }
}
