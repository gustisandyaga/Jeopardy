//
//  GimmickType.swift
//  Jeopardy
//
//  `GimmickType` itself (cases, title, description, SF Symbol name) lives in
//  JeopardyKit so `PlayerState` and the wire protocol can use it. Only the
//  SwiftUI colour stays here, since the package has no UI dependency.
//

import SwiftUI
import JeopardyKit

extension GimmickType {
    var tint: Color {
        switch self {
        case .phoneAFriend: return .jeopardyGimmickCall
        case .fiftyFifty: return .jeopardyGimmickCut
        }
    }
}
