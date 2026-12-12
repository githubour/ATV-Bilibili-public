//
//  WebRequest+Feed.swift
//  ATV-Bilibili
//
//  推荐流（原 ApiRequest 的 Feed 域函数，随 F1 双栈合并迁入）。
//  端点走 App 接口 → .appKey 签名。
//

import Alamofire
import Foundation

// MARK: - Feed

extension WebRequest {
    static func getFeeds(lastIdx: Int = 0) async throws -> [FeedResp.Items] {
        let idx = "\(lastIdx)"
        let resp: FeedResp = try await request(url: EndPoint.feed,
                                               parameters: ["idx": idx, "flush": "0", "column": "4", "device": "pad", "pull": idx == "0" ? "1" : "0"],
                                               signing: .appKey)
        return resp.items.filter({ $0.goto == "av" })
    }

    static func requestDislike(aid: Int, dislike: Bool) async throws {
        try await requestVoid(method: .post,
                              url: EndPoint.dislike,
                              parameters: ["aid": aid, "dislike": dislike ? 0 : 1],
                              signing: .appKey)
    }

    // MARK: - 推荐流「不感兴趣」反馈

    /// 推荐流不感兴趣原因
    enum FeedDislikeReason: Int {
        /// 不感兴趣: 当前视频
        case currentVideo = 1
        /// 不感兴趣: 此UP主
        case upOwner = 4
    }

    /// 上报推荐流「不感兴趣」, 服务端会减少同类推荐(卡片数据里 aid 即可, 不需要 up mid)
    static func requestFeedDislike(aid: Int, reason: FeedDislikeReason) async throws {
        try await requestVoid(url: EndPoint.feedDislike,
                              parameters: ["goto": "av", "id": aid, "reason_id": reason.rawValue, "build": 1, "mobi_app": "android"],
                              signing: .appKey)
    }
}
