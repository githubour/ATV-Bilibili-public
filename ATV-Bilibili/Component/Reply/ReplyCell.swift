//
// Created by Yam on 2024/6/9.
//

import Kingfisher
import SnapKit
import UIKit

/// 玻璃底材的评论卡容器：圆角在自身 layoutSubviews 里按当前高度计算，
/// 不依赖外层 cell 首次布局时序（见 BLCapsuleView.swift 头注释的坑）
fileprivate final class ReplyGlassBackgroundView: UIVisualEffectView {
    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = BLCardCornerRadius.value(forHeight: bounds.height)
        layer.cornerCurve = .continuous
    }
}

/// 评论卡：三处共用同一实现——详情页网格卡（紧凑、固定尺寸、3 行截断）、
/// 楼中楼主评论（大字号 + 图片 + 操作行）、楼中楼子评论（紧凑、完整撑高）。
/// 只有一套布局与一套自撑高测量，避免出现「修了一个场景、漏了另一个」。
final class ReplyCell: BLMotionCollectionViewCell {
    struct JumpItem {
        let title: String
        let bvid: String
    }

    /// compact：网格卡与子评论；detail：楼中楼主评论（大字号、支持图片/操作行）
    enum Style {
        case compact
        case detail
    }

    private struct Metrics {
        let insets: UIEdgeInsets
        let spacing: CGFloat
        let nameFontSize: CGFloat
        let metaFontSize: CGFloat
        let contentFontSize: CGFloat
        let likeIconSize: CGFloat
    }

    private static let compactMetrics = Metrics(
        insets: UIEdgeInsets(top: 36, left: 36, bottom: 32, right: 36),
        spacing: 20,
        nameFontSize: 26,
        metaFontSize: 22,
        contentFontSize: 28,
        likeIconSize: 18
    )
    private static let detailMetrics = Metrics(
        insets: UIEdgeInsets(top: 40, left: 40, bottom: 40, right: 40),
        spacing: 24,
        nameFontSize: 30,
        metaFontSize: 24,
        contentFontSize: 32,
        likeIconSize: 20
    )
    private static let imageMaxHeight: CGFloat = 720
    private static let placeholderRatio: CGFloat = 16.0 / 9.0
    private static let imageProcessorSize = CGSize(width: 1600, height: 1600)

    private let containerView = ReplyGlassBackgroundView(effect: BLGlass.effect())
    private let avatarImageView = UIImageView()
    private let userNameLabel = UILabel()
    private let likeIconView = UIImageView(image: UIImage(systemName: "heart.fill"))
    private let metaLabel = UILabel()
    private let contentLabel = UILabel()
    private let headerStack = UIStackView()
    private let imageStackView = UIStackView()
    private let actionStackView = UIStackView()
    private let rootStack = UIStackView()
    /// 固定尺寸网格卡里吸收多余高度的占位（自撑高时高度为 0）
    private let bottomSpacer = UIView()

    private var style: Style = .compact
    private var metaStack = UIStackView()

    private var imageURLStrings: [String] = []
    private var appliedRatios: [CGFloat] = []
    private var pendingImageLoads = 0
    private var configGeneration = 0

    /// 0 = 不限行数（楼中楼页）；详情页紧凑卡设 3，配合 430×270 的卡片尺寸
    var maxContentLines = 0 {
        didSet { contentLabel.numberOfLines = maxContentLines }
    }

    /// 楼中楼页全宽单列用：开启后高度按内容完整撑开（CompositionalLayout estimated 高度）；
    /// 详情页固定尺寸卡保持关闭（此时底部占位吸收多余高度，内容保持顶部对齐）
    var selfSizingContent = false {
        didSet { bottomSpacer.isHidden = selfSizingContent }
    }

    /// 所有图片的真实宽高比确定后回调一次，供 VC 触发 collectionView 重算高度
    var onImageAspectsResolved: (() -> Void)?

    override func setup() {
        super.setup()
        // 焦点放大刻意收小：评论卡行距只有 10pt，基类 1.1 倍的下缘会压进下一行 18pt，
        // tvOS 26+ 焦点引擎按变换后几何找下一项，纵向候选与聚焦卡重叠时会拒移动；
        // 1.03 倍下缘只探出 5.4pt，选中感靠玻璃底材的系统焦点效果 + 倾斜视差补足
        scaleFactor = 1.03
        backgroundColor = .clear
        contentView.backgroundColor = .clear

        containerView.clipsToBounds = true
        contentView.addSubview(containerView)
        containerView.snp.makeConstraints { make in
            make.edges.equalToSuperview()
        }

        avatarImageView.contentMode = .scaleAspectFill
        avatarImageView.clipsToBounds = true
        avatarImageView.layer.cornerRadius = 25
        avatarImageView.snp.makeConstraints { make in
            make.size.equalTo(50)
        }

        userNameLabel.textColor = .secondaryLabel
        userNameLabel.lineBreakMode = .byTruncatingTail
        userNameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        likeIconView.tintColor = .secondaryLabel
        likeIconView.contentMode = .scaleAspectFit

        metaLabel.font = .systemFont(ofSize: Self.compactMetrics.metaFontSize)
        metaLabel.textColor = .secondaryLabel
        metaLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        contentLabel.textColor = .label
        contentLabel.numberOfLines = 0
        contentLabel.lineBreakMode = .byTruncatingTail
        // 长文/长图共存时 UIStackView 会优先压缩 label，撑不住就变省略号；顶住垂直压缩
        contentLabel.setContentCompressionResistancePriority(.required, for: .vertical)

        metaStack = UIStackView(arrangedSubviews: [likeIconView, metaLabel])
        metaStack.axis = .horizontal
        metaStack.spacing = 6
        metaStack.alignment = .center

        headerStack.axis = .horizontal
        headerStack.spacing = 16
        headerStack.alignment = .center
        headerStack.addArrangedSubview(avatarImageView)
        headerStack.addArrangedSubview(userNameLabel)
        headerStack.addArrangedSubview(metaStack)

        imageStackView.axis = .vertical
        imageStackView.spacing = 16
        imageStackView.alignment = .center
        imageStackView.isHidden = true

        actionStackView.axis = .horizontal
        actionStackView.spacing = 20
        actionStackView.alignment = .leading
        actionStackView.isHidden = true

        bottomSpacer.setContentHuggingPriority(UILayoutPriority(1), for: .vertical)
        bottomSpacer.setContentCompressionResistancePriority(UILayoutPriority(1), for: .vertical)

        rootStack.axis = .vertical
        rootStack.alignment = .fill
        rootStack.addArrangedSubview(headerStack)
        // 操作行放在头部下方：长图会把 cell 撑到远超一屏，按钮留在底部时既容易被裁，
        // 焦点回到主评论也只滚到 cell 底部、看不到头像。靠上放让入口始终可见可聚焦
        rootStack.addArrangedSubview(actionStackView)
        rootStack.addArrangedSubview(contentLabel)
        rootStack.addArrangedSubview(imageStackView)
        rootStack.addArrangedSubview(bottomSpacer)

        containerView.contentView.addSubview(rootStack)
        applyStyleMetrics()
    }

    private var currentMetrics: Metrics {
        style == .detail ? Self.detailMetrics : Self.compactMetrics
    }

    private func applyStyleMetrics() {
        let metrics = currentMetrics
        userNameLabel.font = .systemFont(ofSize: metrics.nameFontSize, weight: .semibold)
        metaLabel.font = .systemFont(ofSize: metrics.metaFontSize)
        contentLabel.font = .systemFont(ofSize: metrics.contentFontSize)
        rootStack.spacing = metrics.spacing
        // 四边 required 等式贯通约束链，配合 label 的 required 垂直抗压，
        // 让自撑高时 cell 高度随文字/图片完整撑开
        rootStack.snp.remakeConstraints { $0.edges.equalToSuperview().inset(metrics.insets) }
        likeIconView.snp.remakeConstraints { $0.size.equalTo(metrics.likeIconSize) }
    }

    /// 自撑高入口（楼中楼页）：显式设置换行宽度后按行宽求完整内容高度。
    /// 不设置 preferredMaxLayoutWidth 时，UILabel 在首次布局前会按单行宽度上报高度，
    /// 卡片会被定死成一行 + 省略号（真机 tvOS 27.2.1 已实测复现）
    override func preferredLayoutAttributesFitting(_ layoutAttributes: UICollectionViewLayoutAttributes) -> UICollectionViewLayoutAttributes {
        guard selfSizingContent else {
            return super.preferredLayoutAttributesFitting(layoutAttributes)
        }
        let width = layoutAttributes.frame.width
        let metrics = currentMetrics
        let labelWidth = width - metrics.insets.left - metrics.insets.right
        if labelWidth > 0, abs(contentLabel.preferredMaxLayoutWidth - labelWidth) > 0.5 {
            contentLabel.preferredMaxLayoutWidth = labelWidth
        }
        let fittingHeight = contentView.systemLayoutSizeFitting(
            CGSize(width: width, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        ).height
        var attributes = layoutAttributes
        attributes.frame.size = CGSize(width: width, height: ceil(fittingHeight))
        return attributes
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        configGeneration += 1
        clearImages()
        actionStackView.arrangedSubviews.forEach { $0.removeFromSuperview() }
        actionStackView.isHidden = true
        avatarImageView.kf.cancelDownloadTask()
        imageURLStrings.removeAll()
        appliedRatios.removeAll()
        pendingImageLoads = 0
        onImageAspectsResolved = nil
        contentLabel.attributedText = nil
        contentLabel.text = nil
    }

    func config(reply: Replys.Reply, style: Style, jumpItems: [JumpItem] = []) {
        if style != self.style {
            self.style = style
            applyStyleMetrics()
        }
        configGeneration += 1
        avatarImageView.kf.setImage(with: URL(string: reply.member.avatar), options: .avatar)
        userNameLabel.text = reply.member.uname
        if let attr = reply.createAttributedString(displayView: contentLabel) {
            // 富文本统一补语义前景色，保证深色玻璃底上的可读性
            let styled = NSMutableAttributedString(attributedString: attr)
            styled.addAttribute(.foregroundColor, value: UIColor.label, range: NSRange(location: 0, length: styled.length))
            contentLabel.attributedText = styled
        } else {
            contentLabel.text = reply.content.message
        }

        let likeCount = reply.like ?? 0
        var metaParts = [String]()
        if likeCount > 0 { metaParts.append("\(likeCount)") }
        if let time = DateFormatter.relativeTimeStringFor(timestamp: reply.ctime) { metaParts.append(time) }
        likeIconView.isHidden = likeCount <= 0
        metaLabel.text = metaParts.joined(separator: " · ")

        if style == .detail {
            configureImages(reply.content.pictures ?? [])
            configureActionHints(jumpItems: jumpItems)
        } else {
            clearImages()
            imageURLStrings.removeAll()
            imageStackView.isHidden = true
            actionStackView.arrangedSubviews.forEach { $0.removeFromSuperview() }
            actionStackView.isHidden = true
        }
    }

    // MARK: - 图片

    private func clearImages() {
        for view in imageStackView.arrangedSubviews {
            (view as? UIImageView)?.kf.cancelDownloadTask()
            view.removeFromSuperview()
        }
    }

    private func configureImages(_ pictures: [Replys.Reply.Content.Picture]) {
        clearImages()
        appliedRatios.removeAll()
        pendingImageLoads = 0

        let items = pictures.compactMap { picture -> (String, Replys.Reply.Content.Picture)? in
            guard URL(string: picture.img_src) != nil else { return nil }
            return (picture.img_src, picture)
        }
        imageURLStrings = items.map { $0.0 }
        imageStackView.isHidden = items.isEmpty
        guard !items.isEmpty else { return }

        let generation = configGeneration
        for (index, item) in items.enumerated() {
            let (urlString, picture) = item
            guard let url = URL(string: urlString) else { continue }

            let imageView = UIImageView()
            imageView.contentMode = .scaleAspectFit
            imageView.clipsToBounds = true
            imageView.layer.cornerRadius = 16
            imageView.layer.cornerCurve = .continuous
            // 加载完成前保持透明（alpha=0 仍占布局高度、不触发 cell 跳高）：
            // present 转场期间不会露出浅色方框 / 两侧遮盖，也看不到占位比例 → 真实比例的形状变形
            imageView.backgroundColor = .clear
            imageView.alpha = 0
            imageStackView.addArrangedSubview(imageView)

            let initialRatio: CGFloat
            if let w = picture.img_width, let h = picture.img_height, w > 0, h > 0 {
                initialRatio = CGFloat(w) / CGFloat(h)
            } else {
                initialRatio = Self.placeholderRatio
            }
            UIView.performWithoutAnimation {
                applyRatio(initialRatio, to: imageView)
            }
            appliedRatios.append(initialRatio)

            pendingImageLoads += 1
            imageView.kf.setImage(
                with: url,
                options: [.processor(DownsamplingImageProcessor(size: Self.imageProcessorSize))],
                completionHandler: { [weak self, weak imageView] result in
                    guard let self, self.configGeneration == generation, let imageView else { return }
                    self.pendingImageLoads -= 1
                    // 比例校正、强制布局、显形都在无动画上下文里完成：
                    // 图片直接以最终形状出现，不参与 present 转场，也不会从「方形」被拉成「长条」
                    UIView.performWithoutAnimation {
                        if case let .success(value) = result {
                            let size = value.image.size
                            self.updateRatio(size.width / max(size.height, 1), at: index, for: imageView)
                        }
                        self.imageStackView.layoutIfNeeded()
                        imageView.alpha = 1
                    }
                    if self.pendingImageLoads <= 0 {
                        DispatchQueue.main.async { [weak self] in
                            guard let self, self.configGeneration == generation else { return }
                            self.onImageAspectsResolved?()
                        }
                    }
                }
            )
        }
    }

    /// 宽度铺满 + 高度按宽高比（不超上限）：scaleAspectFit 会把图片等比居中到这个框里，
    /// 竖长图不再被横向等分压成细线；纯约束即可撑开自适应高度，不依赖运行时宽度数值。
    private func applyRatio(_ ratio: CGFloat, to imageView: UIImageView) {
        let safeRatio = max(ratio, 0.05)
        imageView.snp.remakeConstraints { make in
            make.width.equalToSuperview()
            make.height.equalTo(imageView.snp.width).multipliedBy(1.0 / safeRatio).priority(.high)
            make.height.lessThanOrEqualTo(Self.imageMaxHeight)
        }
    }

    private func updateRatio(_ ratio: CGFloat, at index: Int, for imageView: UIImageView) {
        guard index < appliedRatios.count, abs(appliedRatios[index] - ratio) > 0.02 else { return }
        appliedRatios[index] = ratio
        applyRatio(ratio, to: imageView)
    }

    // MARK: - 操作行

    /// 非焦点化操作提示条：焦点必须留在卡片本身——cell 聚焦时跨行下移由集合视图内部
    /// 行导航处理（详情页网格长期验证可用）；按钮聚焦会走通用焦点系统的方向搜索，
    /// 候选被限制在可视视口内，视口外的子评论变成死角（真机 tvOS 27.2.1 复现）。
    /// 点击动作由 VC 的 didSelectItemAt 承担（图片/跳转多于一项时弹选择框）
    private final class ReplyActionHintButton: BLCustomTextButton {
        override var canBecomeFocused: Bool { false }
    }

    private func configureActionHints(jumpItems: [JumpItem]) {
        actionStackView.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let hasImages = !imageURLStrings.isEmpty
        actionStackView.isHidden = !hasImages && jumpItems.isEmpty
        guard !actionStackView.isHidden else { return }

        if hasImages {
            let hint = ReplyActionHintButton()
            hint.isUserInteractionEnabled = false
            hint.title = imageURLStrings.count > 1 ? "查看大图（\(imageURLStrings.count) 张）" : "查看大图"
            actionStackView.addArrangedSubview(hint)
        }
        for item in jumpItems {
            let hint = ReplyActionHintButton()
            hint.isUserInteractionEnabled = false
            hint.title = item.title
            actionStackView.addArrangedSubview(hint)
        }
    }
}
