//
//  HistoryViewController.swift
//  BilibiliLive
//
//  Created by whw on 2021/4/15.
//
//  历史记录：按「全部 / 视频 / 直播」分类，走网页端的游标接口（x/web-interface/history/cursor）分页加载。
//  接口的分类筛选只支持 all / archive / live / article，番剧影视没有单独分类，出现在「全部」里。
//  视频按 aid/cid 打开，番剧跳到看过的那一集，直播打开直播间；长按可删除单条。
//

import UIKit

class HistoryViewController: CategoryViewController {
    override func viewDidLoad() {
        categories = HistoryCategory.allCases.map {
            CategoryDisplayModel(title: $0.title, contentVC: HistoryContentViewController(category: $0))
        }
        super.viewDidLoad()
    }
}

enum HistoryCategory: String, CaseIterable {
    case all
    case archive
    case live

    var title: String {
        switch self {
        case .all: return "全部"
        case .archive: return "视频"
        case .live: return "直播"
        }
    }
}

class HistoryContentViewController: StandardVideoCollectionViewController<HistoryItem> {
    let category: HistoryCategory

    /// 游标：取上一页响应里的 cursor（最后一项的目标 id、观看时间、业务类型）；第一页为空
    private var cursor = HistoryCursorResult.Cursor.first
    private var hasMore: Bool?
    /// 每次请求第一页加一；翻页请求返回时代数变了说明列表已重载，结果作废
    private var listGeneration = 0
    /// 第一页还没成功返回时不翻页（避免翻页结果接在重载前的旧列表后面、或游标错位）
    private var awaitingFirstPage = true
    /// 每发出一次请求加一，用来区分请求是在删除之前还是之后发出的
    private var requestSerial = 0
    /// 删除成功的条目 → 删除时最后发出的请求序号。只过滤序号不大于它的请求（删除前发出、删除后才返回），
    /// 避免迟到的结果把刚删掉的记录显示回来；删除后新发出的请求照常显示（例如之后又看了同一个视频）
    private var deletedKeys = [String: Int]()

    init(category: HistoryCategory) {
        self.category = category
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func setupCollectionView() {
        super.setupCollectionView()
        collectionVC.pageSize = WebRequest.historyPageSize
        // 每次回到本页（切换页面、看完视频返回）都刷新，好看到刚看的那条和最新进度；
        // 几秒的间隔只用来挡住首次加载后紧跟着的那次 viewDidAppear
        reloadInterval = 3
        collectionVC.didLongPress = { [weak self] record in
            guard let self, let item = record as? HistoryItem else { return }
            self.confirmDelete(item)
        }
    }

    override func request(page: Int) async throws -> [HistoryItem] {
        // 刷新失败时要恢复的翻页状态：基类刷新失败不会清空列表，旧列表还在，应能接着往下翻
        let previousCursor = cursor
        let previousAwaitingFirstPage = awaitingFirstPage
        if page == 1 {
            listGeneration += 1
            awaitingFirstPage = true
            cursor = .first
        } else if awaitingFirstPage {
            // 基类翻页用 try?：抛出后既不追加也不推进页码
            throw CancellationError()
        }
        let generation = listGeneration
        requestSerial += 1
        let serial = requestSerial
        let res: HistoryCursorResult
        do {
            res = try await WebRequest.requestHistoryCursor(type: category.rawValue, cursor: cursor)
        } catch {
            if page == 1, generation == listGeneration {
                // 刷新失败：恢复刷新前的游标和翻页状态。若之前已加载过列表，翻页从旧列表末尾继续；
                // 若是首次加载就失败（列表为空），仍保持暂停
                cursor = previousCursor
                awaitingFirstPage = previousAwaitingFirstPage
            }
            throw error
        }
        guard generation == listGeneration else { throw CancellationError() }
        let list = res.list ?? []
        if let next = res.cursor {
            cursor = next
        } else if let last = list.last {
            // 响应缺少 cursor 时按最后一项推算
            cursor = .init(max: last.history.oid, view_at: last.view_at, business: last.history.business)
        }
        hasMore = !list.isEmpty
        if page == 1 {
            awaitingFirstPage = false
        }
        // 专栏、课程等在电视上打不开，不显示；已删除的也不显示（游标仍按原始列表推进）
        return list.filter { item in
            guard item.kind != nil else { return false }
            guard let key = item.deleteKey, let deletedAt = deletedKeys[key] else { return true }
            return serial > deletedAt
        }
    }

    override func hasMoreAfterRequest() -> Bool? {
        hasMore
    }

    override func goDetail(with record: HistoryItem) {
        switch record.kind {
        case .archive:
            guard let aid = record.history.oid else { return }
            VideoDetailViewController.create(aid: aid, cid: record.history.cid).present(from: self)
        case .pgc:
            // 有 epid 跳到看过的那一集；没有时按剧集打开。剧集条目的 kid 是剧集 ssid
            // （删除接口的 kid 即 `pgc_{ssid}`），history.oid 是该集的稿件 avid，不用于定位剧集
            if let epid = record.history.epid, epid > 0 {
                VideoDetailViewController.create(epid: epid).present(from: self)
            } else if let seasonID = record.kid, seasonID > 0 {
                VideoDetailViewController.create(seasonId: seasonID).present(from: self)
            }
        case .live:
            guard record.live_status == 1, let roomID = record.history.oid else {
                showMessage(title: "主播未开播", message: record.author_name)
                return
            }
            let playerVC = LivePlayerViewController()
            playerVC.room = LiveRoom(title: record.title,
                                     room_id: roomID,
                                     uname: record.author_name ?? "",
                                     area_v2_name: record.tag_name ?? "",
                                     keyframe: record.coverURLString,
                                     face: record.avatar,
                                     cover_from_user: nil)
            present(playerVC, animated: true)
        case nil:
            break
        }
    }

    // MARK: - 删除

    private func confirmDelete(_ item: HistoryItem) {
        let alert = UIAlertController(title: "删除这条历史记录？", message: item.title, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "删除", style: .destructive) { [weak self] _ in
            self?.delete(item)
        })
        alert.addAction(UIAlertAction(title: NSLocalizedString("Cancel", comment: "Cancel Action"), style: .cancel))
        present(alert, animated: true)
    }

    private func delete(_ item: HistoryItem) {
        guard let deleteKey = item.deleteKey else { return }
        Task { [weak self] in
            do {
                try await WebRequest.requestDeleteHistory(kid: deleteKey)
                guard let self else { return }
                // 服务器确认后再从列表移除；记下删除时的请求序号，删除前发出的请求迟到返回时也过滤掉
                self.deletedKeys[deleteKey] = self.requestSerial
                self.collectionVC.displayDatas = self.collectionVC.displayDatas.filter {
                    ($0 as? HistoryItem)?.deleteKey != deleteKey
                }
            } catch {
                self?.showMessage(title: "删除失败", message: "\(error)")
            }
        }
    }

    private func showMessage(title: String, message: String?) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Ok", style: .cancel))
        present(alert, animated: true)
    }
}

// MARK: - Request

extension WebRequest.EndPoint {
    static let historyCursor = "https://api.bilibili.com/x/web-interface/history/cursor"
    static let historyDelete = "https://api.bilibili.com/x/v2/history/delete"
}

extension WebRequest {
    static let historyPageSize = 20

    /// - Parameters:
    ///   - type: all / archive / live（接口还支持 article，电视上不用）
    ///   - cursor: 上一页响应里的 cursor；第一页用 `.first`
    static func requestHistoryCursor(type: String, cursor: HistoryCursorResult.Cursor) async throws -> HistoryCursorResult {
        var parameters: [String: Any] = ["type": type,
                                         "ps": historyPageSize,
                                         "max": cursor.max ?? 0,
                                         "view_at": cursor.view_at ?? 0]
        if let business = cursor.business, !business.isEmpty {
            parameters["business"] = business
        }
        return try await request(url: EndPoint.historyCursor, parameters: parameters)
    }

    /// - Parameter kid: `业务类型_kid`，例如 `archive_12345`
    static func requestDeleteHistory(kid: String) async throws {
        // POST 请求会由 requestData 自动附带 csrf
        _ = try await requestJSON(method: .post, url: EndPoint.historyDelete, parameters: ["kid": kid])
    }
}

// MARK: - Model

struct HistoryCursorResult: Codable {
    /// 翻页游标：最后一项的目标 id、观看时间、业务类型
    struct Cursor: Codable {
        let max: Int?
        let view_at: Int?
        let business: String?

        static let first = Cursor(max: 0, view_at: 0, business: nil)
    }

    let cursor: Cursor?
    let list: [HistoryItem]?
}

struct HistoryItem: Codable, Hashable, DisplayData {
    struct History: Codable, Hashable {
        let oid: Int?
        let epid: Int?
        let cid: Int?
        let business: String?
    }

    enum Kind {
        case archive
        case pgc
        case live
    }

    let title: String
    let cover: String?
    let covers: [String]?
    let history: History
    let author_name: String?
    let author_face: String?
    let view_at: Int?
    /// 观看进度（秒）；-1 表示已看完
    let progress: Int?
    let duration: Int?
    /// 例如「番剧」「电影」
    let badge: String?
    /// 番剧的集标题，例如「第3话 xxx」
    let show_title: String?
    let tag_name: String?
    let kid: Int?
    let live_status: Int?

    /// 电视上能打开的类型；专栏、课程等为 nil
    var kind: Kind? {
        switch history.business {
        case "archive": return .archive
        case "pgc": return .pgc
        case "live": return .live
        default: return nil
        }
    }

    /// 删除接口用的 `业务类型_kid`
    var deleteKey: String? {
        guard let business = history.business, let kid else { return nil }
        return "\(business)_\(kid)"
    }

    var coverURLString: String? {
        if let cover, !cover.isEmpty { return cover }
        return covers?.first
    }

    // DisplayData
    var ownerName: String { author_name ?? "" }
    var pic: URL? { Self.url(from: coverURLString) }
    var avatar: URL? { Self.url(from: author_face) }
    var date: String? {
        guard let view_at, view_at > 0 else { return nil }
        return DateFormatter.relativeTimeStringFor(timestamp: view_at)
    }

    var overlay: DisplayOverlay? {
        var leftItems = [DisplayOverlay.DisplayOverlayItem]()
        var rightItems = [DisplayOverlay.DisplayOverlayItem]()
        var badgeModel: DisplayOverlay.DisplayOverlayBadge?

        switch kind {
        case .live:
            if let tag_name, !tag_name.isEmpty {
                leftItems.append(.init(icon: nil, text: tag_name))
            }
            badgeModel = live_status == 1 ? .init(color: .bilipink, text: "直播中") : .init(text: "未开播")
        case .pgc:
            if let show_title, !show_title.isEmpty {
                leftItems.append(.init(icon: nil, text: show_title))
            }
            if let badge, !badge.isEmpty {
                badgeModel = .init(text: badge)
            }
        default:
            break
        }

        if kind != .live, let progressText {
            rightItems.append(.init(icon: nil, text: progressText))
        }
        guard !leftItems.isEmpty || !rightItems.isEmpty || badgeModel != nil else { return nil }
        return DisplayOverlay(leftItems: leftItems, rightItems: rightItems, badge: badgeModel)
    }

    private var progressText: String? {
        guard let progress else { return nil }
        if progress < 0 { return "已看完" }
        guard let duration, duration > 0 else { return nil }
        return "\(TimeInterval(progress).timeString())/\(TimeInterval(duration).timeString())"
    }

    private static func url(from string: String?) -> URL? {
        guard var string, !string.isEmpty else { return nil }
        if string.hasPrefix("//") {
            string = "https:" + string
        } else if string.hasPrefix("http://") {
            string = "https://" + string.dropFirst("http://".count)
        }
        return URL(string: string)
    }
}

extension HistoryItem: PlayableData {
    var aid: Int { kind == .archive ? history.oid ?? 0 : 0 }
    var cid: Int { history.cid ?? 0 }
}
