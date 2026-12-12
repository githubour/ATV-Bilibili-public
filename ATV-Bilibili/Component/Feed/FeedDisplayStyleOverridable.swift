//
//  FeedDisplayStyleOverridable.swift
//  ATV-Bilibili
//
//  宿主可显式指定列表样式（审核 F7-①）：个人中心这类具体宿主在嵌入列表页时
//  直接设置，通用 Feed 组件不再反向对宿主类型做检查。
//

import Foundation

protocol FeedDisplayStyleOverridable: AnyObject {
    var feedDisplayStyleOverride: FeedDisplayStyle? { get set }
}

extension StandardVideoCollectionViewController: FeedDisplayStyleOverridable {
    var feedDisplayStyleOverride: FeedDisplayStyle? {
        get { collectionVC.styleOverride }
        set { collectionVC.styleOverride = newValue }
    }
}
