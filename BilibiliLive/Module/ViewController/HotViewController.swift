//
//  HotViewController.swift
//  BilibiliLive
//
//  Created by yicheng on 2022/10/26.
//

import UIKit

/// 热门：顶部分类条切换「综合热门」和「入站必刷」
class HotViewController: CategoryViewController {
    override func viewDidLoad() {
        categories = [CategoryDisplayModel(title: "综合热门", contentVC: HotVideoContentViewController()),
                      CategoryDisplayModel(title: "入站必刷", contentVC: PreciousVideoContentViewController())]
        super.viewDidLoad()
    }
}

/// 综合热门：x/web-interface/popular，分页
class HotVideoContentViewController: StandardVideoCollectionViewController<VideoDetail.Info> {
    override func supportVideoQuickActions() -> Bool {
        return true
    }

    override func request(page: Int) async throws -> [VideoDetail.Info] {
        return try await WebRequest.requestHotVideo(page: page).list
    }
}

/// 入站必刷：x/web-interface/popular/precious，全部视频一次返回（约 100 条），不翻页
class PreciousVideoContentViewController: StandardVideoCollectionViewController<VideoDetail.Info> {
    override func setupCollectionView() {
        super.setupCollectionView()
        collectionVC.showHeader = true
    }

    override func supportPullToLoad() -> Bool {
        return false
    }

    override func supportVideoQuickActions() -> Bool {
        return true
    }

    override func request(page: Int) async throws -> [VideoDetail.Info] {
        let res = try await WebRequest.requestPreciousVideo()
        collectionVC.headerText = res.explain ?? ""
        return res.list
    }
}

extension WebRequest {
    static func requestHotVideo(page: Int) async throws -> HotData {
        try await request(url: EndPoint.hot, parameters: ["pn": page, "ps": 40], noCookie: Settings.requestHotWithoutCookie)
    }

    /// 参数与请求头参考 PiliPlus（`VideoHttp.popularPrecious`）：一页 100 条即可取完
    static func requestPreciousVideo() async throws -> PreciousData {
        try await request(url: EndPoint.precious,
                          parameters: ["page": 1, "page_size": 100, "web_location": "333.934"],
                          headers: ["Referer": "https://www.bilibili.com/v/popular/history"])
    }
}

extension WebRequest.EndPoint {
    static let hot = "https://api.bilibili.com/x/web-interface/popular"
    static let precious = "https://api.bilibili.com/x/web-interface/popular/precious"
}

struct HotData: Codable {
    let no_more: Bool
    let list: [VideoDetail.Info]
}

struct PreciousData: Codable {
    /// 例如「我不允许还有人没看过这 98 个宝藏视频！」
    let explain: String?
    let list: [VideoDetail.Info]
}
