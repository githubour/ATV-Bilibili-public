//
//  TopShelfContract.swift
//  ATV-Bilibili + TopShelf（双 target 共编）
//
//  Top Shelf 的 App Group 共享契约：主 App 写入、扩展进程读取。
//  本文件放在仓库根 Shared/，不在两个 PBXFileSystemSynchronizedRootGroup
//  （ATV-Bilibili/、TopShelf/）内，必须在 project.pbxproj 里显式加入两个
//  target 的 Sources，任何一侧漏挂都会导致运行时解码失败。
//

import Foundation

struct TopShelfItemData: Codable {
    let aid: Int
    let title: String
    let cover: String
}

/// 写入共享存储的整体结构；空分区不展示。
/// 老版本写入的 JSON 可能缺少某个分区字段，缺字段按空数组处理（向后兼容）。
struct TopShelfSyncData: Codable {
    var toView: [TopShelfItemData] = []
    var dynamic: [TopShelfItemData] = []
    /// 继续观看（看到一半的历史）
    var history: [TopShelfItemData] = []

    enum CodingKeys: String, CodingKey {
        case toView, dynamic, history
    }

    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        toView = try container.decodeIfPresent([TopShelfItemData].self, forKey: .toView) ?? []
        dynamic = try container.decodeIfPresent([TopShelfItemData].self, forKey: .dynamic) ?? []
        history = try container.decodeIfPresent([TopShelfItemData].self, forKey: .history) ?? []
    }
}

enum TopShelfContract {
    /// App Group UserDefaults 里的 key（App 写、扩展读，必须完全一致）
    static let storageKey = "topShelfItems"
}
