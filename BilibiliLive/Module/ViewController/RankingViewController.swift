//
//  RankingViewController.swift
//  BilibiliLive
//
//  Created by yicheng on 2022/10/29.
//

import Foundation
import UIKit

struct RankCategoryInfo {
    /// PGC 榜单的接口。网页端与 PiliPlus 都是：番剧走 pgc/web/rank/list（数据在 `result`），
    /// 国创、电影、电视剧、纪录片、综艺走 pgc/season/rank/web/list（数据在 `data`）
    enum PgcRankAPI {
        case web
        case season
    }

    let title: String
    /// 视频榜为分区 rid，PGC 榜为 season_type
    let rid: Int
    var pgcAPI: PgcRankAPI? = nil

    var isSeason: Bool { pgcAPI != nil }

    // 「生活」旧主分区 rid 160 已从新版分区（10xx）里拆成生活兴趣 / 生活经验等，网页端与 PiliPlus 的排行榜都已不再提供，故移除
    static let all = [RankCategoryInfo(title: "全站", rid: 0),
                      RankCategoryInfo(title: "动画", rid: 1005),
                      RankCategoryInfo(title: "番剧", rid: 1, pgcAPI: .web),
                      // 国创沿用原来的 pgc/web 接口；网页端已改走 season 接口，待设备上确认后再决定是否切换
                      RankCategoryInfo(title: "国创", rid: 4, pgcAPI: .web),
                      RankCategoryInfo(title: "电影", rid: 2, pgcAPI: .season),
                      RankCategoryInfo(title: "电视剧", rid: 5, pgcAPI: .season),
                      RankCategoryInfo(title: "纪录片", rid: 3, pgcAPI: .season),
                      RankCategoryInfo(title: "综艺", rid: 7, pgcAPI: .season),
                      RankCategoryInfo(title: "音乐", rid: 1003),
                      RankCategoryInfo(title: "舞蹈", rid: 1004),
                      RankCategoryInfo(title: "游戏", rid: 1008),
                      RankCategoryInfo(title: "知识", rid: 1010),
                      RankCategoryInfo(title: "科技", rid: 1012),
                      RankCategoryInfo(title: "运动", rid: 1018),
                      RankCategoryInfo(title: "汽车", rid: 1013),
                      RankCategoryInfo(title: "美食", rid: 1020),
                      RankCategoryInfo(title: "动物", rid: 1024),
                      RankCategoryInfo(title: "鬼畜", rid: 1007),
                      RankCategoryInfo(title: "时尚", rid: 1014),
                      RankCategoryInfo(title: "娱乐", rid: 1002),
                      RankCategoryInfo(title: "影视", rid: 1001)]
}

class RankingViewController: CategoryViewController {
    override func viewDidLoad() {
        categories = RankCategoryInfo.all
            .map {
                if $0.isSeason {
                    return CategoryDisplayModel(title: $0.title, contentVC: RankingSeasonContentViewController(info: $0))
                } else {
                    return CategoryDisplayModel(title: $0.title, contentVC: RankingVideoContentViewController(info: $0))
                }
            }
        super.viewDidLoad()
    }
}

class RankingVideoContentViewController: StandardVideoCollectionViewController<VideoDetail.Info> {
    let info: RankCategoryInfo

    init(info: RankCategoryInfo) {
        self.info = info
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func setupCollectionView() {
        super.setupCollectionView()
    }

    override func supportPullToLoad() -> Bool {
        return false
    }

    override func supportVideoQuickActions() -> Bool {
        return true
    }

    override func request(page: Int) async throws -> [VideoDetail.Info] {
        return try await WebRequest.requestRank(for: info.rid)
    }
}

class RankingSeasonContentViewController: StandardVideoCollectionViewController<Season> {
    let info: RankCategoryInfo
    init(info: RankCategoryInfo) {
        self.info = info
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func setupCollectionView() {
        super.setupCollectionView()
    }

    override func supportPullToLoad() -> Bool {
        return false
    }

    override func request(page: Int) async throws -> [Season] {
        return try await WebRequest.requestSeasonRank(for: info.rid, api: info.pgcAPI ?? .web)
    }

    override func goDetail(with record: Season) {
        let detailVC = VideoDetailViewController.create(seasonId: record.season_id)
        detailVC.present(from: self)
    }
}

extension Season: PlayableData {
    var aid: Int { 0 }
    var cid: Int { 0 }
}

extension WebRequest.EndPoint {
    static let rank = "https://api.bilibili.com/x/web-interface/ranking/v2"
}

extension WebRequest {
    static func requestRank(for category: Int) async throws -> [VideoDetail.Info] {
        struct RankResp: Codable {
            let list: [VideoDetail.Info]
        }
        let resp: RankResp = try await request(url: EndPoint.rank, parameters: ["rid": category, "type": "all"])
        return resp.list
    }

    static func requestSeasonRank(for seasonType: Int, api: RankCategoryInfo.PgcRankAPI) async throws -> [Season] {
        struct Resp: Decodable {
            let list: [LossySeason]
        }
        /// 单条解析失败只跳过这一条，不让整个榜单失败
        struct LossySeason: Decodable {
            let value: Season?

            init(from decoder: Decoder) throws {
                value = try? Season(from: decoder)
            }
        }
        let url: String
        let dataObj: String
        switch api {
        case .web:
            url = "https://api.bilibili.com/pgc/web/rank/list"
            dataObj = "result"
        case .season:
            url = "https://api.bilibili.com/pgc/season/rank/web/list"
            dataObj = "data"
        }
        let res: Resp = try await request(url: url, parameters: ["day": 3, "season_type": seasonType], dataObj: dataObj)
        return res.list.compactMap(\.value)
    }
}

struct Season: Codable, DisplayData {
    struct NewEP: Codable, Hashable {
        let index_show: String?
    }

    var ownerName: String { new_ep?.index_show ?? "" }
    var pic: URL? { cover }

    let title: String
    /// 必填：没有封面的条目由列表的逐条解码跳过（卡片复用时不会清掉旧封面）
    let cover: URL
    let season_id: Int
    let new_ep: NewEP?
}
