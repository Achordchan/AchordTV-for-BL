//
//  LiveAreaRoomListViewController.swift
//  BilibiliLive
//
//  直播页里一个父分区的直播间列表：列表上方一行筛选标签，可选子分区（默认全部）和排序（人气 / 最新开播），
//  可一直往下翻页。子分区来自 `LiveAreaStore` 的分区树，树还没拿到时只显示排序。
//

import UIKit

final class LiveAreaRoomListViewController: StandardVideoCollectionViewController<AreaLiveRoom> {
    /// 筛选条件：子分区 id（0 为全部）+ 排序
    private struct Filter: Equatable {
        var subAreaID = 0
        var sort = LiveRoomSort.online
    }

    let parentAreaID: Int

    private var filter = Filter()
    /// 下一次翻页要请求的页码（自己维护，不依赖基类页码，同一条件刷新失败时可以原样恢复）
    private var nextPage = 1
    private var hasMore: Bool?
    /// 最近一次第一页成功时用的筛选条件
    private var loadedFilter: Filter?
    /// 筛选变化时加一；请求返回时代数变了说明结果已过期，丢弃
    private var generation = 0
    /// 第一页成功返回之前不翻页
    private var awaitingFirstPage = true
    private var pendingReload = false
    private weak var filterHeader: FilterChipHeaderView?

    init(parentAreaID: Int) {
        self.parentAreaID = parentAreaID
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private var subAreas: [LiveSubArea] {
        LiveAreaStore.shared.subAreas(of: parentAreaID)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        NotificationCenter.default.addObserver(self, selector: #selector(areasDidUpdate),
                                               name: LiveAreaStore.didUpdateNotification, object: nil)
    }

    override func setupCollectionView() {
        super.setupCollectionView()
        // 返回条数不足时按条数推断到底，与改版前一致
        collectionVC.pageSize = 10
        reloadInterval = 15 * 60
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

    override func reallyReloadData() async {
        // 筛选变化时可能正在加载，等这次结束后按最新条件再加载一次
        if reloading {
            pendingReload = true
            return
        }
        repeat {
            pendingReload = false
            await super.reallyReloadData()
        } while pendingReload
    }

    override func request(page: Int) async throws -> [AreaLiveRoom] {
        let isFirstPage = page == 1
        // 先记下刷新前的翻页状态并作废在途翻页，再做任何等待：
        // 否则等分区树期间，旧的翻页请求仍能通过代数检查推进页码
        let previousNextPage = nextPage
        let previousHasMore = hasMore
        let previousAwaiting = awaitingFirstPage
        if isFirstPage {
            generation += 1
            awaitingFirstPage = true
        } else if awaitingFirstPage {
            // 基类翻页用 try?：抛出后既不追加也不推进页码
            throw CancellationError()
        }
        let currentGeneration = generation
        if isFirstPage {
            // 分区树本次启动还没拿到时先拿一次，好列出子分区
            await LiveAreaStore.shared.load()
            // 等待期间改了筛选：这次作废，由合并的重载按新条件再加载
            guard currentGeneration == generation else { throw CancellationError() }
            dropMissingSubArea()
            filterHeader?.update(chips: filterChips())
        }
        let currentFilter = filter
        let targetPage = isFirstPage ? 1 : nextPage
        do {
            let res = try await WebRequest.requestAreaLiveRoom(parentAreaID: parentAreaID,
                                                               areaID: currentFilter.subAreaID,
                                                               sort: currentFilter.sort,
                                                               page: targetPage)
            guard currentGeneration == generation else { throw CancellationError() }
            nextPage = targetPage + 1
            hasMore = Self.hasMore(after: res, page: targetPage)
            if isFirstPage {
                awaitingFirstPage = false
                loadedFilter = currentFilter
            }
            return res.list
        } catch {
            guard currentGeneration == generation else { throw CancellationError() }
            // 同一条件刷新失败：旧列表还在，恢复刷新前的翻页状态，之后可以接着往下翻
            if isFirstPage, loadedFilter == currentFilter {
                nextPage = previousNextPage
                hasMore = previousHasMore
                awaitingFirstPage = previousAwaiting
            }
            throw error
        }
    }

    override func hasMoreAfterRequest() -> Bool? {
        hasMore
    }

    override func goDetail(with record: AreaLiveRoom) {
        let playerVC = LivePlayerViewController()
        playerVC.room = record.toLiveRoom()
        present(playerVC, animated: true, completion: nil)
    }

    /// 空页一定到底（否则 `appendData` 会立刻再拉下一页）；接口给了 has_more 就用它，
    /// 否则按总数推断，都没有时交给列表按条数推断
    private static func hasMore(after res: AreaLiveRoomPage, page: Int) -> Bool? {
        if res.list.isEmpty { return false }
        if let hasMore = res.hasMore { return hasMore }
        if let count = res.count { return page * WebRequest.areaLiveRoomPageSize < count }
        return nil
    }

    // MARK: - 筛选

    /// 分区树更新（可能由别的分区页拉到）：补上或更新子分区标签；当前子分区没了就退回全部并重新加载
    @objc private func areasDidUpdate() {
        guard filter.subAreaID != 0, !subAreas.contains(where: { $0.id == filter.subAreaID }) else {
            filterHeader?.update(chips: filterChips())
            return
        }
        var newFilter = filter
        newFilter.subAreaID = 0
        apply(filter: newFilter)
    }

    /// 刷新后的分区树里没有当前子分区了：退回全部，并清掉旧子分区的列表
    private func dropMissingSubArea() {
        guard filter.subAreaID != 0, LiveAreaStore.shared.isFresh,
              !subAreas.contains(where: { $0.id == filter.subAreaID })
        else { return }
        filter.subAreaID = 0
        collectionVC.displayDatas = []
    }

    private func filterChips() -> [FilterChipHeaderView.Chip] {
        var chips: [FilterChipHeaderView.Chip] = [
            .init(kind: .order, title: filter.sort.name, isActive: filter.sort != Filter().sort),
        ]
        let subAreas = self.subAreas
        if !subAreas.isEmpty {
            let current = subAreas.first { $0.id == filter.subAreaID }
            chips.append(.init(kind: .filter(field: "area"), title: current?.name ?? "分区", isActive: current != nil))
        }
        if filter != Filter() {
            chips.append(.init(kind: .reset, title: "重置", isActive: false))
        }
        return chips
    }

    private func handle(chip: FilterChipHeaderView.Chip) {
        switch chip.kind {
        case .order:
            let options = LiveRoomSort.allCases.map { (value: $0.rawValue, name: $0.name) }
            presentPicker(title: "排序", options: options, current: filter.sort.rawValue) { [weak self] value in
                guard let self, let sort = LiveRoomSort(rawValue: value) else { return }
                var newFilter = self.filter
                newFilter.sort = sort
                self.apply(filter: newFilter)
            }
        case .filter:
            let options = [(value: "0", name: "全部")] + subAreas.map { (value: String($0.id), name: $0.name) }
            presentPicker(title: "分区", options: options, current: String(filter.subAreaID)) { [weak self] value in
                guard let self, let id = Int(value) else { return }
                var newFilter = self.filter
                newFilter.subAreaID = id
                self.apply(filter: newFilter)
            }
        case .reset:
            apply(filter: Filter())
        }
    }

    /// 弹出单选列表，当前项打勾
    private func presentPicker(title: String, options: [(value: String, name: String)], current: String, onPick: @escaping (String) -> Void) {
        let alert = UIAlertController(title: title, message: nil, preferredStyle: .actionSheet)
        for option in options {
            let isCurrent = option.value == current
            alert.addAction(UIAlertAction(title: isCurrent ? "✓ \(option.name)" : option.name, style: .default) { _ in
                guard !isCurrent else { return }
                onPick(option.value)
            })
        }
        alert.addAction(UIAlertAction(title: nil, style: .cancel))
        present(alert, animated: true)
    }

    private func apply(filter newFilter: Filter) {
        guard newFilter != filter else { return }
        filter = newFilter
        generation += 1
        awaitingFirstPage = true
        filterHeader?.update(chips: filterChips())
        // 立即清掉旧条件的结果：加载中或失败时都不会显示、也不会被接上新条件的分页
        collectionVC.displayDatas = []
        reloadData()
    }
}
