//
//  PGCBrowseViewController.swift
//  BilibiliLive
//
//  「影视」页：按类别浏览番剧、国创、电影、电视剧、纪录片、综艺（PGC 片库，按播放量排序）。
//  播放沿用现有番剧链路：点开进入 `VideoDetailViewController.create(seasonId:)`。
//

import UIKit

struct PGCCategory {
    let title: String
    /// 片库接口的 season_type：1 番剧 2 电影 3 纪录片 4 国创 5 电视剧 7 综艺
    let seasonType: Int

    static let all = [PGCCategory(title: "番剧", seasonType: 1),
                      PGCCategory(title: "国创", seasonType: 4),
                      PGCCategory(title: "电影", seasonType: 2),
                      PGCCategory(title: "电视剧", seasonType: 5),
                      PGCCategory(title: "纪录片", seasonType: 3),
                      PGCCategory(title: "综艺", seasonType: 7)]
}

class PGCBrowseViewController: CategoryViewController {
    override func viewDidLoad() {
        categories = PGCCategory.all.map {
            CategoryDisplayModel(title: $0.title, contentVC: PGCIndexContentViewController(category: $0))
        }
        super.viewDidLoad()
    }
}

class PGCIndexContentViewController: StandardVideoCollectionViewController<PGCIndexItem> {
    let category: PGCCategory
    private var hasNext: Bool?

    init(category: PGCCategory) {
        self.category = category
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func setupCollectionView() {
        collectionVC.styleOverride = .sideBar
        super.setupCollectionView()
        collectionVC.pageSize = WebRequest.pgcIndexPageSize
    }

    override func request(page: Int) async throws -> [PGCIndexItem] {
        let res = try await WebRequest.requestPGCIndex(seasonType: category.seasonType, page: page)
        hasNext = res.has_next.map { $0 != 0 }
        return res.list ?? []
    }

    override func hasMoreAfterRequest() -> Bool? {
        hasNext
    }

    override func goDetail(with record: PGCIndexItem) {
        let detailVC = VideoDetailViewController.create(seasonId: record.season_id)
        detailVC.present(from: self)
    }
}

// MARK: - Request

extension WebRequest.EndPoint {
    static let pgcIndex = "https://api.bilibili.com/pgc/season/index/result"
}

extension WebRequest {
    static let pgcIndexPageSize = 24

    static func requestPGCIndex(seasonType: Int, page: Int) async throws -> PGCIndexResult {
        // order=2：按播放数量；sort=0：降序。各类别的片库都支持这个排序。
        try await request(url: EndPoint.pgcIndex,
                          parameters: ["st": seasonType,
                                       "season_type": seasonType,
                                       "order": 2,
                                       "sort": 0,
                                       "type": 1,
                                       "page": page,
                                       "pagesize": pgcIndexPageSize])
    }
}

// MARK: - Model

struct PGCIndexResult: Codable {
    let has_next: Int?
    let list: [PGCIndexItem]?
}

struct PGCIndexItem: Codable, Hashable, DisplayData {
    struct FirstEP: Codable, Hashable {
        let cover: String?
    }

    struct BadgeInfo: Codable, Hashable {
        let text: String?
        let bg_color: String?
    }

    let season_id: Int
    let title: String
    let cover: String?
    let first_ep: FirstEP?
    /// 例如「全12话」「更新至第5话」
    let index_show: String?
    /// 例如「5180.1万次播放」
    let order: String?
    let score: String?
    /// 例如「会员专享」「独家」
    let badge: String?
    let badge_info: BadgeInfo?

    // DisplayData
    var ownerName: String { index_show ?? "" }

    /// 片库封面是竖版海报，卡片是 16:9；优先用第一集的横版截图，没有再退回海报。
    var pic: URL? {
        Self.url(from: first_ep?.cover) ?? Self.url(from: cover)
    }

    var overlay: DisplayOverlay? {
        var leftItems = [DisplayOverlay.DisplayOverlayItem]()
        if let order, !order.isEmpty {
            leftItems.append(.init(icon: "play.rectangle", text: order))
        }
        var rightItems = [DisplayOverlay.DisplayOverlayItem]()
        if let score, !score.isEmpty {
            rightItems.append(.init(icon: "star.fill", text: score))
        }
        var badgeModel: DisplayOverlay.DisplayOverlayBadge?
        let badgeText = badge_info?.text ?? badge
        if let badgeText, !badgeText.isEmpty {
            badgeModel = .init(color: Self.color(from: badge_info?.bg_color), text: badgeText)
        }
        guard !leftItems.isEmpty || !rightItems.isEmpty || badgeModel != nil else { return nil }
        return DisplayOverlay(leftItems: leftItems, rightItems: rightItems, badge: badgeModel)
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

    private static func color(from hex: String?) -> UIColor? {
        guard let hex else { return nil }
        let digits = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
        return UIColor(hex: value)
    }
}

extension PGCIndexItem: PlayableData {
    var aid: Int { 0 }
    var cid: Int { 0 }
}
