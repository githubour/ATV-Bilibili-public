//
// Created by Yam on 2024/6/9.
//

import Alamofire
import Combine
import SnapKit
import UIKit

class ReplyDetailViewController: UIViewController {
    private var contentView: UIView!
    private var titleLabel: UILabel!
    private var scrollView: UIScrollView!
    private var collectionView: UICollectionView!
    private var collectionHeightConstraint: Constraint?
    private var cancellables = Set<AnyCancellable>()

    private let reply: Replys.Reply
    /// jump_url 的 bvid 解析放在 VC 层（cell 不碰异步、不串复用），解析完局部刷新 section 0
    private var jumpItems: [ReplyCell.JumpItem] = []

    private var hasReplies: Bool { !(reply.replies?.isEmpty ?? true) }

    init(reply: Replys.Reply) {
        self.reply = reply
        super.init(nibName: nil, bundle: nil)
        // 全屏不透明呈现：默认 .automatic 在 tvOS 上会保留底层页面，
        // 展开动画期间新页面透明、与视频详情页重叠，观感很乱
        modalPresentationStyle = .fullScreen
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        // 视图层级（contentView / collectionView）都是 clear，根视图必须给不透明底色，
        // 否则 present 转场期间会透出底下的视频详情页
        view.backgroundColor = .black
        setUpViews()
        resolveJumpItems()
    }

    // MARK: - Private

    private func jumpLink(bvid: String) {
        let aid = BvidConvertor.bv2av(bvid: bvid)
        let detailVC = VideoDetailViewController.create(aid: Int(aid), cid: nil)
        detailVC.present(from: self)
    }

    private func openImages(_ urlStrings: [String]) {
        guard !urlStrings.isEmpty else { return }
        present(ReplyImageViewerController(imageURLStrings: urlStrings), animated: true)
    }

    private func resolveJumpItems() {
        let entries = reply.content.jump_url ?? [:]
        guard !entries.isEmpty else { return }
        Task { [weak self] in
            var items: [ReplyCell.JumpItem] = []
            for (url, jump) in entries {
                guard let bvid = await ReplyUrlBVParser.parser(url: url) else { continue }
                items.append(.init(title: jump.title, bvid: bvid))
            }
            guard let self, !items.isEmpty else { return }
            self.jumpItems = items
            // 只重建主评论那一行，让新增的操作行参与自适应高度；关掉动画避免闪一下
            UIView.performWithoutAnimation {
                self.collectionView.reloadItems(at: [IndexPath(item: 0, section: 0)])
            }
        }
    }

    private func setUpViews() {
        contentView = {
            let view = UIView()
            self.view.addSubview(view)
            view.snp.makeConstraints { make in
                make.edges.equalTo(self.view.safeAreaLayoutGuide)
            }
            return view
        }()

        titleLabel = {
            let label = UILabel()
            contentView.addSubview(label)
            label.font = .boldSystemFont(ofSize: 60)
            label.text = "评论"
            label.snp.makeConstraints { make in
                make.centerX.equalToSuperview()
                make.top.equalToSuperview().offset(20)
            }
            return label
        }()

        scrollView = {
            let sv = UIScrollView()
            sv.clipsToBounds = true
            sv.contentInsetAdjustmentBehavior = .never
            contentView.addSubview(sv)
            sv.snp.makeConstraints { make in
                make.top.equalTo(self.titleLabel.snp.bottom).offset(20)
                make.leading.trailing.bottom.equalToSuperview()
            }
            return sv
        }()

        collectionView = {
            // 焦点可下移的前提是「下方卡片始终存在」：集合视图自身不滚动、按 contentSize 完全展开，
            // 滚动交给外层 scrollView（与视频详情页评论区同一套方案）。
            // 主评论带长图时 cell 可远超一屏，若集合视图自己滚动，tvOS 26+ 焦点引擎会把
            // 视口外太远的子评论单元当作不存在（未物化），导致焦点卡在主评论里下不去
            let cv = UICollectionView(frame: .zero, collectionViewLayout: makeLayout())
            cv.dataSource = self
            cv.delegate = self
            cv.backgroundColor = .clear
            cv.isScrollEnabled = false
            cv.register(ReplyCell.self)
            scrollView.addSubview(cv)
            cv.snp.makeConstraints { make in
                make.top.leading.trailing.bottom.equalTo(scrollView.contentLayoutGuide)
                make.width.equalTo(scrollView.frameLayoutGuide)
                // 初始必须非零：UICollectionView 在零尺寸下不跑布局，contentSize 恒为 0，
                // 下面的 contentSize KVO 就永远等不到第一次更新（死锁）。1pt 只影响第一帧，
                // 首次布局算出 contentSize 后本约束立即被 KVO 改成真实高度
                collectionHeightConstraint = make.height.equalTo(1).constraint
            }
            return cv
        }()

        // options: [] 必须显式给：默认 .initial 会在订阅瞬间推一次 contentSize=(0,0)，
        // 把下面约束的初始非零高度压回 0——零尺寸 collectionView 不跑布局，contentSize 永远
        // 停在 0，KVO 再等不到下一次变化，形成死锁（真机同样会中招）
        collectionView.publisher(for: \.contentSize, options: []).sink { [weak self] size in
            guard size.height > 0 else { return }
            self?.collectionHeightConstraint?.update(offset: size.height)
            // 光改变量不会触发布局求解（详情页评论区同款做法），不补这行页面不会撑开
            self?.view.setNeedsLayout()
        }.store(in: &cancellables)
    }

    private func makeLayout() -> UICollectionViewLayout {
        let layout = UICollectionViewCompositionalLayout { sectionIndex, _ in
            let size = NSCollectionLayoutSize(
                widthDimension: .fractionalWidth(1.0),
                heightDimension: .estimated(sectionIndex == 0 ? 300 : 140)
            )
            let item = NSCollectionLayoutItem(layoutSize: size)
            let group = NSCollectionLayoutGroup.vertical(layoutSize: size, subitems: [item])
            let section = NSCollectionLayoutSection(group: group)
            section.contentInsets = .init(top: 0, leading: 60, bottom: 0, trailing: 60)
            section.interGroupSpacing = 10
            return section
        }
        let configuration = UICollectionViewCompositionalLayoutConfiguration()
        configuration.interSectionSpacing = 20
        layout.configuration = configuration
        return layout
    }
}

extension ReplyDetailViewController: UICollectionViewDataSource, UICollectionViewDelegate {
    func numberOfSections(in collectionView: UICollectionView) -> Int {
        hasReplies ? 2 : 1
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        section == 0 ? 1 : (reply.replies?.count ?? 0)
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        if indexPath.section == 0 {
            let cell = collectionView.dequeue(ReplyCell.self, for: indexPath)
            cell.selfSizingContent = true
            cell.onImageAspectsResolved = { [weak self] in
                guard let self else { return }
                // 图片真实比例确定后重算一次高度；图片约束已在 cell 内 remake，这里不会重新 config、不会循环
                UIView.performWithoutAnimation {
                    self.collectionView.collectionViewLayout.invalidateLayout()
                    self.collectionView.layoutIfNeeded()
                }
            }
            cell.config(reply: reply, style: .detail, jumpItems: jumpItems)
            return cell
        }

        let cell = collectionView.dequeue(ReplyCell.self, for: indexPath)
        cell.selfSizingContent = true
        if let sub = reply.replies?[indexPath.item] {
            cell.config(reply: sub, style: .compact)
        }
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        if indexPath.section == 0 {
            performMainReplyPrimaryAction()
            return
        }
        guard let sub = reply.replies?[indexPath.item] else { return }
        let detail = ReplyDetailViewController(reply: sub)
        present(detail, animated: true)
    }

    /// 主评论卡聚焦后按确认键触发：图片 / 跳转只有一项时直接执行，多项弹选择框。
    /// 卡内操作行只是非焦点提示条（见 ReplyCell），动作入口统一收敛到这里
    private func performMainReplyPrimaryAction() {
        let urls = (reply.content.pictures ?? []).compactMap { URL(string: $0.img_src)?.absoluteString }
        var actions: [(title: String, run: () -> Void)] = []
        if !urls.isEmpty {
            actions.append((urls.count > 1 ? "查看大图（\(urls.count) 张）" : "查看大图", { [weak self] in
                self?.openImages(urls)
            }))
        }
        for item in jumpItems {
            actions.append((item.title, { [weak self] in
                self?.jumpLink(bvid: item.bvid)
            }))
        }
        guard !actions.isEmpty else { return }
        if actions.count == 1 {
            actions[0].run()
            return
        }
        let alert = UIAlertController(title: nil, message: "选择操作", preferredStyle: .actionSheet)
        for action in actions {
            alert.addAction(UIAlertAction(title: action.title, style: .default) { _ in action.run() })
        }
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        present(alert, animated: true)
    }

    func collectionView(_ collectionView: UICollectionView, didUpdateFocusIn context: UICollectionViewFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        guard let next = context.nextFocusedIndexPath else { return }
        if next.section == 0 {
            // 从子评论上移回主评论时，焦点引擎会为「暴露这张超高卡片」自己滚一段并停在卡片中部；
            // 同帧再 setContentOffset 会两段滚动互相打断，页面卡在半空回不到顶。
            // 必须挂到焦点动画的完成回调里，等引擎滚完再把页面拨回绝对顶部
            let previousSection = context.previouslyFocusedIndexPath?.section
            let scrollToTop: () -> Void = { [weak self] in
                self?.scrollView.setContentOffset(.zero, animated: true)
            }
            if let previousSection, previousSection != 0 {
                coordinator.addCoordinatedAnimations({}, completion: scrollToTop)
            } else {
                scrollToTop()
            }
            return
        }
        // 集合视图不再自己滚动，焦点跟随改由外层 scrollView 承担
        guard let cell = context.nextFocusedView as? UICollectionViewCell,
              cell.isDescendant(of: collectionView) else { return }
        let frame = collectionView.convert(cell.frame, to: scrollView)
        scrollView.scrollRectToVisible(frame.insetBy(dx: 0, dy: -60), animated: true)
    }
}

enum ReplyUrlBVParser {
    static func parser(url: String) async -> String? {
        if url.hasPrefix("BV"), url.count == 12 {
            return url
        }

        if url.hasPrefix("https://www.bilibili.com/video/") {
            guard let urlComponents = URLComponents(string: url)
            else { return nil }
            let path = urlComponents.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if let bvid = path.split(separator: "/").filter({ !$0.isEmpty }).last {
                return await parser(url: String(bvid))
            }
            return nil
        }

        // need to get 302 for real url
        if url.hasPrefix("https://b23.tv/") {
            if let realUrl = await MetricsSafeSession.default.request(url, method: .head).serializingData().response.response?.url {
                return await parser(url: realUrl.absoluteString)
            }
        }

        return nil
    }
}
