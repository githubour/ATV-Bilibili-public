//
//  Replys+AttributedString.swift
//  ATV-Bilibili
//
//  Created by yicheng on 9/11/2024.
//

import Kingfisher
import UIKit

extension Replys.Reply {
    @MainActor func createAttributedString(displayView: UIView) -> NSAttributedString? {
        guard let emote = content.emote, !emote.isEmpty else {
            return nil
        }
        let attr = NSMutableAttributedString(string: content.message)
        for (tag, emote) in emote {
            guard let url = URL(string: emote.url) else { continue }
            let ranges = attr.string.ranges(of: tag).reversed()
            let descender: CGFloat
            if let label = displayView as? UILabel {
                descender = label.font.descender
            } else {
                descender = -5
            }
            let emoteSize = 36.0
            for range in ranges {
                let textAttachment = NSTextAttachment()
                // 先落位尺寸再等图加载：自撑高测量与首帧排版都以最终行高为准，
                // 图片回来只换内容不改边界，避免行高变化导致的高度跳动/末行截断
                textAttachment.bounds = CGRect(x: 0, y: descender, width: emoteSize, height: emoteSize)
                let textAttachmentString = NSMutableAttributedString(attachment: textAttachment)
                textAttachmentString.append(NSAttributedString(string: " ", attributes: [.font: UIFont.systemFont(ofSize: 10)]))
                attr.replaceCharacters(in: NSRange(range, in: attr.string), with: textAttachmentString)
                KF.url(url)
                    .resizing(referenceSize: CGSize(width: emoteSize, height: emoteSize))
                    .set(to: textAttachment, attributedView: displayView)
            }
        }
        return attr
    }
}
