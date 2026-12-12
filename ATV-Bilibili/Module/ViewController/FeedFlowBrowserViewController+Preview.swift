//
//  FeedFlowBrowserViewController+Preview.swift
//  ATV-Bilibili
//
//  从 FeedFlowBrowserViewController 拆出：预览播放器生命周期、占位图与预热编排（F8，零行为变化）。
//

import Kingfisher
import SnapKit
import UIKit

extension FeedFlowBrowserViewController {
    private func restorePreviewPlaceholder(animated: Bool) {
        let animations = {
            self.previewPlaceholderView.alpha = 1
            self.previewController?.view.alpha = 0
        }
        if animated {
            UIView.animate(withDuration: 0.2, delay: 0, options: .curveEaseInOut, animations: animations)
        } else {
            animations()
        }
    }

    private func revealPreviewPlaybackStarted(controller: VideoPlayerViewController) {
        previewLoadingView.stopAnimating()
        UIView.animate(withDuration: 0.3, delay: 0, options: .curveEaseInOut) {
            controller.view.alpha = 1
            self.previewPlaceholderView.alpha = 0
        }
    }

    func schedulePreview(for item: FeedFlowItem) {
        previewTask?.cancel()
        playbackWarmupTask?.cancel()
        Task { [mediaWarmupManager] in
            await mediaWarmupManager.cancelAll()
        }
        removePreviewController()
        restorePreviewPlaceholder(animated: false)
        updatePreviewTexts(with: item)
        previewLoadingView.startAnimating()
        emptyStateLabel.isHidden = true
        previewTask = Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(nanoseconds: preloadDelayNs)
            guard !Task.isCancelled else { return }
            await playContextCache.preload(playInfo: item.playInfo, mode: .preview)
            let neighboringItems = self.neighborPlayInfos(around: self.focusedIndex)
            for neighbor in neighboringItems {
                await playContextCache.preload(playInfo: neighbor, mode: .preview)
            }
            await playContextCache.trim(keeping: neighboringItems)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard !Task.isCancelled,
                      self.presentedViewController == nil,
                      self.isViewLoaded,
                      self.view.window != nil
                else { return }
                guard self.items.indices.contains(self.focusedIndex),
                      self.items[self.focusedIndex] == item
                else { return }
                self.installPreviewController(for: item)
            }
        }
    }

    private func installPreviewController(for item: FeedFlowItem) {
        removePreviewController()
        let controller = VideoPlayerViewController(playInfo: item.playInfo,
                                                   playMode: .preview,
                                                   playContextCache: playContextCache,
                                                   previewMuted: false)
        controller.onLoadFailure = { [weak self, weak controller] _ in
            guard let self, let controller, self.previewController === controller else { return }
            self.previewLoadingView.stopAnimating()
            self.previewHintLabel.text = "预览加载失败，按确认键可直接进入播放"
            self.restorePreviewPlaceholder(animated: false)
        }
        controller.onPlaybackStarted = { [weak self, weak controller] in
            guard let self, let controller, self.previewController === controller else { return }
            self.revealPreviewPlaybackStarted(controller: controller)
            self.playbackWarmupTask?.cancel()
            self.playbackWarmupTask = Task { [weak self] in
                await self?.warmupPlaybackMedia(for: item)
            }
        }
        addChild(controller)
        controller.view.alpha = 0
        previewHostView.addSubview(controller.view)
        controller.view.snp.makeConstraints { make in
            make.edges.equalToSuperview()
        }
        controller.didMove(toParent: self)
        controller.view.isUserInteractionEnabled = false
        previewController = controller
    }

    private func removePreviewController() {
        previewController?.onPlaybackStarted = nil
        previewController?.onLoadFailure = nil
        previewController?.stopPlayback()
        previewController?.willMove(toParent: nil)
        previewController?.view.removeFromSuperview()
        previewController?.removeFromParent()
        previewController = nil
    }

    func suspendPreview(cancelWarmups: Bool = true) {
        previewTask?.cancel()
        previewTask = nil
        previewLoadingView.stopAnimating()
        removePreviewController()
        restorePreviewPlaceholder(animated: false)
        if cancelWarmups {
            playbackWarmupTask?.cancel()
            playbackWarmupTask = nil
            Task { [mediaWarmupManager] in
                await mediaWarmupManager.cancelAll()
            }
        }
    }

    private func updatePreviewTexts(with item: FeedFlowItem) {
        previewTitleLabel.text = item.title
        previewMetaLabel.text = item.metaText
        previewHintLabel.text = item.reasonText?.isEmpty == false
            ? "\(item.reasonText ?? "") · \(dataSource.defaultPreviewHintText)"
            : dataSource.defaultPreviewHintText
        if let coverURL = item.coverURL {
            UIView.transition(with: previewPlaceholderView, duration: 0.25, options: .transitionCrossDissolve) {
                self.previewPlaceholderView.kf.setImage(with: coverURL, options: .cover(width: 1920, height: 1080))
            }
        } else {
            UIView.transition(with: previewPlaceholderView, duration: 0.25, options: .transitionCrossDissolve) {
                self.previewPlaceholderView.image = nil
            }
        }
    }

    private func neighborPlayInfos(around index: Int) -> [PlayInfo] {
        let lower = max(0, index - 1)
        let upper = min(items.count - 1, index + 1)
        guard !items.isEmpty, lower <= upper else { return [] }
        return Array(items[lower...upper]).map(\.playInfo)
    }

    private func prioritizedPlaybackWarmupInfos(for item: FeedFlowItem) -> [PlayInfo] {
        guard let index = items.firstIndex(of: item) else { return [item.playInfo] }
        var warmupInfos = [PlayInfo]()
        warmupInfos.append(items[index].playInfo)
        if items.indices.contains(index + 1) {
            warmupInfos.append(items[index + 1].playInfo)
        }
        if items.indices.contains(index - 1) {
            warmupInfos.append(items[index - 1].playInfo)
        }
        return warmupInfos.uniqued()
    }

    private func warmupPlaybackMedia(for item: FeedFlowItem) async {
        let warmupInfos = prioritizedPlaybackWarmupInfos(for: item)
        await playContextCache.trim(keeping: warmupInfos)
        for info in warmupInfos {
            guard !Task.isCancelled else { return }
            await playContextCache.preload(playInfo: info, mode: .regular)
            guard !Task.isCancelled else { return }
            await mediaWarmupManager.preload(playInfo: info)
        }
    }

    func previewStartTimeForFlowEntry(at index: Int) -> Int? {
        guard let previewController,
              items.indices.contains(index),
              FeedFlowItem.identityKey(for: previewController.currentPlayInfo) == items[index].identityKey
        else {
            return nil
        }
        return previewController.currentPlaybackTimeInSeconds()
    }
}
