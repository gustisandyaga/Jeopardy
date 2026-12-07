//
//  WireEnvelope.swift
//  JeopardyKit
//
//  Everything on the wire is one JSON `WireEnvelope`: a protocol version, a
//  send timestamp and the message. The version lets an old phone and a new
//  host refuse each other politely instead of mis-decoding; the timestamp is
//  for latency/ordering diagnostics only. Game rules never depend on a
//  client's clock.
//

import Foundation

public enum WireProtocol {
    /// Bump when a message changes in a way an older peer can't decode.
    public static let currentVersion = 1
}

public struct WireEnvelope<Payload: Codable & Sendable>: Codable, Sendable {
    public var protocolVersion: Int
    /// Milliseconds since the Unix epoch, sender's clock.
    public var sentAtMs: Int64
    public var payload: Payload

    public init(
        protocolVersion: Int = WireProtocol.currentVersion,
        sentAtMs: Int64 = WireEnvelope.currentTimeMs(),
        payload: Payload
    ) {
        self.protocolVersion = protocolVersion
        self.sentAtMs = sentAtMs
        self.payload = payload
    }

    public static func currentTimeMs() -> Int64 {
        Int64((Date().timeIntervalSince1970 * 1000).rounded())
    }
}

extension WireEnvelope: Equatable where Payload: Equatable {}

public enum WireCodecError: Error, Equatable, Sendable {
    /// The peer speaks a newer protocol than this build understands.
    case unsupportedVersion(Int)
}

/// The one place that decides how envelopes become bytes, so every transport
/// (Bonjour, WebSocket relay, tests) agrees.
public enum WireCodec {
    private struct VersionProbe: Decodable { var protocolVersion: Int }

    public static func encode<T: Codable & Sendable>(_ payload: T, sentAtMs: Int64 = WireEnvelope<T>.currentTimeMs()) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(WireEnvelope(sentAtMs: sentAtMs, payload: payload))
    }

    public static func decode<T: Codable & Sendable>(_ type: T.Type, from data: Data) throws -> WireEnvelope<T> {
        // Read the version first: a newer peer's payload may not decode at all,
        // and "unsupported version" is a better error than "key not found".
        let version = try JSONDecoder().decode(VersionProbe.self, from: data).protocolVersion
        guard version <= WireProtocol.currentVersion else {
            throw WireCodecError.unsupportedVersion(version)
        }
        return try JSONDecoder().decode(WireEnvelope<T>.self, from: data)
    }
}
