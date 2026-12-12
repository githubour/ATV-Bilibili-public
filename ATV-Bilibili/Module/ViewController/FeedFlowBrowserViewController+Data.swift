//
//  FeedFlowBrowserViewController+Data.swift
//  ATV-Bilibili
//
//  从 FeedFlowBrowserViewController 拆出：数据加载 / 刷新 / 翻页与代次守卫（F8，零行为变化）。
//

import UIKit

extension FeedFlowBrowserViewController {
    func reloadData() {
        loadGeneration += 1
        let generation = loadGeneration
        dataLoadTask?.cancel()
        loadMoreTask?.cancel()
        loadMoreTask = nil
        isLoading = false
        lastReloadDate = Date()
        activeReloadToken = dataSource.reloadToken
        dataSource.reset()
        suspendPreview(cancelWarmups: true)
        items = []
        focusedIndex = 0
        lastPlayedItemIdentity = nil
        configureSequenceProvider(with: [])
        listTitleLabel.text = dataSource.title
        listCollectionView.reloadData()
        emptyStateLabel.isHidden = true
        previewHintLabel.text = dataSource.defaultPreviewHintText

        previewHintLabel.text = dataSource.loadingHintText
        previewLoadingView.startAnimating()
        dataLoadTask = Task { [weak self] in
            await self?.refreshFromStart(generation: generation)
        }
    }

    @discardableResult
    func autoReloadIfNeeded() -> Bool {
        guard let reloadInterval = dataSource.autoReloadInterval else { return false }
        guard Date().timeIntervalSince(lastReloadDate) > reloadInterval else { return false }
        reloadData()
        return true
    }

    @MainActor
    func loadMoreItemsIfNeeded(targetCount: Int, maxSourcePages: Int) async {
        guard !isLoading else { return }
        let generation = loadGeneration
        let activeIndex = max(focusedIndex, sequenceProvider.currentIndex)
        guard items.count < targetCount || items.count - activeIndex - 1 < dataSource.trailingPrefetchTargetCount else { return }
        isLoading = true
        defer {
            if generation == loadGeneration {
                isLoading = false
                loadMoreTask = nil
            }
        }

        do {
            let task = Task { [dataSource] in
                try await dataSource.loadMoreItems(targetCount: targetCount, maxSourcePages: maxSourcePages)
            }
            loadMoreTask = task
            let appended = try await task.value
            guard !Task.isCancelled, generation == loadGeneration else { return }
            guard !appended.isEmpty else { return }
            appendLoadedItems(appended)
            await playContextCache.trim(keeping: sequenceProvider.neighborItems(radius: 2))
        } catch {
            guard !Task.isCancelled, generation == loadGeneration else { return }
            previewLoadingView.stopAnimating()
            emptyStateLabel.text = dataSource.loadFailureText
            emptyStateLabel.isHidden = false
            previewHintLabel.text = "\(error)"
        }
    }

    private func configureSequenceProvider(with items: [FeedFlowItem]) {
        sequenceProvider = VideoSequenceProvider(seq: items.map(\.playInfo), kind: dataSource.playbackQueueKind)
        sequenceProvider.onNeedMore = { [weak self] in
            await self?.loadMoreItemsIfNeeded(targetCount: self?.dataSource.trailingPrefetchTargetCount ?? 8,
                                              maxSourcePages: self?.dataSource.trailingMaxSourcePages ?? 3)
        }
    }

    @MainActor
    private func refreshFromStart(generation: Int) async {
        do {
            let refreshedItems = try await dataSource.refreshFromStart(targetCount: dataSource.initialTargetCount,
                                                                       maxSourcePages: dataSource.initialMaxSourcePages)
            guard !Task.isCancelled, generation == loadGeneration else { return }
            if refreshedItems.isEmpty {
                guard items.isEmpty else { return }
                restoreEmptyState()
                return
            }
            applyFreshItems(refreshedItems)
        } catch {
            guard !Task.isCancelled, generation == loadGeneration else { return }
            if items.isEmpty {
                previewLoadingView.stopAnimating()
                emptyStateLabel.text = dataSource.loadFailureText
                emptyStateLabel.isHidden = false
                previewHintLabel.text = "\(error)"
            }
        }
    }

    @MainActor
    private func applyFreshItems(_ refreshedItems: [FeedFlowItem]) {
        items = refreshedItems
        configureSequenceProvider(with: items)
        previewLoadingView.stopAnimating()
        emptyStateLabel.isHidden = true
        listCollectionView.reloadData()
        syncSelectionFromSequenceProvider()
    }

    @MainActor
    private func restoreEmptyState() {
        previewLoadingView.stopAnimating()
        emptyStateLabel.text = dataSource.emptyStateText
        emptyStateLabel.isHidden = false
        previewHintLabel.text = dataSource.emptyHintText
    }

    @MainActor
    private func appendLoadedItems(_ appended: [FeedFlowItem]) {
        guard !appended.isEmpty else { return }
        var seen = Set(items.map(\.identityKey))
        let deduped = appended.filter { seen.insert($0.identityKey).inserted }
        guard !deduped.isEmpty else { return }

        let start = items.count
        items.append(contentsOf: deduped)
        sequenceProvider.append(deduped.map(\.playInfo))
        let indexPaths = (start..<(start + deduped.count)).map { IndexPath(item: $0, section: 0) }
        guard listCollectionView.numberOfItems(inSection: 0) == start else {
            listCollectionView.reloadData()
            return
        }
        listCollectionView.performBatchUpdates {
            listCollectionView.insertItems(at: indexPaths)
        }
    }
}
