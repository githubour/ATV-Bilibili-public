//
//  UserModels.swift
//  ATV-Bilibili
//
//  UP 空间 / 账号信息模型（随 F1 双栈合并从 WebRequest+User.swift 迁入，纯移动零语义）。
//

import Foundation

struct UpSpaceInfo: Codable, Hashable {
    let name: String
    let sign: String
    let face: URL?
    let is_followed: Bool
    let is_risk: Bool
}

struct UpSpaceRelation: Codable, Hashable {
    // 0：未关注 1：悄悄关注（已弃用）2：已关注 6：已互粉 128：已拉黑
    let attribute: Int

    var is_blocked: Bool {
        return attribute == 128
    }
}

struct NavInfo: Codable {
    let mid: Int
    let uname: String
    let face: String
}
