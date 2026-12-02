//
//  SearchTypeListViewController.swift
//  BilibiliLive
//
//  搜索结果的分类列表（视频 / 番剧 / 影视 / 直播）：走分类搜索接口 x/web-interface/wbi/search/type，
//  每页 20 条、可一直往下翻；视频可按排序和时长筛选，直播可按人气或最新开播排序。
//

import UIKit

/// 按关键词分页搜索的列表基类。子类提供 `fetch`，有筛选时提供筛选标签。
class SearchTypeListViewController<T: PlayableData>: StandardVideoCollectionViewController<T> {
    /// 当前关键词；改变时清空列表，页面可见就立即重新搜索，不可见则等出现时再搜
    var keyword = "" {
        didSet {
            guard keyword != oldValue else { return }
            restartSearch()
        }
    }

    /// 下一次翻页要请求的页码（自己维护，不依赖基类页码，刷新失败时可以原样恢复）
    private var nextPage = 1
    private var numPages: Int?
    /// 最近一次第一页成功时用的关键词
    private var loadedKeyword: String?
    /// 关键词或筛选变化时加一；请求返回时代数变了说明结果已过期，丢弃
    private var generation = 0
    /// 第一页成功返回之前不翻页
    private var awaitingFirstPage = true
    private var pendingReload = false
    /// 关键词在页面不可见时改变过，出现时需要重新搜索
    private var needsReloadOnAppear = false
    private weak var filterHeader: FilterChipHeaderView?

    /// 子类有筛选时返回 true，列表上方显示筛选标签行
    var showsFilterHeader: Bool { false }

    /// 子类：当前筛选标签
    func filterChips() -> [FilterChipHeaderView.Chip] { [] }

    /// 子类：点了某个筛选标签
    func handle(chip: FilterChipHeaderView.Chip) {}

    /// 子类：请求一页结果
    func fetch(keyword: String, page: Int) async throws -> (items: [T], numPages: Int?) {
        ([], nil)
    }

    override func setupCollectionView() {
        super.setupCollectionView()
        collectionVC.pageSize = 20
        // 搜索结果不需要定时刷新
        reloadInterval = .greatestFiniteMagnitude
        guard showsFilterHeader else { return }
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
        // 搜索词或筛选变化时可能正在加载，等这次结束后按最新条件再加载一次
        if reloading {
            pendingReload = true
            return
        }
        repeat {
            pendingReload = false
            await super.reallyReloadData()
        } while pendingReload
    }

    override func request(page: Int) async throws -> [T] {
        let isFirstPage = page == 1
        let previousNextPage = nextPage
        let previousNumPages = numPages
        let previousAwaiting = awaitingFirstPage
        if isFirstPage {
            generation += 1
            awaitingFirstPage = true
        } else if awaitingFirstPage {
            // 基类翻页用 try?：抛出后既不追加也不推进页码
            throw CancellationError()
        }
        let currentGeneration = generation
        let currentKeyword = keyword
        guard !currentKeyword.isEmpty else {
            nextPage = 1
            numPages = 0
            loadedKeyword = currentKeyword
            awaitingFirstPage = false
            return []
        }
        let targetPage = isFirstPage ? 1 : nextPage
        do {
            let res = try await fetch(keyword: currentKeyword, page: targetPage)
            guard currentGeneration == generation else { throw CancellationError() }
            nextPage = targetPage + 1
            numPages = res.numPages
            if isFirstPage {
                awaitingFirstPage = false
                loadedKeyword = currentKeyword
            }
            return res.items
        } catch {
            guard currentGeneration == generation else { throw CancellationError() }
            // 同一关键词刷新失败：旧列表还在，恢复刷新前的翻页状态，之后可以接着往下翻
            if isFirstPage, loadedKeyword == currentKeyword {
                nextPage = previousNextPage
                numPages = previousNumPages
                awaitingFirstPage = previousAwaiting
            }
            throw error
        }
    }

    override func hasMoreAfterRequest() -> Bool? {
        guard let numPages else { return nil }
        return nextPage <= numPages
    }

    /// 筛选变化后调用：更新筛选标签并重新搜索
    func filtersDidChange() {
        filterHeader?.update(chips: filterChips())
        restartSearch()
    }

    /// 弹出单选列表，当前项打勾
    func presentPicker(title: String, options: [(value: String, name: String)], current: String, onPick: @escaping (String) -> Void) {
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

    private func restartSearch() {
        generation += 1
        awaitingFirstPage = true
        guard isViewLoaded else { return }
        // 立即清掉旧结果：加载中或失败时都不会显示、也不会被接上新条件的分页
        collectionVC.displayDatas = []
        if view.window != nil {
            reloadData()
        } else {
            needsReloadOnAppear = true
        }
    }
}

// MARK: - 视频

final class SearchVideoListViewController: SearchTypeListViewController<SearchResult.Video> {
    private static let orders: [(value: String, name: String)] = [("totalrank", "综合排序"),
                                                                  ("click", "最多播放"),
                                                                  ("pubdate", "最新发布"),
                                                                  ("dm", "最多弹幕"),
                                                                  ("stow", "最多收藏")]
    private static let durations: [(value: String, name: String)] = [("0", "全部时长"),
                                                                     ("1", "10分钟以下"),
                                                                     ("2", "10-30分钟"),
                                                                     ("3", "30-60分钟"),
                                                                     ("4", "60分钟以上")]

    private var order = SearchVideoListViewController.orders[0].value
    private var duration = SearchVideoListViewController.durations[0].value

    override var showsFilterHeader: Bool { true }

    override func supportVideoQuickActions() -> Bool { true }

    override func filterChips() -> [FilterChipHeaderView.Chip] {
        let orderName = Self.orders.first { $0.value == order }?.name ?? Self.orders[0].name
        let durationIsDefault = duration == Self.durations[0].value
        let durationName = Self.durations.first { $0.value == duration }?.name ?? "时长"
        var chips: [FilterChipHeaderView.Chip] = [
            .init(kind: .order, title: orderName, isActive: order != Self.orders[0].value),
            .init(kind: .filter(field: "duration"), title: durationIsDefault ? "时长" : durationName, isActive: !durationIsDefault),
        ]
        if order != Self.orders[0].value || !durationIsDefault {
            chips.append(.init(kind: .reset, title: "重置", isActive: false))
        }
        return chips
    }

    override func handle(chip: FilterChipHeaderView.Chip) {
        switch chip.kind {
        case .order:
            presentPicker(title: "排序", options: Self.orders, current: order) { [weak self] value in
                self?.order = value
                self?.filtersDidChange()
            }
        case .filter:
            presentPicker(title: "时长", options: Self.durations, current: duration) { [weak self] value in
                self?.duration = value
                self?.filtersDidChange()
            }
        case .reset:
            order = Self.orders[0].value
            duration = Self.durations[0].value
            filtersDidChange()
        }
    }

    override func fetch(keyword: String, page: Int) async throws -> (items: [SearchResult.Video], numPages: Int?) {
        let res: SearchTypeResponse<SearchResult.Video> = try await WebRequest.requestSearchType(
            keyword: keyword, type: "video", page: page, extra: ["order": order, "duration": duration]
        )
        var items = (res.result ?? []).filter { $0.type == "video" }
        items.indices.forEach { items[$0].title = items[$0].title.removingHTMLTags() }
        return (items, res.numPages)
    }

    override func goDetail(with record: SearchResult.Video) {
        VideoDetailViewController.create(aid: record.aid, cid: 0).present(from: self)
    }
}

// MARK: - 番剧 / 影视

final class SearchMediaListViewController: SearchTypeListViewController<SearchResult.Bangumi> {
    /// media_bangumi（番剧）或 media_ft（影视）
    let searchType: String

    init(searchType: String) {
        self.searchType = searchType
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func fetch(keyword: String, page: Int) async throws -> (items: [SearchResult.Bangumi], numPages: Int?) {
        let res: SearchTypeResponse<SearchResult.Bangumi> = try await WebRequest.requestSearchType(
            keyword: keyword, type: searchType, page: page
        )
        var items = res.result ?? []
        items.indices.forEach { items[$0].title = items[$0].title.removingHTMLTags() }
        return (items, res.numPages)
    }

    override func goDetail(with record: SearchResult.Bangumi) {
        VideoDetailViewController.create(seasonId: record.season_id).present(from: self)
    }
}

// MARK: - 直播

final class SearchLiveListViewController: SearchTypeListViewController<SearchLiveResult.Result.LiveRoom> {
    private static let orders: [(value: String, name: String)] = [("online", "人气直播"), ("live_time", "最新开播")]
    private var order = SearchLiveListViewController.orders[0].value

    override var showsFilterHeader: Bool { true }

    override func filterChips() -> [FilterChipHeaderView.Chip] {
        let name = Self.orders.first { $0.value == order }?.name ?? Self.orders[0].name
        return [.init(kind: .order, title: name, isActive: order != Self.orders[0].value)]
    }

    override func handle(chip: FilterChipHeaderView.Chip) {
        presentPicker(title: "排序", options: Self.orders, current: order) { [weak self] value in
            self?.order = value
            self?.filtersDidChange()
        }
    }

    override func fetch(keyword: String, page: Int) async throws -> (items: [SearchLiveResult.Result.LiveRoom], numPages: Int?) {
        let res: SearchTypeResponse<SearchLiveResult.Result.LiveRoom> = try await WebRequest.requestSearchType(
            keyword: keyword, type: "live_room", page: page, extra: ["order": order]
        )
        return (res.result ?? [], res.numPages)
    }

    override func goDetail(with record: SearchLiveResult.Result.LiveRoom) {
        let playerVC = LivePlayerViewController()
        playerVC.room = record.toLiveRoom()
        present(playerVC, animated: true)
    }
}

// MARK: - Request

extension WebRequest {
    static func requestSearchType<Item: Decodable>(keyword: String, type: String, page: Int, extra: [String: Any] = [:]) async throws -> SearchTypeResponse<Item> {
        var parameters: [String: Any] = ["keyword": keyword, "search_type": type, "page": page]
        for (key, value) in extra {
            parameters[key] = value
        }
        return try await request(url: "https://api.bilibili.com/x/web-interface/wbi/search/type", parameters: parameters)
    }
}

/// 分类搜索的响应。`result` 没有结果时可能缺失或不是数组，按空处理；
/// 单条解析失败只跳过这一条，不影响同页其他结果。
struct SearchTypeResponse<Item: Decodable>: Decodable {
    let numPages: Int?
    let result: [Item]?

    private struct Lossy: Decodable {
        let value: Item?

        init(from decoder: Decoder) throws {
            value = try? Item(from: decoder)
        }
    }

    enum CodingKeys: String, CodingKey {
        case numPages
        case result
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        numPages = try? container.decodeIfPresent(Int.self, forKey: .numPages)
        result = (try? container.decodeIfPresent([Lossy].self, forKey: .result))?.compactMap(\.value)
    }
}

// MARK: - PlayableData

extension SearchResult.Video: PlayableData {
    var cid: Int { 0 }
}

extension SearchResult.Bangumi: PlayableData {
    var aid: Int { 0 }
    var cid: Int { 0 }
}

extension SearchLiveResult.Result.LiveRoom: PlayableData {
    var aid: Int { 0 }
    var cid: Int { 0 }
}

extension SearchLiveResult.Result.LiveRoom {
    func toLiveRoom() -> LiveRoom {
        LiveRoom(title: title,
                 room_id: roomid,
                 uname: uname,
                 area_v2_name: cate_name,
                 keyframe: cover?.absoluteString,
                 face: uface,
                 cover_from_user: user_cover)
    }
}
