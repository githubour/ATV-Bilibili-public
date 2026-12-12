//
//  ToViewViewController.swift
//  ATV-Bilibili
//
//  Created by Etan Chen on 2021/4/5.
//

import SnapKit
import UIKit

class ToViewViewController: StandardVideoCollectionViewController<ToViewData> {
    /// 清除服务端标记为「已看完」的条目；destructive 操作，先弹确认框。
    /// 用官方 clear 接口（clean_type=2，与 bilibili.com/watchlater 的「清除已看完」同一调用），
    /// 不再由客户端拉列表按进度筛选、逐条删除。
    private lazy var clearWatchedButton: BLCustomTextButton = {
        let button = BLCustomTextButton()
        button.title = "清除已看完"
        button.titleFont = .systemFont(ofSize: 30, weight: .semibold)
        button.titleColor = .white
        button.backgroundEffect = BLGlass.effect()
        return button
    }()

    /// 顶行任意列卡片上滑 → 引导到右上角按钮（单视频时按钮与卡片水平投影无重叠）
    private let topFocusGuide = UIFocusGuide()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.addSubview(clearWatchedButton)
        clearWatchedButton.onPrimaryAction = { [weak self] _ in
            self?.confirmClearWatched()
        }
        clearWatchedButton.snp.makeConstraints { make in
            make.top.equalTo(view.safeAreaLayoutGuide.snp.top).offset(4)
            make.trailing.equalToSuperview().offset(-80)
            make.height.equalTo(72)
        }
        // 列表整体下移到按钮之下，避免顶行卡片与按钮重叠。
        // show(in:) 装的是原生 NSLayoutConstraint（非 SnapKit），remakeConstraints 清不掉，
        // 只能手动停掉 4 边约束里的 top 再补新的（同 VideoDetailViewController 的 storyboard 约束改法）
        view.constraints
            .filter { ($0.firstItem as? UIView) === collectionVC.view && $0.firstAttribute == .top }
            .forEach { $0.isActive = false }
        collectionVC.view.snp.makeConstraints { make in
            make.top.equalTo(clearWatchedButton.snp.bottom).offset(8)
        }

        view.addLayoutGuide(topFocusGuide)
        topFocusGuide.snp.makeConstraints { make in
            make.leading.trailing.equalTo(collectionVC.view)
            make.top.equalTo(view.safeAreaLayoutGuide.snp.top)
            make.bottom.equalTo(collectionVC.view.snp.top)
        }
        topFocusGuide.preferredFocusEnvironments = [clearWatchedButton]

        updateClearEntry()
    }

    /// 列表为空时按钮无事可做：隐藏并停用顶部焦点引导。
    /// 否则空列表下焦点会落到这个右上角按钮上——它在这里既没有下方卡片、左侧又是头像区，
    /// 焦点进来就出不去了，左侧子 Tab 栏（收藏/追番/关注UP/历史记录）也换不过去。
    private func updateClearEntry() {
        let isEmpty = collectionVC.displayDatas.isEmpty
        let wasFocused = clearWatchedButton.isFocused
        clearWatchedButton.isHidden = isEmpty
        topFocusGuide.isEnabled = !isEmpty
        // 清空列表时焦点原本就停在这个按钮上，隐藏后要主动交还给上层（左侧子 Tab 栏）
        if isEmpty, wasFocused {
            setNeedsFocusUpdate()
            updateFocusIfNeeded()
        }
    }

    /// 空列表时内容区没有可聚焦项，别把焦点交给空的 collectionView，交给上层决定
    override var preferredFocusEnvironments: [UIFocusEnvironment] {
        collectionVC.displayDatas.isEmpty ? [] : super.preferredFocusEnvironments
    }

    override func reallyReloadData() async {
        await super.reallyReloadData()
        updateClearEntry()
    }

    private func confirmClearWatched() {
        let alert = UIAlertController(title: "清除已看完",
                                      message: "将清除服务端标记为已看完的视频，清除后不再出现在稍后再看中",
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "清除", style: .destructive) { [weak self] _ in
            self?.clearWatched()
        })
        alert.addAction(UIAlertAction(title: NSLocalizedString("Cancel", comment: "Cancel Action"), style: .cancel))
        present(alert, animated: true)
    }

    private func clearWatched() {
        Task { [weak self] in
            guard let self else { return }
            do {
                try await WebRequest.requestToViewClearWatched()
                self.presentToast("已清除已看完的视频")
            } catch {
                self.presentError(error, title: "清除失败")
            }
            // 失败也可能已清掉一部分，统一刷一次让列表回到真实状态
            self.reloadData()
        }
    }

    override func setupCollectionView() {
        super.setupCollectionView()
        collectionVC.didSelect = { [weak self] record in
            guard let self,
                  let record = record as? ToViewData
            else { return }
            goDetail(with: record)
        }
        // 覆写基类的长按菜单：删除之外还要保留连续播放，否则会被整体覆盖掉
        collectionVC.didLongPress = {
            [weak self] record, index in
            guard let self,
                  let record = record as? ToViewData
            else { return }
            let alert = UIAlertController(title: nil, message: record.title, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: NSLocalizedString("Delete", comment: "Delete Action"), style: .destructive) { [weak self] _ in
                self?.del(with: record)
            })
            addSequencePlayActions(to: alert, from: index)
            alert.addAction(UIAlertAction(title: NSLocalizedString("Cancel", comment: "Cancel Action"), style: .cancel))
            self.present(alert, animated: true)
        }
    }

    override func supportPullToLoad() -> Bool {
        return false
    }

    override func goDetail(with feed: ToViewData) {
        let vc = VideoDetailViewController.create(aid: feed.aid, cid: feed.cid)
        vc.present(from: self)
    }

    func del(with toViewItem: ToViewData) {
        let aid = toViewItem.aid
        Task { [weak self] in
            guard let self else { return }
            do {
                try await WebRequest.requestToViewDel(aid: aid)
                self.reloadData()
            } catch {
                self.presentError(error, title: "删除失败")
            }
        }
    }

    override func request(page: Int) async throws -> [ToViewData] {
        return try await WebRequest.requestToView()
    }
}

struct ToViewData: PlayableData, Codable {
    let title: String
    let cid: Int
    let aid: Int
    let owner: VideoOwner
    let pic: URL?
    let pubdate: Int
    let duration: Int
    let stat: Stat?

    var durationString: String {
        TimeInterval(duration).timeString()
    }

    struct Stat: Codable, Hashable {
        let view: Int
        let danmaku: Int
    }

    var ownerName: String {
        return owner.name
    }

    var avatar: URL? { owner.face.flatMap(URL.init(string:)) }

    var date: String? {
        return DateFormatter.stringFor(timestamp: pubdate)
    }

    var overlay: DisplayOverlay? {
        .video(play: stat?.view, danmaku: stat?.danmaku, durationText: durationString)
    }
}

extension WebRequest {
    static func requestToView() async throws -> [ToViewData] {
        struct Resp: Codable {
            var list: [ToViewData]?
        }
        let res: Resp = try await request(url: EndPoint.toViewList)
        return res.list ?? []
    }

    /// 加入稍后再看。幂等：已存在于列表中时服务端同样返回 code 0
    static func requestToViewAdd(aid: Int) async throws {
        try await requestVoid(method: .post, url: EndPoint.toViewAdd, parameters: ["aid": aid])
    }

    /// 删除稍后再看。走统一请求层，失败抛错由页面提示，不再静默刷新。
    static func requestToViewDel(aid: Int) async throws {
        guard let csrf = CookieHandler.shared.csrf() else {
            throw RequestError.statusFail(code: -1, message: "登录状态异常，请重新扫码登录")
        }
        try await requestVoid(method: .post,
                              url: EndPoint.toViewDel,
                              parameters: ["aid": aid, "csrf": csrf])
    }

    /// 清除已看完：官方 clear 接口，clean_type=2（ALL=0 / 失效=1 / 已看完=2）。
    /// 与 bilibili.com/watchlater 「清除已看完」同一调用；由服务端判定，客户端不再按进度筛选。
    static func requestToViewClearWatched() async throws {
        guard CookieHandler.shared.csrf() != nil else {
            throw RequestError.statusFail(code: -1, message: "登录状态异常，请重新扫码登录")
        }
        try await requestVoid(method: .post,
                              url: EndPoint.toViewClear,
                              parameters: ["clean_type": 2])
    }

    /// 当前 aid 是否已在稍后再看列表中（详情页按钮状态回填；查询失败按不在列表处理）
    static func requestIsInToView(aid: Int) async -> Bool {
        let list = (try? await requestToView()) ?? []
        return list.contains { $0.aid == aid }
    }
}
