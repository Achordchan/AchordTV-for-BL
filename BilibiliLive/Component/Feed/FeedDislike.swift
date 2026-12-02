//
//  FeedDislike.swift
//  BilibiliLive
//
//  推荐流「不感兴趣」：卡片携带的负反馈信息、菜单回调，以及本次运行中已标记的稿件。
//

import Foundation

/// 推荐流卡片提交「不感兴趣」需要的信息，来自 app 推荐接口（x/v2/feed/index）的 three_point_v2 / three_point
struct FeedDislikeInfo: Hashable {
    struct Reason: Hashable {
        let id: Int
        let name: String
        let toast: String?
    }

    /// 卡片类型（card_goto，缺失时用 goto），视频为 "av"
    let goto: String
    /// 卡片 param，视频即 aid
    let id: Int
    /// 「我不想看」原因，提交时作为 reason_id
    let dislikeReasons: [Reason]
    /// 「反馈」原因（标题党、封面不适等），提交时作为 feedback_id
    let feedbacks: [Reason]
}

/// 快捷菜单里「不感兴趣」的调用上下文。只有推荐流传入；其他列表不传，菜单也就不显示这一项
struct FeedDislikeContext {
    let info: FeedDislikeInfo
    /// 服务器确认后调用，由列表把这张卡片移除
    let onDisliked: @MainActor () -> Void
}

/// 本次运行中已成功标记「不感兴趣」的稿件。推荐列表用它过滤迟到的刷新、翻页结果，避免卡片被带回来
@MainActor
final class FeedDislikeStore {
    static let shared = FeedDislikeStore()

    private var dislikedAids = Set<Int>()

    private init() {}

    func markDisliked(aid: Int) {
        dislikedAids.insert(aid)
    }

    func contains(aid: Int) -> Bool {
        dislikedAids.contains(aid)
    }
}
