//
//  FeedViewController.swift
//  ATV-Bilibili
//
//  Created by yicheng on 2021/5/19.
//

import UIKit

class FeedViewController: StandardVideoCollectionViewController<FeedResp.Items> {
    override func setupCollectionView() {
        super.setupCollectionView()
        collectionVC.pageSize = 1
    }

    override func request(page: Int) async throws -> [FeedResp.Items] {
        if page == 1 {
            return try await WebRequest.getFeeds()
        } else if let last = (collectionVC.displayDatas.last as? FeedResp.Items)?.idx {
            return try await WebRequest.getFeeds(lastIdx: last)
        } else {
            throw NSError(domain: "", code: -1)
        }
    }
}

extension FeedResp.Items: PlayableData {
    var aid: Int { Int(param) ?? 0 }
    var cid: Int { player_args?.cid ?? 0 }
}
