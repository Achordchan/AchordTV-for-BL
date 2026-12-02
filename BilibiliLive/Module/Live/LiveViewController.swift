//
//  LiveViewController.swift
//  BilibiliLive
//
//  Created by Etan Chen on 2021/3/28.
//

import Alamofire
import SwiftyJSON
import UIKit

class LiveViewController: CategoryViewController {
    private lazy var fixedCategories = [
        CategoryDisplayModel(title: "关注", contentVC: MyLiveViewController()),
        CategoryDisplayModel(title: "推荐", contentVC: AreaLiveViewController(areaID: -1)),
        CategoryDisplayModel(title: "人气", contentVC: AreaLiveViewController(areaID: 0)),
    ]

    /// 父分区 id → 内容页。分区树更新时按 id 复用，已打开的页面不重建
    private var areaPages = [Int: LiveAreaRoomListViewController]()

    override func viewDidLoad() {
        categories = makeCategories(areas: LiveAreaStore.shared.areas)
        super.viewDidLoad()
        // 分区树不论由谁拉到（本页或某个分区页的重试），都在这里刷新分类条
        NotificationCenter.default.addObserver(self, selector: #selector(areasDidUpdate),
                                               name: LiveAreaStore.didUpdateNotification, object: nil)
        applyAreas(LiveAreaStore.shared.areas)
        Task {
            await LiveAreaStore.shared.load()
        }
    }

    override func reloadData() {
        super.reloadData()
        // 分区树之前没拿到时再试一次，拿到后经通知刷新分类条
        guard !LiveAreaStore.shared.isFresh else { return }
        Task {
            await LiveAreaStore.shared.load()
        }
    }

    @objc private func areasDidUpdate() {
        applyAreas(LiveAreaStore.shared.areas)
    }

    private func applyAreas(_ areas: [LiveParentArea]) {
        let newCategories = makeCategories(areas: areas)
        // 和分类条上现有的一样（同样的页面、同样的名称）就不刷新
        let unchanged = newCategories.count == categories.count
            && zip(newCategories, categories).allSatisfy { $0.title == $1.title && $0.contentVC === $1.contentVC }
        guard !unchanged else { return }
        updateCategories(newCategories)
    }

    private func makeCategories(areas: [LiveParentArea]) -> [CategoryDisplayModel] {
        fixedCategories + areas.map { area in
            let page = areaPages[area.id] ?? LiveAreaRoomListViewController(parentAreaID: area.id)
            areaPages[area.id] = page
            return CategoryDisplayModel(title: area.name, contentVC: page)
        }
    }
}

class MyLiveViewController: StandardVideoCollectionViewController<LiveRoom> {
    override func setupCollectionView() {
        super.setupCollectionView()
        collectionVC.pageSize = 10
        reloadInterval = 15 * 60
    }

    override func request(page: Int) async throws -> [LiveRoom] {
        try await WebRequest.requestLiveRoom(page: page)
    }

    override func goDetail(with record: LiveRoom) {
        let playerVC = LivePlayerViewController()
        playerVC.room = record
        present(playerVC, animated: true, completion: nil)
    }
}

class AreaLiveViewController: StandardVideoCollectionViewController<AreaLiveRoom> {
    let areaID: Int
    init(areaID: Int) {
        self.areaID = areaID
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func setupCollectionView() {
        super.setupCollectionView()
        collectionVC.pageSize = 10
        reloadInterval = 15 * 60
    }

    override func request(page: Int) async throws -> [AreaLiveRoom] {
        if areaID == -1 {
            return try await WebRequest.requestRecommandLiveRoom(page: page)
        }
        // parent_area_id 为 0 时返回全站按人气排序的直播间
        return try await WebRequest.requestAreaLiveRoom(parentAreaID: areaID, page: page).list
    }

    override func goDetail(with record: AreaLiveRoom) {
        let playerVC = LivePlayerViewController()
        playerVC.room = record.toLiveRoom()
        present(playerVC, animated: true, completion: nil)
    }
}

struct LiveRoom: DisplayData, Codable {
    let title: String
    let room_id: Int
    let uname: String
    let area_v2_name: String
    let keyframe: String?
    let face: URL?
    let cover_from_user: URL?

    var ownerName: String { uname }
    var pic: URL? {
        if let keyframe {
            return URL(string: keyframe)
        }
        return nil
    }

    var avatar: URL? { face }

    var overlay: DisplayOverlay? {
        var leftItems = [DisplayOverlay.DisplayOverlayItem]()
        leftItems.append(DisplayOverlay.DisplayOverlayItem(icon: nil, text: area_v2_name))
        return DisplayOverlay(leftItems: leftItems)
    }
}

extension LiveRoom: PlayableData {
    var cid: Int { 0 }
    var aid: Int { 0 }
}

extension WebRequest.EndPoint {
    static let liveRoom = "https://api.live.bilibili.com/xlive/web-ucenter/v1/xfetter/GetWebList"
    // 新版 xlive/web-interface/v1/second/* 接口已被风控（返回 -352），改用不需要额外校验的旧版接口
    static let areaRoomList = "https://api.live.bilibili.com/room/v3/area/getRoomList"
    static let recommandLive = "https://api.live.bilibili.com/room/v1/room/get_user_recommend"
}

extension WebRequest {
    static func requestLiveRoom(page: Int) async throws -> [LiveRoom] {
        struct Resp: Codable {
            let rooms: [LiveRoom]
        }
        let resp: Resp = try await request(url: EndPoint.liveRoom, parameters: ["page_size": 10, "page": page])
        return resp.rooms
    }

    static let areaLiveRoomPageSize = 30

    /// 分区直播间列表（room/v3/area/getRoomList）。`areaID` 为子分区 id，0 表示父分区下全部；
    /// `parentAreaID` 为 0 时是全站。排序 `sort` 取 online（人气）或 live_time（最新开播）
    static func requestAreaLiveRoom(parentAreaID: Int, areaID: Int = 0, sort: LiveRoomSort = .online, page: Int) async throws -> AreaLiveRoomPage {
        try await request(url: EndPoint.areaRoomList, parameters: ["parent_area_id": parentAreaID,
                                                                   "area_id": areaID,
                                                                   "sort_type": sort.rawValue,
                                                                   "page": page,
                                                                   "page_size": areaLiveRoomPageSize])
    }

    static func requestRecommandLiveRoom(page: Int) async throws -> [AreaLiveRoom] {
        try await request(url: EndPoint.recommandLive, parameters: ["page": page, "page_size": 30])
    }
}

enum LiveRoomSort: String, CaseIterable {
    case online
    case liveTime = "live_time"

    var name: String {
        switch self {
        case .online: return "人气直播"
        case .liveTime: return "最新开播"
        }
    }
}

/// 分区直播间列表的一页。`count`（总数）和 `has_more` 不一定有，类型不对时按没有处理
struct AreaLiveRoomPage: Decodable {
    let list: [AreaLiveRoom]
    let count: Int?
    let hasMore: Bool?

    enum CodingKeys: String, CodingKey {
        case list
        case count
        case has_more
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        list = try container.decodeIfPresent([AreaLiveRoom].self, forKey: .list) ?? []
        count = (try? container.decodeIfPresent(Int.self, forKey: .count)) ?? nil
        hasMore = ((try? container.decodeIfPresent(Int.self, forKey: .has_more)) ?? nil).map { $0 != 0 }
    }
}

struct AreaLiveRoom: DisplayData, Codable, PlayableData {
    let title: String
    let roomid: Int
    let uname: String
    let system_cover: String
    let face: URL?
    let user_cover: URL?
    let parent_name: String?
    let area_name: String?
    let area_v2_name: String?
    var ownerName: String { uname }
    var pic: URL? {
        // 部分直播间没有关键帧截图，退回主播自己设置的封面
        if !system_cover.isEmpty, let url = URL(string: system_cover) { return url }
        return user_cover
    }

    var avatar: URL? { face }
    var cid: Int { 0 }
    var aid: Int { 0 }

    var overlay: DisplayOverlay? {
        var leftItems = [DisplayOverlay.DisplayOverlayItem]()
        if let area = area_v2_name ?? area_name, !area.isEmpty {
            leftItems.append(DisplayOverlay.DisplayOverlayItem(icon: nil, text: area))
        }
        return DisplayOverlay(leftItems: leftItems)
    }

    func toLiveRoom() -> LiveRoom {
        return LiveRoom(title: title, room_id: roomid, uname: uname, area_v2_name: area_v2_name ?? area_name ?? "", keyframe: system_cover.isEmpty ? nil : system_cover, face: face, cover_from_user: user_cover)
    }
}
