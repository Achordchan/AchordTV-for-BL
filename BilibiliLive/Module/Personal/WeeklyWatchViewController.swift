//
//  WeeklyWatchViewController.swift
//  BilibiliLive
//
//  Created by yicheng on 2022/11/5.
//

import UIKit

/// 每周必看：默认显示最新一期，列表上方的标签可切换到往期。
/// 本页不翻页（一期的视频一次取完），所以没有「第一页成功前暂停翻页」的处理。
class WeeklyWatchViewController: StandardVideoCollectionViewController<VideoDetail.Info> {
    /// 全部期号，最新一期在前
    private var periods = [WeeklyList]()
    /// 用户选的期号；nil 表示始终显示最新一期（定时刷新时跟着换到新一期）
    private var selectedNumber: Int?
    /// 换期时加一；请求返回时代数变了说明结果已过期，丢弃
    private var generation = 0
    private var pendingReload = false
    private weak var filterHeader: FilterChipHeaderView?

    override func setupCollectionView() {
        super.setupCollectionView()
        collectionVC.showHeader = true
        collectionVC.customHeaderConfig = FeedHeaderConfig(viewType: FilterChipHeaderView.self,
                                                           estimatedHeight: FilterChipHeaderView.height)
        { [weak self] header, _ in
            guard let self else { return }
            self.filterHeader = header
            header.leadingInset = Settings.displayStyle == .large ? 35 : 30
            header.onSelect = { [weak self] chip in
                self?.handle(chip: chip)
            }
            header.update(chips: self.chips())
        }
    }

    override func supportPullToLoad() -> Bool {
        return false
    }

    override func reallyReloadData() async {
        // 换期时可能正在加载，等这次结束后按最新选择再加载一次
        if reloading {
            pendingReload = true
            return
        }
        repeat {
            pendingReload = false
            await super.reallyReloadData()
        } while pendingReload
    }

    override func request(page: Int) async throws -> [VideoDetail.Info] {
        let currentGeneration = generation
        let number = selectedNumber
        var latestPeriods = periods
        // 看最新一期时每次都刷新期号列表，才能跟上新一期；看往期时沿用已有列表
        if number == nil || latestPeriods.isEmpty {
            latestPeriods = try await WebRequest.requestWeeklyWatchList()
            guard currentGeneration == generation else { throw CancellationError() }
        }
        guard let target = number ?? latestPeriods.first?.number else {
            throw NSError(domain: "WeeklyWatch", code: -1, userInfo: [NSLocalizedDescriptionKey: "暂无每周必看"])
        }
        let videos = try await WebRequest.requestWeeklyWatch(wid: target)
        guard currentGeneration == generation else { throw CancellationError() }
        periods = latestPeriods
        filterHeader?.update(chips: chips())
        return videos
    }

    // MARK: - 选期

    private var currentNumber: Int? {
        selectedNumber ?? periods.first?.number
    }

    private func chips() -> [FilterChipHeaderView.Chip] {
        guard let number = currentNumber else {
            return [.init(kind: .order, title: "选择期数", isActive: false)]
        }
        let title: String
        if let period = periods.first(where: { $0.number == number }) {
            title = "第 \(number) 期 · \(period.subject)"
        } else {
            title = "第 \(number) 期"
        }
        var chips: [FilterChipHeaderView.Chip] = [.init(kind: .order, title: title, isActive: selectedNumber != nil)]
        if selectedNumber != nil {
            chips.append(.init(kind: .reset, title: "回到最新一期", isActive: false))
        }
        return chips
    }

    private func handle(chip: FilterChipHeaderView.Chip) {
        switch chip.kind {
        case .order, .filter:
            guard !periods.isEmpty, let number = currentNumber else {
                // 期号列表还没拿到（首次加载失败等），重新加载
                reloadData()
                return
            }
            let options = periods.map { (value: String($0.number), name: "\($0.name)  \($0.subject)") }
            presentPicker(title: "每周必看", options: options, current: String(number)) { [weak self] value in
                guard let self, let picked = Int(value) else { return }
                self.select(number: picked == self.periods.first?.number ? nil : picked)
            }
        case .reset:
            select(number: nil)
        case .search:
            // 本页不显示搜索标签
            break
        }
    }

    private func select(number: Int?) {
        guard number != selectedNumber else { return }
        selectedNumber = number
        generation += 1
        filterHeader?.update(chips: chips())
        // 立即清掉旧一期：加载中或失败时都不会显示成新选的这一期
        collectionVC.displayDatas = []
        reloadData()
    }
}

extension WebRequest {
    static func requestWeeklyWatchList() async throws -> [WeeklyList] {
        struct Resp: Codable {
            let list: [WeeklyList]
        }
        let res: Resp = try await request(url: "https://api.bilibili.com/x/web-interface/popular/series/list")
        return res.list
    }

    static func requestWeeklyWatch(wid: Int) async throws -> [VideoDetail.Info] {
        struct Resp: Codable {
            let list: [VideoDetail.Info]
        }
        let res: Resp = try await request(url: "https://api.bilibili.com/x/web-interface/popular/series/one", parameters: ["number": wid])
        return res.list
    }
}

struct WeeklyList: Codable {
    let number: Int
    let subject: String
    let name: String
}
