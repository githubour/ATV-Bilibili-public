//
//  VideoDetailViewController.swift
//  ATV-Bilibili
//
//  Created by yicheng on 2021/4/17.
//

import AVKit
import Combine
import Foundation
import UIKit

import Alamofire
import Kingfisher
import MarqueeLabel
import SnapKit
import TVUIKit

class VideoDetailViewController: UIViewController {
    let backgroundImageView = UIImageView()
    let effectContainerView = UIVisualEffectView(effect: UIBlurEffect(style: .regular))
    let titleLabel = UILabel()
    let upButton = BLCustomTextButton()
    let followButton = BLCustomButton()
    let coverImageView = UIImageView()
    let playButton = BLCustomButton()
    let likeButton = BLCustomButton()
    let coinButton = BLCustomButton()
    let noteView = NoteDetailView()
    let dislikeButton = BLCustomButton()
    let toViewButton = BLCustomButton()
    let actionButtonSpaceView = UIView()
    let durationLabel = UILabel()
    let playCountLabel = UILabel()
    let danmakuLabel = UILabel()
    let uploadTimeLabel = UILabel()
    let bvidLabel = UILabel()
    let followersLabel = UILabel()
    let avatarImageView = UIImageView()
    let favButton = BLCustomButton()
    let pageCollectionView = UICollectionView(frame: .zero, collectionViewLayout: UICollectionViewFlowLayout())
    let recommandCollectionView = UICollectionView(frame: .zero, collectionViewLayout: UICollectionViewFlowLayout())
    let replysCollectionView = UICollectionView(frame: .zero, collectionViewLayout: UICollectionViewFlowLayout())
    var repliesCollectionViewHeightConstraints: NSLayoutConstraint!
    let ugcCollectionView = UICollectionView(frame: .zero, collectionViewLayout: UICollectionViewFlowLayout())
    let pageView = UIView()
    let ugcLabel = UILabel()
    let ugcView = UIView()
    let commentsTitleLabel = UILabel()
    let scrollView = UIScrollView()

    /// 「视频选集」容器里跨 stack 的约束（顶部改挂到分段条 / 高度随分段条显隐切换）
    var pageCollectionViewHeightConstraint: Constraint?
    var pageTitleLabel: UILabel!

    var loadingView = UIActivityIndicatorView()

    var pageCollectionViewTopToTitleConstraint: Constraint?
    var pageCollectionViewTopToRangeConstraint: Constraint?
    let pageRangeSize = 20
    var pageRanges = [PageRange]()
    lazy var pageRangeCollectionView: UICollectionView = {
        let collectionView = UICollectionView(frame: .zero, collectionViewLayout: makePageRangeCollectionViewLayout())
        collectionView.register(BLTextOnlyCollectionViewCell.self)
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.backgroundColor = .clear
        collectionView.clipsToBounds = false
        collectionView.isHidden = true
        return collectionView
    }()

    var epid = 0
    var seasonId = 0
    var aid = 0
    var cid = 0
    var lastPlayCid: Int?
    var playTimeInSecond: Int?
    var subType: Int?
    var data: VideoDetail?
    /// 详情页已经拉到的播放信息：起播时传给播放器，省一次重复请求。
    var detailPlayerInfo: PlayerInfo?
    /// 详情加载代次：快速连点相关视频时，只允许最后一次请求写 UI/播放器。
    var loadGeneration = 0
    var fetchTask: Task<Void, Never>?
    var didSentCoins = 0 {
        didSet {
            if didSentCoins > 0 {
                coinButton.isOn = true
            }
        }
    }

    var isBangumi = false
    var pages = [VideoPage]()

    var hotReplies = [Replys.Reply]()
    var latestReplies = [Replys.Reply]()
    /// 热门页 + 最新页合并后的展示顺序（热门在前，已去重）
    var displayedReplies = [Replys.Reply]()
    var replyTotalCount: Int?
    var replyNextPage = 2
    var hasMoreReplies = false
    var isRepliesLoading = false

    var allUgcEpisodes = [VideoDetail.Info.UgcSeason.UgcVideoInfo]()

    var cancellables = Set<AnyCancellable>()

    static func create(aid: Int, cid: Int?, epid: Int? = nil) -> VideoDetailViewController {
        let vc = VideoDetailViewController()
        vc.aid = aid
        vc.cid = cid ?? 0
        vc.epid = epid ?? 0
        return vc
    }

    static func create(epid: Int) -> VideoDetailViewController {
        let vc = VideoDetailViewController()
        vc.epid = epid
        return vc
    }

    static func create(seasonId: Int) -> VideoDetailViewController {
        let vc = VideoDetailViewController()
        vc.seasonId = seasonId
        return vc
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        setupUI()
        pageCollectionView.register(BLTextOnlyCollectionViewCell.self)
        pageCollectionView.collectionViewLayout = makePageCollectionViewLayout()
        pageCollectionView.clipsToBounds = false
        setupPageRangeCollectionView()
        recommandCollectionView.register(RelatedVideoCell.self)
        ugcCollectionView.register(RelatedVideoCell.self)
        replysCollectionView.register(ReplyCell.self)
        replysCollectionView.register(ReplyLoadMoreCell.self)
        // 评论列表高度由 KVO 跟随 contentSize 完全展开（无内容可滚），必须显式关掉滚动：
        // tvOS 26+ 焦点引擎会把"可滚动"的嵌套集合视图当滚动容器处理，向下找下一项时
        // 试图滚它而非外层 scrollView——它又无内容可滚，结果焦点卡死在第一行
        replysCollectionView.isScrollEnabled = false
        // 4 列紧凑卡片：在同样的页面高度里比原来 3 列 582×360 多放约一倍评论
        let replyLayout = UICollectionViewFlowLayout()
        replyLayout.itemSize = CGSize(width: 430, height: 270)
        replyLayout.minimumLineSpacing = 16
        replyLayout.minimumInteritemSpacing = 16
        replyLayout.sectionInset = UIEdgeInsets(top: 0, left: 60, bottom: 0, right: 60)
        replysCollectionView.collectionViewLayout = replyLayout
        replysCollectionView.clipsToBounds = false
        updateCommentsTitle()
        configureGlass()
        recommandCollectionView.collectionViewLayout = makeRelatedVideoCollectionViewLayout()
        ugcCollectionView.collectionViewLayout = makeRelatedVideoCollectionViewLayout()
        noteView.onPrimaryAction = {
            [weak self] note in
            let detail = ContentDetailViewController.createDesp(content: note.label.text ?? "")
            self?.present(detail, animated: true)
        }

        var focusGuide = UIFocusGuide()
        view.addLayoutGuide(focusGuide)
        NSLayoutConstraint.activate([
            focusGuide.topAnchor.constraint(equalTo: upButton.topAnchor),
            focusGuide.leftAnchor.constraint(equalTo: followButton.rightAnchor),
            focusGuide.rightAnchor.constraint(equalTo: coverImageView.leftAnchor),
            focusGuide.bottomAnchor.constraint(equalTo: upButton.bottomAnchor),
        ])
        focusGuide.preferredFocusEnvironments = [followButton]

        focusGuide = UIFocusGuide()
        view.addLayoutGuide(focusGuide)
        NSLayoutConstraint.activate([
            focusGuide.topAnchor.constraint(equalTo: actionButtonSpaceView.topAnchor),
            focusGuide.leftAnchor.constraint(equalTo: actionButtonSpaceView.leftAnchor),
            focusGuide.rightAnchor.constraint(equalTo: actionButtonSpaceView.rightAnchor),
            focusGuide.bottomAnchor.constraint(equalTo: actionButtonSpaceView.bottomAnchor),
        ])
        focusGuide.preferredFocusEnvironments = [dislikeButton]

        replysCollectionView.publisher(for: \.contentSize).sink { [weak self] newSize in
            self?.repliesCollectionViewHeightConstraints.constant = newSize.height
            self?.view.setNeedsLayout()
        }.store(in: &cancellables)

        reloadData()
    }

    // MARK: - 纯代码装配（原 Main.storyboard 唯一场景）

    /// 等价复刻原 storyboard 的约束关系：
    /// background → effectContainer → scrollView → 纵向 stack
    /// （头图区 / 操作行 / 视频选集 / 合集 / 推荐视频 / 评论）。
    private func setupUI() {
        backgroundImageView.contentMode = .scaleAspectFit
        backgroundImageView.clipsToBounds = true
        backgroundImageView.isUserInteractionEnabled = false
        view.addSubview(backgroundImageView)
        backgroundImageView.snp.makeConstraints { make in
            make.edges.equalToSuperview()
        }

        effectContainerView.effect = UIBlurEffect(style: .regular)
        view.addSubview(effectContainerView)
        effectContainerView.snp.makeConstraints { make in
            make.edges.equalToSuperview()
        }

        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.clipsToBounds = true
        effectContainerView.contentView.addSubview(scrollView)
        scrollView.snp.makeConstraints { make in
            make.edges.equalToSuperview()
        }

        let contentStack = UIStackView()
        contentStack.axis = .vertical
        contentStack.alignment = .fill
        contentStack.distribution = .fill
        contentStack.spacing = 0
        scrollView.addSubview(contentStack)
        contentStack.snp.makeConstraints { make in
            make.leading.trailing.equalToSuperview()
            make.width.equalToSuperview()
            make.top.bottom.equalToSuperview()
        }

        // —— 头图区 ——
        let headerView = UIView()
        titleLabel.text = "Label"
        titleLabel.font = .preferredFont(forTextStyle: .title2)
        titleLabel.numberOfLines = 2
        headerView.addSubview(titleLabel)

        coverImageView.contentMode = .scaleToFill
        coverImageView.clipsToBounds = true
        headerView.addSubview(coverImageView)

        avatarImageView.contentMode = .scaleAspectFit
        avatarImageView.clipsToBounds = true
        upButton.title = "up"
        upButton.addTarget(self, action: #selector(actionShowUpSpace(_:)), for: .primaryActionTriggered)
        configureSymbolButton(followButton, image: "heart", onImage: "heart.fill", title: nil, action: #selector(actionFollow(_:)))
        followersLabel.text = "100万粉丝"
        followersLabel.font = UIFont(name: "HelveticaNeue", size: 28)
        durationLabel.text = "1分1s"
        durationLabel.font = .systemFont(ofSize: 28)
        let clockView = makeIconLabelView(iconName: "clock.fill", iconWidth: 34, iconHeight: 34, label: durationLabel)

        let avatarRow = UIStackView(arrangedSubviews: [avatarImageView, upButton, followButton, followersLabel, clockView])
        avatarRow.axis = .horizontal
        avatarRow.alignment = .center
        avatarRow.distribution = .equalSpacing
        avatarRow.spacing = 30
        headerView.addSubview(avatarRow)
        avatarRow.snp.makeConstraints { make in
            make.top.equalTo(titleLabel.snp.bottom).offset(20)
            make.leading.equalTo(headerView.safeAreaLayoutGuide)
            make.height.equalTo(60)
        }
        avatarImageView.snp.makeConstraints { make in
            make.height.equalTo(avatarRow).multipliedBy(0.833333)
            make.width.equalTo(avatarImageView.snp.height)
        }
        followButton.snp.makeConstraints { make in
            make.height.equalTo(54)
            make.width.equalTo(followButton.snp.height).multipliedBy(20.5 / 18.0)
        }

        playCountLabel.text = "1"
        playCountLabel.font = .systemFont(ofSize: 28)
        let playCountView = makeIconLabelView(iconName: "play.square", iconWidth: 34, iconHeight: 34, label: playCountLabel)
        danmakuLabel.text = "100"
        danmakuLabel.font = .systemFont(ofSize: 28)
        let danmakuView = makeIconLabelView(iconName: "list.bullet.rectangle", iconWidth: 56, iconHeight: 34, label: danmakuLabel)
        uploadTimeLabel.text = "2021-11-11"
        uploadTimeLabel.font = UIFont(name: "HelveticaNeue", size: 28)
        bvidLabel.text = "BVxxxxxx"
        bvidLabel.font = UIFont(name: "HelveticaNeue", size: 28)

        let metaRow = UIStackView(arrangedSubviews: [playCountView, danmakuView, uploadTimeLabel, bvidLabel])
        metaRow.axis = .horizontal
        metaRow.alignment = .fill
        metaRow.spacing = 30
        headerView.addSubview(metaRow)

        headerView.addSubview(noteView)

        titleLabel.snp.makeConstraints { make in
            make.top.equalTo(headerView.safeAreaLayoutGuide.snp.top)
            make.leading.trailing.equalTo(headerView.safeAreaLayoutGuide)
        }
        coverImageView.snp.makeConstraints { make in
            make.top.equalTo(titleLabel.snp.bottom).offset(20)
            make.trailing.equalTo(headerView.safeAreaLayoutGuide)
            make.height.equalTo(350)
            make.width.equalTo(coverImageView.snp.height).multipliedBy(16.0 / 9.0)
            make.bottom.equalTo(headerView.snp.bottom)
        }
        metaRow.snp.makeConstraints { make in
            make.top.equalTo(avatarRow.snp.bottom).offset(24)
            make.leading.equalTo(headerView.safeAreaLayoutGuide)
        }
        noteView.snp.makeConstraints { make in
            make.top.equalTo(metaRow.snp.bottom).offset(10)
            make.leading.equalTo(headerView.safeAreaLayoutGuide)
            make.bottom.equalTo(headerView.snp.bottom).offset(-40)
        }

        // —— 操作行 ——
        configureSymbolButton(playButton, image: "play", onImage: nil, highlightImage: "play.fill", title: "播放", action: #selector(actionPlay(_:)))
        configureSymbolButton(likeButton, image: "hand.thumbsup", onImage: "hand.thumbsup.fill", title: "点赞", action: #selector(actionLike(_:)))
        configureSymbolButton(coinButton, image: "bitcoinsign.circle", onImage: "bitcoinsign.circle.fill", title: "投币", action: #selector(actionCoin(_:)))
        configureSymbolButton(favButton, image: "star", onImage: "star.fill", title: "收藏", action: #selector(actionFavorite(_:)))
        configureSymbolButton(toViewButton, image: "clock", onImage: "clock.fill", title: "稍后再看", action: #selector(actionToView(_:)))
        configureSymbolButton(dislikeButton, image: "hand.thumbsdown", onImage: "hand.thumbsdown.fill", title: "不喜欢", action: #selector(actionDislike(_:)))

        let leftInsetView = UIView()
        leftInsetView.snp.makeConstraints { make in
            make.width.equalTo(60)
        }
        let actionRow = UIStackView(arrangedSubviews: [
            leftInsetView, playButton, likeButton, coinButton, favButton, toViewButton, dislikeButton, actionButtonSpaceView,
        ])
        actionRow.axis = .horizontal
        actionRow.alignment = .fill
        actionRow.distribution = .fill
        actionRow.spacing = 20
        actionRow.snp.makeConstraints { make in
            make.height.equalTo(128)
        }
        for button in [playButton, likeButton, coinButton, favButton, toViewButton, dislikeButton] {
            button.snp.makeConstraints { make in
                make.width.equalTo(160)
            }
        }

        // —— 视频选集 ——
        pageTitleLabel = UILabel()
        pageTitleLabel.text = "视频选集"
        pageTitleLabel.font = .preferredFont(forTextStyle: .title3)
        pageTitleLabel.accessibilityIdentifier = Self.pageSectionTitleIdentifier
        pageView.addSubview(pageTitleLabel)
        pageView.addSubview(pageCollectionView)
        pageCollectionView.dataSource = self
        pageCollectionView.delegate = self
        pageTitleLabel.snp.makeConstraints { make in
            make.top.equalToSuperview().offset(40)
            make.leading.equalTo(pageView.layoutMarginsGuide)
        }
        pageCollectionView.snp.makeConstraints { make in
            pageCollectionViewTopToTitleConstraint = make.top.equalTo(pageTitleLabel.snp.bottom).offset(30).constraint
            make.leading.trailing.equalToSuperview()
            make.bottom.equalToSuperview().offset(-20)
            pageCollectionViewHeightConstraint = make.height.equalTo(90).constraint
        }

        // —— 合集 ——
        ugcLabel.text = "合集"
        ugcLabel.font = .preferredFont(forTextStyle: .title3)
        ugcView.addSubview(ugcLabel)
        ugcView.addSubview(ugcCollectionView)
        ugcCollectionView.backgroundColor = .clear
        ugcCollectionView.clipsToBounds = true
        ugcCollectionView.dataSource = self
        ugcCollectionView.delegate = self
        ugcLabel.snp.makeConstraints { make in
            make.top.equalToSuperview().offset(20)
            make.leading.equalTo(ugcView.layoutMarginsGuide)
        }
        ugcCollectionView.snp.makeConstraints { make in
            make.top.equalTo(ugcLabel.snp.bottom)
            make.leading.trailing.equalToSuperview()
            make.bottom.equalToSuperview()
            make.height.equalTo(320)
        }

        // —— 推荐视频 ——
        let relatedTitleLabel = UILabel()
        relatedTitleLabel.text = "推荐视频"
        relatedTitleLabel.font = .preferredFont(forTextStyle: .title3)
        let relatedView = UIView()
        relatedView.addSubview(relatedTitleLabel)
        relatedView.addSubview(recommandCollectionView)
        recommandCollectionView.backgroundColor = .clear
        recommandCollectionView.clipsToBounds = true
        recommandCollectionView.dataSource = self
        recommandCollectionView.delegate = self
        relatedTitleLabel.snp.makeConstraints { make in
            make.top.equalToSuperview()
            make.leading.equalTo(relatedView.layoutMarginsGuide)
        }
        recommandCollectionView.snp.makeConstraints { make in
            make.top.equalTo(relatedTitleLabel.snp.bottom)
            make.leading.trailing.equalToSuperview()
            make.bottom.equalToSuperview().offset(-20)
            make.height.equalTo(300)
        }

        // —— 评论 ——
        let commentsView = UIView()
        commentsTitleLabel.text = "热门评论"
        commentsTitleLabel.font = .preferredFont(forTextStyle: .title3)
        commentsView.addSubview(commentsTitleLabel)
        commentsView.addSubview(replysCollectionView)
        replysCollectionView.backgroundColor = .clear
        replysCollectionView.clipsToBounds = true
        replysCollectionView.dataSource = self
        replysCollectionView.delegate = self
        commentsTitleLabel.snp.makeConstraints { make in
            make.top.equalToSuperview()
            make.leading.equalTo(commentsView.layoutMarginsGuide)
        }
        replysCollectionView.snp.makeConstraints { make in
            make.top.equalTo(commentsTitleLabel.snp.bottom).offset(20)
            make.leading.trailing.equalToSuperview()
            make.bottom.equalToSuperview().offset(-20)
        }
        repliesCollectionViewHeightConstraints = replysCollectionView.heightAnchor.constraint(equalToConstant: 360)
        repliesCollectionViewHeightConstraints.isActive = true

        // —— 组装纵向 stack（20pt 间隔块等价 storyboard 的 space view） ——
        let gapView = UIView()
        gapView.snp.makeConstraints { make in
            make.height.equalTo(20)
        }
        for item in [headerView, actionRow, gapView, pageView, ugcView, relatedView, commentsView] {
            contentStack.addArrangedSubview(item)
        }

        // storyboard 跨 stack 约束：描述卡右缘对齐「不喜欢」按钮右缘
        noteView.snp.makeConstraints { make in
            make.trailing.equalTo(dislikeButton.snp.trailing)
        }
    }

    private func configureSymbolButton(_ button: BLCustomButton,
                                       image: String,
                                       onImage: String? = nil,
                                       highlightImage: String? = nil,
                                       title: String?,
                                       action: Selector)
    {
        button.image = UIImage(systemName: image)
        if let onImage {
            button.onImage = UIImage(systemName: onImage)
        }
        if let highlightImage {
            button.highLightImage = UIImage(systemName: highlightImage)
        }
        button.title = title
        button.titleColor = UIColor(named: "titleColor") ?? .white
        button.addTarget(self, action: action, for: .primaryActionTriggered)
    }

    /// 图标 + 数值/时间：图标固定尺寸，文字与图标间距 10（原 storyboard 三个复合视图同款）
    private func makeIconLabelView(iconName: String,
                                   iconWidth: CGFloat,
                                   iconHeight: CGFloat,
                                   label: UILabel) -> UIView
    {
        let container = UIView()
        let iconView = UIImageView(image: UIImage(systemName: iconName))
        iconView.contentMode = .scaleAspectFit
        iconView.tintColor = UIColor(named: "titleColor")
        container.addSubview(iconView)
        container.addSubview(label)
        iconView.snp.makeConstraints { make in
            make.leading.centerY.equalToSuperview()
            make.width.equalTo(iconWidth)
            make.height.equalTo(iconHeight)
        }
        label.snp.makeConstraints { make in
            make.leading.equalTo(iconView.snp.trailing).offset(10)
            make.top.bottom.trailing.equalToSuperview()
            make.centerY.equalToSuperview()
        }
        return container
    }

    /// 详情页整体换用 Liquid Glass：全屏底材 + 操作胶囊/描述卡/评论卡统一玻璃
    private func configureGlass() {
        // 全屏底材用 .regular：大面积需要实一点的漫射底，.clear 几乎不压背景，
        // 封面细节全透上来会显得花（胶囊/按钮这类小面积仍用 .clear）
        effectContainerView.effect = BLGlass.effect(.regular)
        // 再压一层暗色，把封面当壁纸用，保证白字与卡片层级
        effectContainerView.contentView.backgroundColor = UIColor.black.withAlphaComponent(0.30)
        [
            playButton, likeButton, coinButton, dislikeButton,
            favButton, toViewButton, upButton, followButton,
        ].forEach { $0.backgroundEffect = BLGlass.effect() }
    }

    func updateCommentsTitle() {
        let count = replyTotalCount ?? displayedReplies.count
        let head = count > 0 ? "评论 \(count.numberString())" : "评论"
        let text = NSMutableAttributedString(
            string: head,
            attributes: [
                .font: UIFont.preferredFont(forTextStyle: .title3),
                .foregroundColor: UIColor.label,
            ]
        )
        if count > 0 {
            text.append(NSAttributedString(
                string: "   热门 + 最新",
                attributes: [
                    .font: UIFont.systemFont(ofSize: 22),
                    .foregroundColor: UIColor.secondaryLabel,
                ]
            ))
        }
        commentsTitleLabel.attributedText = text
    }

    override var preferredFocusedView: UIView? {
        return playButton
    }

    func setupLoading() {
        effectContainerView.isHidden = true
        view.addSubview(loadingView)
        loadingView.color = .white
        loadingView.style = .large
        loadingView.startAnimating()
        loadingView.makeConstraintsBindToCenterOfSuperview()
    }

    /// 直进播放但 cid 还未知（0）时，先停在详情页等 fetchData 解析出真实分 P 再自动起播。
    /// 否则播放器只能拿 pagelist 的第 1P 起播：多 P 稿件跳回 P1、续播断点也会丢。
    var pendingDirectEntry = false

    func present(from vc: UIViewController, directlyEnterVideo: Bool = Settings.directlyEnterVideo) {
        modalPresentationStyle = .custom
        transitioningDelegate = BLTransition.shared
        guard directlyEnterVideo else {
            vc.present(self, animated: true)
            return
        }
        if cid > 0 {
            vc.present(self, animated: true) { [weak self] in
                self?.enterVideoDirectly()
            }
        } else {
            pendingDirectEntry = true
            vc.present(self, animated: true)
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // 直进起播若因撞上自身 present 转场被搁置（enterVideoDirectlyIfResolved 保留了 pendingDirectEntry），
        // 转场结束在这里补一次。数据未必已到手，cid 未解析时保留标记等 fetchData 收尾，
        // 慢网络下不丢自动起播；标记已消费时是空操作
        enterVideoDirectlyIfResolved(detailDataArrived: false)
    }

    func exit(with error: Error) {
        presentError(error, title: "获取失败", dismissSelf: true)
    }

    /// 站内换片/首屏加载统一入口：取消上一轮请求，避免旧响应覆盖新视频。
    func reloadData() {
        fetchTask?.cancel()
        fetchTask = Task { [weak self] in
            await self?.fetchData()
        }
    }
}
