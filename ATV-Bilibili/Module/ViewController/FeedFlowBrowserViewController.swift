//
//  FeedFlowBrowserViewController.swift
//  ATV-Bilibili
//
//  Created by OpenAI on 2026/4/6.
//

import SnapKit
import UIKit

class FeedFlowBrowserViewController: UIViewController, BLTabBarContentVCProtocol {
    let preloadDelayNs: UInt64 = 1_000_000_000
    let dataSource: FeedFlowDataSource

    var items = [FeedFlowItem]()
    var focusedIndex = 0
    var isLoading = false
    var previewTask: Task<Void, Never>?
    var playbackWarmupTask: Task<Void, Never>?
    var dataLoadTask: Task<Void, Never>?
    var loadMoreTask: Task<[FeedFlowItem], Error>?
    var loadGeneration = 0
    let playContextCache = PlayContextCache()
    lazy var mediaWarmupManager = PlayerMediaWarmupManager(playContextCache: playContextCache)
    lazy var sequenceProvider = VideoSequenceProvider(seq: [], kind: dataSource.playbackQueueKind)
    var lastPlayedItemIdentity: String?
    var isPresentingFeedFlow = false
    var activeReloadToken = ""
    var lastReloadDate = Date.distantPast

    var previewController: VideoPlayerViewController?

    lazy var listCollectionView: UICollectionView = {
        let layout = UICollectionViewCompositionalLayout { _, _ in
            let itemSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .absolute(132))
            let item = NSCollectionLayoutItem(layoutSize: itemSize)
            let groupSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .absolute(132))
            let group = NSCollectionLayoutGroup.vertical(layoutSize: groupSize, subitems: [item])
            let section = NSCollectionLayoutSection(group: group)
            section.interGroupSpacing = 16
            section.contentInsets = NSDirectionalEdgeInsets(top: 24, leading: 0, bottom: 24, trailing: 20)
            return section
        }
        let collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.backgroundColor = .clear
        collectionView.remembersLastFocusedIndexPath = false
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.clipsToBounds = false
        collectionView.allowsSelection = true
        collectionView.register(FeedFlowListCell.self)
        return collectionView
    }()

    let listTitleLabel: UILabel = {
        let label = UILabel()
        label.font = .systemFont(ofSize: 42, weight: .bold)
        label.textColor = .white
        return label
    }()

    let previewHostView: UIView = {
        let view = UIView()
        view.backgroundColor = .black
        view.clipsToBounds = true
        return view
    }()

    let previewPlaceholderView: UIImageView = {
        let iv = UIImageView()
        iv.contentMode = .scaleAspectFill
        iv.clipsToBounds = true
        return iv
    }()

    let previewLoadingView = UIActivityIndicatorView(style: .large)

    let leftGradientScrimView: UIView = {
        let view = UIView()
        view.isUserInteractionEnabled = false
        return view
    }()

    let bottomGradientScrimView: UIView = {
        let view = UIView()
        view.isUserInteractionEnabled = false
        return view
    }()

    let infoOverlayView: UIView = {
        let view = UIView()
        view.isUserInteractionEnabled = false
        return view
    }()

    let previewTitleLabel: UILabel = {
        let label = UILabel()
        label.font = .systemFont(ofSize: 44, weight: .bold)
        label.textColor = .white
        label.numberOfLines = 2
        return label
    }()

    let previewMetaLabel: UILabel = {
        let label = UILabel()
        label.font = .systemFont(ofSize: 28, weight: .medium)
        label.textColor = UIColor.white.withAlphaComponent(0.85)
        label.numberOfLines = 1
        return label
    }()

    let previewHintLabel: UILabel = {
        let label = UILabel()
        label.font = .systemFont(ofSize: 24, weight: .medium)
        label.textColor = UIColor.white.withAlphaComponent(0.72)
        label.numberOfLines = 2
        return label
    }()

    let emptyStateLabel: UILabel = {
        let label = UILabel()
        label.font = .systemFont(ofSize: 30, weight: .medium)
        label.textColor = UIColor.white.withAlphaComponent(0.72)
        label.numberOfLines = 2
        label.textAlignment = .center
        label.isHidden = true
        return label
    }()

    init(dataSource: FeedFlowDataSource) {
        self.dataSource = dataSource
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var preferredFocusEnvironments: [UIFocusEnvironment] {
        [listCollectionView]
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        restoresFocusAfterTransition = false
        view.backgroundColor = .black
        setupUI()
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(handleAppWillResignActive),
                                               name: UIApplication.willResignActiveNotification,
                                               object: nil)
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(handleAppDidBecomeActive),
                                               name: UIApplication.didBecomeActiveNotification,
                                               object: nil)
        reloadData()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        previewTask?.cancel()
        playbackWarmupTask?.cancel()
        dataLoadTask?.cancel()
        loadMoreTask?.cancel()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if activeReloadToken != dataSource.reloadToken {
            reloadData()
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        suspendPreview(cancelWarmups: !isPresentingFeedFlow)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        isPresentingFeedFlow = false
        guard !autoReloadIfNeeded() else { return }
        syncSelectionFromSequenceProvider()
        resumePreviewIfNeeded()
    }

    @objc private func handleAppWillResignActive() {
        guard isViewLoaded, view.window != nil else { return }
        suspendPreview(cancelWarmups: true)
    }

    @objc private func handleAppDidBecomeActive() {
        guard isViewLoaded, view.window != nil else { return }
        guard !autoReloadIfNeeded() else { return }
        resumePreviewIfNeeded()
    }

    func setupUI() {
        view.addSubview(previewHostView)
        previewHostView.addSubview(previewPlaceholderView)
        view.addSubview(previewLoadingView)

        previewHostView.snp.makeConstraints { make in
            make.edges.equalToSuperview()
        }

        previewPlaceholderView.snp.makeConstraints { make in
            make.edges.equalToSuperview()
        }

        previewLoadingView.hidesWhenStopped = true
        previewLoadingView.snp.makeConstraints { make in
            make.center.equalToSuperview()
        }

        view.addSubview(leftGradientScrimView)
        view.addSubview(bottomGradientScrimView)

        leftGradientScrimView.snp.makeConstraints { make in
            make.top.leading.bottom.equalToSuperview()
            make.width.equalToSuperview().multipliedBy(0.5)
        }

        bottomGradientScrimView.snp.makeConstraints { make in
            make.leading.trailing.bottom.equalToSuperview()
            make.height.equalToSuperview().multipliedBy(0.35)
        }

        view.addSubview(listTitleLabel)
        view.addSubview(listCollectionView)

        listTitleLabel.snp.makeConstraints { make in
            make.top.equalTo(view.safeAreaLayoutGuide.snp.top).offset(12)
            make.leading.equalToSuperview().offset(48)
        }

        listCollectionView.snp.makeConstraints { make in
            make.top.equalTo(listTitleLabel.snp.bottom).offset(18)
            make.leading.equalToSuperview().offset(36)
            make.bottom.equalTo(view.safeAreaLayoutGuide.snp.bottom).offset(-24)
            make.width.equalTo(470)
        }

        view.addSubview(infoOverlayView)
        infoOverlayView.addSubview(previewTitleLabel)
        infoOverlayView.addSubview(previewMetaLabel)
        infoOverlayView.addSubview(previewHintLabel)

        infoOverlayView.snp.makeConstraints { make in
            make.trailing.equalToSuperview().offset(-60)
            make.bottom.equalTo(view.safeAreaLayoutGuide.snp.bottom).offset(-40)
            make.width.equalTo(500)
        }

        previewTitleLabel.snp.makeConstraints { make in
            make.top.leading.trailing.equalToSuperview()
        }

        previewMetaLabel.snp.makeConstraints { make in
            make.top.equalTo(previewTitleLabel.snp.bottom).offset(10)
            make.leading.trailing.equalToSuperview()
        }

        previewHintLabel.snp.makeConstraints { make in
            make.top.equalTo(previewMetaLabel.snp.bottom).offset(8)
            make.leading.trailing.bottom.equalToSuperview()
        }

        view.addSubview(emptyStateLabel)
        emptyStateLabel.snp.makeConstraints { make in
            make.center.equalToSuperview()
            make.leading.trailing.equalToSuperview().inset(60)
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        installGradientLayers()
    }

    func installGradientLayers() {
        if leftGradientScrimView.layer.sublayers?.first(where: { $0 is CAGradientLayer }) == nil {
            let leftGradient = CAGradientLayer()
            leftGradient.colors = [UIColor.black.withAlphaComponent(0.35).cgColor,
                                   UIColor.black.withAlphaComponent(0.0).cgColor]
            leftGradient.startPoint = CGPoint(x: 0, y: 0.5)
            leftGradient.endPoint = CGPoint(x: 1, y: 0.5)
            leftGradientScrimView.layer.insertSublayer(leftGradient, at: 0)
        }
        if let leftGradient = leftGradientScrimView.layer.sublayers?.first as? CAGradientLayer {
            leftGradient.frame = leftGradientScrimView.bounds
        }

        if bottomGradientScrimView.layer.sublayers?.first(where: { $0 is CAGradientLayer }) == nil {
            let bottomGradient = CAGradientLayer()
            bottomGradient.colors = [UIColor.black.withAlphaComponent(0.0).cgColor,
                                     UIColor.black.withAlphaComponent(0.55).cgColor]
            bottomGradient.startPoint = CGPoint(x: 0.5, y: 0)
            bottomGradient.endPoint = CGPoint(x: 0.5, y: 1)
            bottomGradientScrimView.layer.insertSublayer(bottomGradient, at: 0)
        }
        if let bottomGradient = bottomGradientScrimView.layer.sublayers?.first as? CAGradientLayer {
            bottomGradient.frame = bottomGradientScrimView.bounds
        }
    }

    func resolvedSelectionIndex() -> Int? {
        guard !items.isEmpty else { return nil }
        if let lastPlayedItemIdentity,
           let matchedIndex = items.firstIndex(where: { $0.identityKey == lastPlayedItemIdentity })
        {
            return matchedIndex
        }
        return min(sequenceProvider.currentIndex, items.count - 1)
    }

    func ensureListCollectionViewIsSynced() {
        guard listCollectionView.numberOfItems(inSection: 0) != items.count else { return }
        listCollectionView.reloadData()
        listCollectionView.layoutIfNeeded()
    }

    func refreshVisibleListCells() {
        listCollectionView.visibleCells.compactMap { $0 as? FeedFlowListCell }.forEach { cell in
            guard let indexPath = listCollectionView.indexPath(for: cell),
                  items.indices.contains(indexPath.item)
            else { return }
            cell.configure(with: items[indexPath.item], isCurrent: indexPath.item == focusedIndex)
        }
    }

    func updateSelectionFromPlayInfo(_ playInfo: PlayInfo) {
        let identityKey = FeedFlowItem.identityKey(for: playInfo)
        lastPlayedItemIdentity = identityKey
        guard let matchedIndex = items.firstIndex(where: { $0.identityKey == identityKey }) else { return }
        focusedIndex = matchedIndex
        sequenceProvider.setCurrentIndex(matchedIndex)
    }

    func applyReturnedPlaybackSelection(_ playInfo: PlayInfo) {
        updateSelectionFromPlayInfo(playInfo)
        guard isViewLoaded, view.window != nil, presentedViewController == nil else { return }
        syncSelectionFromSequenceProvider()
    }

    func syncSelectionFromSequenceProvider() {
        guard let targetIndex = resolvedSelectionIndex() else { return }
        ensureListCollectionViewIsSynced()
        guard listCollectionView.numberOfItems(inSection: 0) > targetIndex else { return }
        focusedIndex = targetIndex
        sequenceProvider.setCurrentIndex(targetIndex)
        let targetIndexPath = IndexPath(item: targetIndex, section: 0)
        listCollectionView.selectItem(at: targetIndexPath, animated: false, scrollPosition: .centeredVertically)
        listCollectionView.scrollToItem(at: targetIndexPath, at: .centeredVertically, animated: false)
        refreshVisibleListCells()
        schedulePreview(for: items[targetIndex])
        setNeedsFocusUpdate()
        updateFocusIfNeeded()
    }

    func resumePreviewIfNeeded() {
        guard previewController == nil,
              previewTask == nil,
              presentedViewController == nil,
              isViewLoaded,
              view.window != nil,
              !items.isEmpty
        else { return }
        let targetIndex = min(focusedIndex, items.count - 1)
        schedulePreview(for: items[targetIndex])
    }

    func enterFlow(at index: Int) {
        guard items.indices.contains(index) else { return }
        isPresentingFeedFlow = true
        focusedIndex = index
        sequenceProvider.setCurrentIndex(index)
        lastPlayedItemIdentity = items[index].identityKey
        let startTimeOverride = previewStartTimeForFlowEntry(at: index)
        suspendPreview(cancelWarmups: false)
        let player = VideoPlayerViewController(playInfo: items[index].playInfo,
                                               playMode: .feedFlow,
                                               playContextCache: playContextCache,
                                               mediaWarmupManager: mediaWarmupManager,
                                               startTimeOverride: startTimeOverride)
        player.sequenceProvider = sequenceProvider
        player.onPlayInfoChanged = { [weak self] info in
            MainActor.callSafely {
                self?.updateSelectionFromPlayInfo(info)
            }
        }
        player.onDismissWithPlayInfo = { [weak self] info in
            MainActor.callSafely {
                self?.applyReturnedPlaybackSelection(info)
            }
        }
        present(player, animated: true)
    }
}

extension FeedFlowBrowserViewController: UICollectionViewDataSource {
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        items.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeue(FeedFlowListCell.self, for: indexPath)
        cell.configure(with: items[indexPath.item], isCurrent: indexPath.item == focusedIndex)
        return cell
    }

    func indexPathForPreferredFocusedView(in collectionView: UICollectionView) -> IndexPath? {
        guard let targetIndex = resolvedSelectionIndex() else { return nil }
        return IndexPath(item: targetIndex, section: 0)
    }
}

extension FeedFlowBrowserViewController: UICollectionViewDelegate {
    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        enterFlow(at: indexPath.item)
    }

    func collectionView(_ collectionView: UICollectionView,
                        didUpdateFocusIn context: UICollectionViewFocusUpdateContext,
                        with coordinator: UIFocusAnimationCoordinator)
    {
        guard let nextIndexPath = context.nextFocusedIndexPath,
              items.indices.contains(nextIndexPath.item)
        else { return }
        focusedIndex = nextIndexPath.item
        collectionView.selectItem(at: nextIndexPath, animated: true, scrollPosition: .centeredVertically)
        sequenceProvider.setCurrentIndex(focusedIndex)
        schedulePreview(for: items[focusedIndex])
        refreshVisibleListCells()
        if items.count - focusedIndex - 1 < dataSource.trailingPrefetchTargetCount {
            Task {
                await loadMoreItemsIfNeeded(targetCount: dataSource.trailingPrefetchTargetCount,
                                            maxSourcePages: dataSource.trailingMaxSourcePages)
            }
        }
    }

    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        guard indexPath.item >= items.count - 4 else { return }
        Task {
            await loadMoreItemsIfNeeded(targetCount: dataSource.trailingPrefetchTargetCount,
                                        maxSourcePages: dataSource.trailingMaxSourcePages)
        }
    }
}
