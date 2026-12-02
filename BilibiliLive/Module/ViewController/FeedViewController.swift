//
//  FeedViewController.swift
//  BilibiliLive
//
//  Created by yicheng on 2021/5/19.
//

import UIKit

class FeedViewController: StandardVideoCollectionViewController<ApiRequest.FeedResp.Items> {
    /// 翻页游标：上一页原始响应里最后一项的 idx。单独保存，不取列表最后一张卡片，
    /// 这样「不感兴趣」移除卡片、或过滤掉已标记的卡片都不会让游标错位
    private var nextIdx: Int?
    /// 游标每被更新一次加一。翻页返回时版本变了，说明期间已有刷新或别的翻页改过游标，这次结果作废
    private var cursorVersion = 0
    /// 刚返回的原始页是否有内容。整页都被过滤掉时仍算「还有更多」，列表会接着拉下一页而不是判定到底
    private var lastPageHadItems: Bool?

    override func setupCollectionView() {
        super.setupCollectionView()
        collectionVC.pageSize = 1
    }

    override func supportVideoQuickActions() -> Bool {
        return true
    }

    override func request(page: Int) async throws -> [ApiRequest.FeedResp.Items] {
        if page == 1 {
            // 基类保证同一时间只有一个刷新；刷新结果总是采用
            let items = try await ApiRequest.getFeeds()
            cursorVersion += 1
            nextIdx = items.last?.idx
            lastPageHadItems = !items.isEmpty
            return removingDisliked(items)
        }
        guard let idx = nextIdx else {
            // 第一页还没成功过：基类翻页用 try?，抛出后既不追加也不推进页码
            throw CancellationError()
        }
        let version = cursorVersion
        let items = try await ApiRequest.getFeeds(lastIdx: idx)
        guard version == cursorVersion else { throw CancellationError() }
        cursorVersion += 1
        if let last = items.last?.idx {
            nextIdx = last
        }
        lastPageHadItems = !items.isEmpty
        return removingDisliked(items)
    }

    override func hasMoreAfterRequest() -> Bool? {
        lastPageHadItems
    }

    override func feedDislikeContext(for record: ApiRequest.FeedResp.Items) -> FeedDislikeContext? {
        guard let info = record.dislikeInfo else { return nil }
        let aid = record.aid
        return FeedDislikeContext(info: info) { [weak self] in
            self?.removeCards(aid: aid)
        }
    }

    /// 服务器确认「不感兴趣」后移除这张卡片
    private func removeCards(aid: Int) {
        collectionVC.displayDatas = collectionVC.displayDatas.filter {
            ($0 as? ApiRequest.FeedResp.Items)?.aid != aid
        }
        // 移空了：没有 cell 再出现来触发翻页，直接重新加载一批（已在刷新中时基类会忽略这次调用）
        if collectionVC.displayDatas.isEmpty {
            reloadData()
        }
    }

    /// 返回列表前过滤已标记的稿件：标记前发出、标记后才返回的刷新或翻页也不会把卡片带回来
    private func removingDisliked(_ items: [ApiRequest.FeedResp.Items]) -> [ApiRequest.FeedResp.Items] {
        items.filter { !FeedDislikeStore.shared.contains(aid: $0.aid) }
    }
}

extension ApiRequest.FeedResp.Items: PlayableData {
    var aid: Int { Int(param) ?? 0 }
    var cid: Int { player_args?.cid ?? 0 }
}
