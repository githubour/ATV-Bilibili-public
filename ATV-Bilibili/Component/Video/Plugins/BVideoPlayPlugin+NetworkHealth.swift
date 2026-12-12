//
//  BVideoPlayPlugin+NetworkHealth.swift
//  ATV-Bilibili
//
//  运行时网络诊断: access log 周期采样、卡顿判定、备选 CDN 测速与换源。
//  只依据真实卡顿换源, 不用 observed/indicated 比特率比（indicated 常是峰值）。
//
//  从 BVideoPlayPlugin.swift 按职责拆出, 逻辑不变。
//

import AVKit
import Foundation

extension BVideoPlayPlugin {
    func startNetworkLogging() {
        guard networkLogTimer == nil else { return }
        networkLogTimer = Timer.scheduledTimer(withTimeInterval: networkLogInterval, repeats: true) { [weak self] _ in
            self?.logNetworkStatus()
        }
    }

    // MARK: - 起播诊断心跳

    func startDiagHeartbeat() {
        guard diagHeartbeatTimer == nil else { return }
        diagHeartbeatTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            let player = playerVC?.player
            let buffered = player?.currentItem.map { self.bufferedSeconds(of: $0) } ?? -1
            let mem = Self.memorySnapshot()
            Logger.info("[diag] t footprint=\(String(format: "%.0f", mem.footprint))MB internal=\(String(format: "%.0f", mem.internalMB))MB external=\(String(format: "%.0f", mem.externalMB))MB tcs=\(player?.timeControlStatus.rawValue ?? -1) buffered=\(String(format: "%.1f", buffered))s")
        }
    }

    /// 进程内存快照：footprint 是 jetsam 判定依据；internal（malloc/堆）与 external（IOSurface/映射）
    /// 分开看，能区分「我们代码在堆上疯长」与「AVFoundation 的像素缓冲/缩略图在外部内存里堆积」。
    static func memorySnapshot() -> (footprint: Double, internalMB: Double, externalMB: Double) {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return (-1, -1, -1) }
        return (Double(info.phys_footprint) / 1_048_576,
                Double(info.internal) / 1_048_576,
                Double(info.external) / 1_048_576)
    }

    func stopDiagHeartbeat() {
        diagHeartbeatTimer?.invalidate()
        diagHeartbeatTimer = nil
    }

    /// 当前进程物理内存占用（MB）。区分 jetsam 内存杀与主线程卡死。
    static func footprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return -1 }
        return Double(info.phys_footprint) / 1_048_576
    }

    func stopNetworkLogging() {
        networkLogTimer?.invalidate()
        networkLogTimer = nil
    }

    func logNetworkStatus() {
        guard let player = playerVC?.player,
              let item = player.currentItem,
              let event = item.accessLog()?.events.last
        else {
            // 起播尚无 access log 时 checkStallHealth 不会执行，这里的等待看门狗
            // 同样需要覆盖，否则首帧卡死时 60s 回退永远不触发。
            noteAcceleratedWaiting(isWaiting: playerVC?.player?.timeControlStatus == .waitingToPlayAtSpecifiedRate)
            return
        }
        // event.uri 是内部 variant playlist 的地址（我们用的是自定义 atv://dash/N scheme），
        // 解析出来的 host 恒为 "dash"，跟实际连的 CDN 无关；真实 host 记录在 playerDelegate 里。
        let host = playerDelegate?.currentSegmentHost ?? "-"
        let observedBps = event.observedBitrate
        let indicatedBps = event.indicatedBitrate
        let effectiveIndicated = effectiveIndicatedBitrate(from: indicatedBps)
        let observed = String(format: "%.1f", observedBps / 1_000_000)
        let indicated = String(format: "%.1f", indicatedBps / 1_000_000)
        let effective = String(format: "%.1f", effectiveIndicated / 1_000_000)
        let stalls = event.numberOfStalls
        let dropped = event.numberOfDroppedVideoFrames
        let tcs = player.timeControlStatus
        let waiting = player.reasonForWaitingToPlay?.rawValue ?? "-"
        let keepUp = item.isPlaybackLikelyToKeepUp
        let buffered = bufferedSeconds(of: item)
        let stallDelta = stalls - lastStalls
        Logger.info("playback host \(host) observed \(observed)Mbps indicated \(indicated)Mbps effective \(effective)Mbps stalls \(stalls)(+\(stallDelta)) dropped \(dropped)(+\(dropped - lastDroppedFrames)) serverChanges \(event.numberOfServerAddressChanges) tcs \(tcs.rawValue) wait \(waiting) keepUp \(keepUp) buffered \(String(format: "%.1f", buffered))s")
        lastStalls = stalls
        lastDroppedFrames = dropped

        checkStallHealth(stallDelta: stallDelta, buffered: buffered, currentHost: host)
    }

    /// 用户明确暂停（.paused）。卡缓冲/断网时是 .waitingToPlayAtSpecifiedRate，仍应做健康检测。
    var isUserPaused: Bool {
        playerVC?.player?.timeControlStatus == .paused
    }

    var isWaitingToPlay: Bool {
        playerVC?.player?.timeControlStatus == .waitingToPlayAtSpecifiedRate
    }

    /// access log 的 indicated 在起播/loading 时常为 0 或负值；日志里的 effective 用流声明平均带宽兜底。
    func effectiveIndicatedBitrate(from accessLogIndicated: Double) -> Double {
        if accessLogIndicated > 0 { return accessLogIndicated }
        guard let declared = playerDelegate?.primaryVideoBandwidth, declared > 0 else { return 0 }
        return Double(declared)
    }

    func bufferedSeconds(of item: AVPlayerItem) -> Double {
        guard let range = item.loadedTimeRanges.first?.timeRangeValue else { return 0 }
        let end = range.start.seconds + range.duration.seconds
        let current = item.currentTime().seconds
        guard end.isFinite, current.isFinite else { return 0 }
        return max(0, end - current)
    }

    /// 只根据真实卡顿触发换源：正在 waiting，或本周期新增了 stall。
    /// 播放流畅时仅 observed < indicated 不触发——indicated 常是峰值，低一些完全正常。
    func checkStallHealth(stallDelta: Int, buffered: Double, currentHost: String) {
        // 每个采样周期都刷新加速等待计时：健康/早退分支也必须清零，
        // 否则旧的等待起点会跨过一段健康播放，导致下一次短卡顿被误判为“已等 60s”。
        if transportMode == .accelerated {
            noteAcceleratedWaiting(isWaiting: isWaitingToPlay && !isUserPaused)
        }
        guard !isUserPaused else {
            stallUnhealthyStreak = 0
            return
        }
        // 卡顿事件必须在看门狗判断之前累计：这类卡顿每轮 seek 自救都能恢复，
        // 连续采样计数会被反复清零，只有跨轮次的事件计数才能识别「反复卡」。
        if stallDelta > 0 {
            noteStallEvent()
        }
        guard !isEvaluatingHostSwitch else {
            stallUnhealthyStreak = 0
            return
        }
        if let lastSwitch = lastHostSwitchAt, Date().timeIntervalSince(lastSwitch) < hostSwitchCooldown {
            return
        }
        // 等待态的本地自救由 stallRecoveryWatchdog 接管，避免换 CDN 与重 seek 两条恢复链路
        // 同时重建播放器（autoPlayWhenReady 等共享状态会互相踩）。
        // 但不能因此丢掉「反复卡顿」的信号：把网络恢复挂起，等恢复播放后再评估。
        if stallRecoveryWatchdog != nil {
            if shouldTriggerNetworkRecovery() {
                pendingNetworkRecovery = true
            }
            return
        }
        // 起播阶段的等待由 startupWatchdog（20s → 换编码）负责，这里只处理"播过之后"的卡顿，
        // 否则正常起播慢几秒就会被误判成 CDN 有问题而白换一次源
        guard hasStartedPlayback else {
            stallUnhealthyStreak = 0
            return
        }

        let unhealthy = isWaitingToPlay || stallDelta > 0
        if unhealthy {
            stallUnhealthyStreak += 1
        } else {
            stallUnhealthyStreak = 0
            return
        }
        guard stallUnhealthyStreak >= stallTriggerCount else { return }
        stallUnhealthyStreak = 0

        // 加速模式已在下载器内做 CDN 调度、竞速和隔离，不再重复起播测速/换 host；
        // 只有整体不可恢复时才走有限的播放器级直连恢复，避免两层同时竞争控制权。
        // 因此普通 waiting/stall 一律交由下载器：长时无进展由单调时钟看门狗兜底。
        if transportMode == .accelerated {
            return
        }

        // 换源判据用 HLS 声明的峰值带宽：DASH 的平均码率低估了分片峰值，
        // 只按平均值判断会把「勉强够平均、但一遇高峰就掉缓冲」的节点当成可用。
        let declaredAverage = playerDelegate?.primaryVideoBandwidth ?? 0
        let requiredMbps = Double(BilibiliVideoResourceLoaderDelegate.peakBandwidth(forAverage: declaredAverage)) / 1_000_000
        Logger.info("[cdn] 检测到卡顿 (waiting=\(isWaitingToPlay), stallDelta=\(stallDelta), buffered \(String(format: "%.1f", buffered))s)，重新测速")
        Task { @MainActor [weak self] in
            _ = await self?.evaluateHostSwitch(currentHost: currentHost, requiredMbps: requiredMbps)
        }
    }

    /// 记录一次真实卡顿。窗口外的旧事件自然作废，避免把几小时前的卡顿算进本轮。
    func noteStallEvent() {
        let now = Date()
        if let start = stallEventWindowStart, now.timeIntervalSince(start) <= stallEventWindow {
            stallEventCount += 1
        } else {
            stallEventWindowStart = now
            stallEventCount = 1
        }
        Logger.info("[cdn] 卡顿事件 \(stallEventCount)/\(stallEventTriggerCount)（\(Int(stallEventWindow))s 窗口内）")
    }

    func shouldTriggerNetworkRecovery() -> Bool {
        stallEventCount >= stallEventTriggerCount
    }

    /// 反复卡顿（每次都靠 seek 自救恢复）后的网络恢复：
    /// 先按峰值带宽找更快 CDN；没有更快的节点时降一档画质——吞吐撑不住时，
    /// 换编码/反复 seek 都救不了，只有降码率或换到更快的节点。
    @MainActor
    func recoverFromRepeatedStalls(force: Bool = false) async {
        guard !isRebuildingPlayer, !isUserPaused, !isEvaluatingHostSwitch else { return }
        guard force || shouldTriggerNetworkRecovery() else { return }
        let currentHost = playerDelegate?.currentSegmentHost ?? "-"
        let declaredAverage = playerDelegate?.primaryVideoBandwidth ?? 0
        let peak = BilibiliVideoResourceLoaderDelegate.peakBandwidth(forAverage: declaredAverage)
        let requiredMbps = Double(peak) / 1_000_000
        Logger.info("[cdn] 反复卡顿 \(stallEventCount) 次，开始恢复评估（当前 \(currentHost)，流峰值 \(String(format: "%.1f", requiredMbps))Mbps）")
        let outcome = await evaluateHostSwitch(currentHost: currentHost, requiredMbps: requiredMbps)
        switch outcome {
        case .switched:
            break
        case .currentSufficient:
            // 普通路径信任测速结果；强制路径（看门狗两次 seek 都没救回来）说明
            // 整体测速正常也不代表实际分片可用，仍降一档换一批分片试试。
            if force, !isUserPaused {
                await autoDowngradeQuality(reason: "seek 自救无效且缓冲耗尽")
            }
        case .noFasterHost, .unavailable:
            // 当前节点撑不住、也没有更快节点：换编码/反复 seek 都救不了，降一档码率
            if !isUserPaused {
                await autoDowngradeQuality(reason: "反复卡顿且没有更快的 CDN")
            }
        }
        stallEventCount = 0
        stallEventWindowStart = nil
        pendingNetworkRecovery = false
    }

    /// 自动降一档画质。只在「反复卡顿 + 没有更快 CDN」时调用；
    /// 用户手动锁过画质或设置里关了自动降档时不执行。
    @MainActor
    func autoDowngradeQuality(reason: String) async {
        guard Settings.autoQualityDowngrade else {
            Logger.info("[quality] 自动降画质已关闭，保持当前画质")
            return
        }
        guard !didUserSelectQuality else {
            Logger.info("[quality] 用户已手动选过画质，不自动降档")
            return
        }
        guard autoDowngradeCount < maxAutoDowngrades else {
            Logger.info("[quality] 自动降画质次数已达上限 \(maxAutoDowngrades)，保持当前画质")
            return
        }
        if let last = lastAutoDowngradeAt, Date().timeIntervalSince(last) < autoDowngradeCooldown {
            Logger.info("[quality] 自动降画质冷静期内，跳过")
            return
        }
        guard !isRebuildingPlayer, !isUserPaused else { return }
        guard let current = effectiveStream() else { return }
        guard let target = BVideoStreamSelection.nextLowerStream(after: current,
                                                               in: playData.videoPlayURLInfo.dash.video)
        else {
            Logger.info("[quality] 画质 \(current.id) 已是最低档，无法自动降档")
            return
        }
        autoDowngradeCount += 1
        lastAutoDowngradeAt = Date()
        Logger.info("[quality] \(reason)：自动降画质 \(current.id)(\(current.codecs)) -> \(target.stream.id)(\(target.stream.codecs)) \(String(format: "%.1f", Double(target.stream.bandwidth) / 1_000_000))Mbps")
        let ok = await switchQuality(to: target.stream.id, streamIndex: target.index)
        if !ok {
            Logger.warn("[quality] 自动降画质失败")
        }
    }

    @MainActor
    @discardableResult
    func evaluateHostSwitch(currentHost: String, requiredMbps: Double) async -> HostSwitchOutcome {
        guard !isEvaluatingHostSwitch else { return .unavailable }
        guard !isUserPaused else { return .unavailable }
        let candidates = playerDelegate?.cdnCandidates ?? []
        guard candidates.count > 1 else {
            Logger.info("[cdn] 没有其他候选 CDN，跳过换源")
            return .unavailable
        }
        isEvaluatingHostSwitch = true
        defer { isEvaluatingHostSwitch = false }

        Logger.info("[cdn] \(currentHost) 因卡顿重新测速 \(candidates.count) 个候选")
        let results = await CDNDiagnostics.probeAll(urls: candidates)
        // 测速是异步的，期间用户可能已手动暂停；换源会重建 AVPlayer，必须取消
        guard !isUserPaused else {
            Logger.info("[cdn] 用户已暂停，取消 host 切换")
            return .unavailable
        }
        let ranked = results.filter { $0.mbps != nil }.sorted { ($0.mbps ?? -1) > ($1.mbps ?? -1) }
        guard !ranked.isEmpty else {
            Logger.info("[cdn] 候选测速全部失败，保持 \(currentHost)")
            return .unavailable
        }

        let currentMbps = ranked.first(where: { $0.host == currentHost })?.mbps
        // 当前节点实测已够流峰值：不换也不降。反复卡顿可能只是短时抖动，
        // 换源/降档都要丢已缓冲内容，反而更糟。
        if let currentMbps, requiredMbps > 0, currentMbps >= requiredMbps {
            Logger.info("[cdn] 当前 \(currentHost) 实测 \(String(format: "%.1f", currentMbps))Mbps，已够流峰值 \(String(format: "%.1f", requiredMbps))Mbps，保持")
            return .currentSufficient
        }

        // 优先更快的非当前节点；若短测速仍显示当前最快，则取第二名做强制尝试
        let alternate = ranked.first(where: { $0.host != currentHost })
        guard let target = alternate, let targetMbps = target.mbps else {
            Logger.info("[cdn] 没有其他可用候选，保持 \(currentHost)")
            return currentMbps == nil ? .unavailable : .noFasterHost
        }
        if requiredMbps > 0, targetMbps < requiredMbps * 0.5 {
            Logger.info("[cdn] 备选 \(target.host) (\(String(format: "%.1f", targetMbps))Mbps) 远低于流峰值码率，放弃切换")
            return .noFasterHost
        }

        let reason: String
        if let currentMbps {
            // 只有备选「明显更快」才切。旧实现里 target >= current*0.7 就走「强制尝试」，
            // 在带噪声的测速下几乎必然成立 —— 于是每次卡顿都换一个 host，而每次换源都要
            // 重建 AVPlayer + seek、丢掉已缓冲的几秒，反而制造出周期性卡顿。
            guard targetMbps >= currentMbps * switchSpeedMargin else {
                Logger.info("[cdn] 备选 \(target.host) (\(String(format: "%.1f", targetMbps))Mbps) 未明显快于当前 \(currentHost) (\(String(format: "%.1f", currentMbps))Mbps)，保持")
                return .noFasterHost
            }
            reason = "测速明显更快 (\(String(format: "%.1f", currentMbps))→\(String(format: "%.1f", targetMbps))Mbps)"
        } else {
            // 当前节点自身测速失败：无法比较，只能按「当前不可用」处理
            reason = "当前节点测速失败"
        }

        lastHostSwitchAt = Date()
        Logger.info("[cdn] 切换 host: \(currentHost) -> \(target.host) (实测\(String(format: "%.1f", targetMbps))Mbps, \(reason))")
        let switched = await switchHost(to: target.host)
        return switched ? .switched : .unavailable
    }

    @MainActor
    func switchHost(to host: String) async -> Bool {
        guard !isRebuildingPlayer else {
            Logger.info("[cdn] 已有播放器重建在进行，跳过换 host")
            return false
        }
        isRebuildingPlayer = true
        defer { isRebuildingPlayer = false }
        guard let player = playerVC?.player else { return false }
        // 必须在换源前记下播放意图：新 AVPlayer 默认就是 .paused，换源后再读 isUserPaused 会误判成用户暂停
        let shouldResume = !isUserPaused
        guard shouldResume else {
            Logger.info("[cdn] 用户已暂停，取消 host 切换")
            return false
        }
        let currentTime = player.currentTime().seconds
        guard currentTime > 0 else { return false }
        currentPlaybackTime = currentTime
        // 换源路径下面会按 currentPlaybackTime 恢复，禁止 readyToPlay 再回断点
        hasAppliedStartPosition = true

        // 关掉 readyToPlay 自动 play，改由下面按 shouldResume 显式 play；异步恢复默认，避开尚未送达的 status KVO
        let commonVC = playerVC?.parent as? CommonPlayerViewController
        commonVC?.autoPlayWhenReady = false
        defer {
            // 延后到下一个 main actor 周期再恢复默认值，避开 playmedia 期间尚未送达的 status KVO
            Task { @MainActor [weak commonVC] in
                commonVC?.autoPlayWhenReady = true
            }
        }

        do {
            let generation = beginLoadGeneration()
            try await playmedia(urlInfo: playData.videoPlayURLInfo,
                                playerInfo: playData.playerInfo,
                                generation: generation,
                                maxQuality: lastMaxQuality,
                                streamIndex: lastStreamIndex,
                                preferredHost: host,
                                isQualitySwitch: true)
            if let newPlayer = playerVC?.player {
                await newPlayer.seek(to: CMTime(seconds: currentPlaybackTime, preferredTimescale: 1), toleranceBefore: .zero, toleranceAfter: .zero)
                if shouldResume {
                    newPlayer.play()
                } else {
                    newPlayer.pause()
                }
            }
            // 换源成功 = 新的 CDN 连接与缓冲，旧的卡顿事件不再代表当前节点
            stallEventCount = 0
            stallEventWindowStart = nil
            pendingNetworkRecovery = false
            return true
        } catch {
            Logger.warn("[cdn] 切换 host 失败: \(error)")
            return false
        }
    }
}
