//
//  FavoriteViewController.swift
//  BilibiliLive
//
//  Created by whw on 2022/10/18.
//
//  收藏页：分类条依次是自建收藏夹、订阅（他人收藏夹与合集）。
//  收藏夹内容走 x/v3/fav/resource/list，可按最近收藏 / 最多播放 / 最近投稿排序，可在当前收藏夹内搜索；
//  合集走 x/space/fav/season/list，不支持排序和搜索。
//
import Foundation
import UIKit

class FavoriteViewController: CategoryViewController {
    static let titleElementKind = "titleElementKind"

    /// 订阅列表没能全部拉到，页面出现时提示一次
    private var needsIncompleteNotice = false

    override func viewDidLoad() {
        categories = []
        super.viewDidLoad()

        Task {
            // 用户创建的收藏夹
            let favList = try? await WebRequest.requestFavVideosList()
            if let favList {
                categories = favList.map {
                    return CategoryDisplayModel(title: $0.title, contentVC: FavoriteVideoContentViewController(info: $0))
                }
            }

            // 用户收藏的订阅
            do {
                let collected = try await WebRequest.requestFavFolderCollectedList()
                collected.list
                    .filter { $0.mid != 0 }
                    .forEach {
                        let title = $0.isInvalid ? "\($0.title)（已失效）" : $0.title
                        categories.append(CategoryDisplayModel(title: title, contentVC: FavoriteVideoContentViewController(info: $0)))
                    }
                needsIncompleteNotice = !collected.complete
            } catch {
                Logger.warn("[Favorite] collected list failed: \(error)")
                needsIncompleteNotice = true
            }

            initTypeCollectionView()
            showIncompleteNoticeIfNeeded()
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        showIncompleteNoticeIfNeeded()
    }

    private func showIncompleteNoticeIfNeeded() {
        guard needsIncompleteNotice, view.window != nil, presentedViewController == nil else { return }
        needsIncompleteNotice = false
        let alert = UIAlertController(title: "订阅未能全部加载", message: "部分订阅没能获取到，下次启动应用时会重新获取。", preferredStyle: .alert)
        alert.addAction(.init(title: "好", style: .cancel))
        present(alert, animated: true)
    }
}

class FavoriteVideoContentViewController: StandardVideoCollectionViewController<FavData> {
    private static let orders = WebRequest.favResourceOrders

    /// 收藏夹内容的筛选：排序与搜索关键词（空为不搜索）。任一变化都要整表重载
    private struct Filter: Equatable {
        var order = FavoriteVideoContentViewController.orders[0].value
        var keyword = ""
    }

    let info: FavListData

    private var filter = Filter()
    /// 下一次翻页要请求的页码（自己维护，不依赖基类页码，刷新失败时可以原样恢复）
    private var nextPage = 1
    /// 刚完成的请求之后是否还有更多，供 `hasMoreAfterRequest()` 读取
    private var hasMore: Bool?
    /// 合集已加载的条数（含解析失败被跳过的），与 media_count 比较判断是否到底
    private var loadedCount = 0
    /// 最近一次第一页成功时用的筛选
    private var loadedFilter: Filter?
    /// 筛选变化或开始整表重载时加一；请求返回时代数变了说明结果已过期，丢弃
    private var generation = 0
    /// 第一页成功返回之前不翻页
    private var awaitingFirstPage = true
    private var pendingReload = false
    /// 筛选在页面不可见时改变过，出现时需要重新加载
    private var needsReloadOnAppear = false
    private weak var filterHeader: FilterChipHeaderView?

    init(info: FavListData) {
        self.info = info
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func setupCollectionView() {
        super.setupCollectionView()
        collectionVC.pageSize = 20
        // 合集接口不支持排序和搜索，失效的订阅也没有内容可排
        guard info.isFolder, !info.isInvalid else { return }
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
            header.update(chips: self.filterChips())
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if needsReloadOnAppear {
            needsReloadOnAppear = false
            reloadData()
        }
    }

    override func reallyReloadData() async {
        // 筛选变化时可能正在加载，等这次结束后按最新筛选再加载一次
        if reloading {
            pendingReload = true
            return
        }
        repeat {
            pendingReload = false
            await super.reallyReloadData()
        } while pendingReload
    }

    override func request(page: Int) async throws -> [FavData] {
        let isFirstPage = page == 1
        let previousNextPage = nextPage
        let previousHasMore = hasMore
        let previousLoadedCount = loadedCount
        let previousAwaiting = awaitingFirstPage
        if isFirstPage {
            generation += 1
            awaitingFirstPage = true
        } else if awaitingFirstPage {
            // 基类翻页用 try?：抛出后既不追加也不推进页码
            throw CancellationError()
        }
        let currentGeneration = generation
        let currentFilter = filter
        if info.isInvalid {
            nextPage = 1
            hasMore = false
            loadedCount = 0
            loadedFilter = currentFilter
            awaitingFirstPage = false
            return []
        }
        let targetPage = isFirstPage ? 1 : nextPage
        do {
            let items: [FavData]
            let newHasMore: Bool?
            let newLoadedCount: Int
            if info.isFolder {
                let res = try await WebRequest.requestFavResources(mediaId: info.id, page: targetPage, order: currentFilter.order, keyword: currentFilter.keyword)
                guard currentGeneration == generation else { throw CancellationError() }
                items = res.medias
                // has_more 缺失时按接口返回的原始条数判断：解析失败被跳过的条目不能让列表误判到底
                newHasMore = res.hasMore ?? (res.rawCount > 0)
                newLoadedCount = 0
            } else {
                let res = try await WebRequest.requestFavSeason(seasonId: info.id, page: targetPage)
                guard currentGeneration == generation else { throw CancellationError() }
                items = res.medias
                newLoadedCount = (isFirstPage ? 0 : loadedCount) + res.rawCount
                if res.rawCount == 0 {
                    newHasMore = false
                } else if let mediaCount = res.mediaCount {
                    newHasMore = newLoadedCount < mediaCount
                } else {
                    // 不知道总数：按原始条数翻到空页为止，不交给列表按解析成功的条数推断
                    newHasMore = true
                }
            }
            // 以下到返回之间没有 await：基类紧接着读 hasMoreAfterRequest()，不会被别的请求改掉
            nextPage = targetPage + 1
            hasMore = newHasMore
            loadedCount = newLoadedCount
            if isFirstPage {
                awaitingFirstPage = false
                loadedFilter = currentFilter
            }
            return items
        } catch {
            guard currentGeneration == generation else { throw CancellationError() }
            // 同一筛选刷新失败（例如定时刷新）：旧列表还在，恢复刷新前的翻页状态，之后可以接着往下翻
            if isFirstPage, loadedFilter == currentFilter {
                nextPage = previousNextPage
                hasMore = previousHasMore
                loadedCount = previousLoadedCount
                awaitingFirstPage = previousAwaiting
            }
            throw error
        }
    }

    override func hasMoreAfterRequest() -> Bool? {
        hasMore
    }

    override func goDetail(with record: FavData) {
        switch record.type {
        case FavData.audioType:
            // 电视上没有音频播放器（wiliwili 点了不响应，BV、blbl 直接不显示），给出提示
            let alert = UIAlertController(title: "暂不支持音频", message: "这是一条音频收藏，请在手机或电脑上收听。", preferredStyle: .alert)
            alert.addAction(.init(title: "好", style: .cancel))
            present(alert, animated: true)
        case FavData.ugcSeasonType:
            // 视频合集：条目 id 为合集 id，与订阅列表里的合集一样走 x/space/fav/season/list 展示合集内的视频
            let season = FavListData(title: record.title, id: record.id)
            season.type = FavData.ugcSeasonType
            present(FavoriteVideoContentViewController(info: season), animated: true)
        default:
            if let seasonId = record.ogv?.season_id {
                VideoDetailViewController.create(seasonId: seasonId).present(from: self)
            } else {
                let vc = VideoDetailViewController.create(aid: record.id, cid: 0)
                vc.present(from: UIViewController.topMostViewController())
            }
        }
    }

    // MARK: - 排序与搜索

    private func filterChips() -> [FilterChipHeaderView.Chip] {
        let name = Self.orders.first { $0.value == filter.order }?.name ?? Self.orders[0].name
        var chips: [FilterChipHeaderView.Chip] = [.init(kind: .order, title: name, isActive: filter.order != Self.orders[0].value)]
        if filter.keyword.isEmpty {
            chips.append(.init(kind: .search, title: "搜索", isActive: false))
        } else {
            chips.append(.init(kind: .search, title: "搜索：\(filter.keyword)", isActive: true))
            chips.append(.init(kind: .reset, title: "清除搜索", isActive: false))
        }
        return chips
    }

    private func handle(chip: FilterChipHeaderView.Chip) {
        switch chip.kind {
        case .order:
            presentPicker(title: "排序", options: Self.orders, current: filter.order) { [weak self] value in
                guard let self else { return }
                var newFilter = self.filter
                newFilter.order = value
                self.apply(filter: newFilter)
            }
        case .search:
            presentSearchInput()
        case .reset:
            var newFilter = filter
            newFilter.keyword = ""
            apply(filter: newFilter)
        case .filter:
            break
        }
    }

    /// 弹出文本输入；提交空内容等同清除搜索
    private func presentSearchInput() {
        let alert = UIAlertController(title: "搜索收藏夹", message: "在「\(info.title)」内搜索", preferredStyle: .alert)
        let currentKeyword = filter.keyword
        alert.addTextField { textField in
            textField.text = currentKeyword
            textField.placeholder = "关键词"
            textField.returnKeyType = .search
        }
        alert.addAction(UIAlertAction(title: "搜索", style: .default) { [weak self, weak alert] _ in
            guard let self else { return }
            var newFilter = self.filter
            newFilter.keyword = alert?.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            self.apply(filter: newFilter)
        })
        alert.addAction(UIAlertAction(title: nil, style: .cancel))
        present(alert, animated: true)
    }

    /// 筛选变化后：更新标签，立即清空旧列表并按新筛选重新加载；没变化时不重载
    private func apply(filter newFilter: Filter) {
        guard newFilter != filter else { return }
        filter = newFilter
        filterHeader?.update(chips: filterChips())
        generation += 1
        awaitingFirstPage = true
        guard isViewLoaded else { return }
        // 立即清掉旧结果：加载中或失败时都不会显示、也不会被接上新筛选的分页
        collectionVC.displayDatas = []
        if view.window != nil {
            reloadData()
        } else {
            needsReloadOnAppear = true
        }
    }
}
