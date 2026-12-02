//
//  VideoQuickActionMenu.swift
//  BilibiliLive
//
//  视频快捷操作菜单：加入/移出稍后再看、收藏视频，推荐流里还有「不感兴趣」。
//  经典 Feed（FeedCollectionViewController）、沉浸式 Feed（FeedFlowBrowserViewController）与详情页相关推荐共用。
//  「不感兴趣」只在调用方传入推荐流上下文（FeedDislikeContext）时出现，走推荐负反馈接口；
//  热门、排行榜、搜索、相关推荐等没有推荐上下文，不显示这一项（详情页另有点踩按钮）。
//

import UIKit

@MainActor
final class VideoQuickActionMenu {
    static let shared = VideoQuickActionMenu()

    /// 本次运行中通过快捷菜单成功加入稍后再看的视频
    private var addedToViewAids = Set<Int>()
    private var inFlightAids = Set<Int>()
    /// 正在提交「不感兴趣」的（账号, 稿件），防止同一账号重复提交；不同账号互不影响
    private struct DislikeKey: Hashable {
        let mid: Int
        let aid: Int
    }

    private var inFlightDislikes = Set<DislikeKey>()

    private init() {}

    /// - Parameter feedDislike: 推荐流卡片传入，菜单才会出现「不感兴趣」；其他场景保持默认 nil
    func present(aid: Int, title: String?, from presenter: UIViewController, feedDislike: FeedDislikeContext? = nil) {
        guard aid > 0 else { return }
        let alert = UIAlertController(title: title, message: nil, preferredStyle: .actionSheet)

        if addedToViewAids.contains(aid) {
            alert.addAction(UIAlertAction(title: "移出稍后再看", style: .destructive) { [weak self, weak presenter] _ in
                self?.removeFromToView(aid: aid, presenter: presenter)
            })
        } else {
            alert.addAction(UIAlertAction(title: "加入稍后再看", style: .default) { [weak self, weak presenter] _ in
                self?.addToView(aid: aid, presenter: presenter)
            })
        }

        alert.addAction(UIAlertAction(title: "收藏视频", style: .default) { [weak self, weak presenter] _ in
            self?.favorite(aid: aid, presenter: presenter)
        })

        if let feedDislike {
            alert.addAction(UIAlertAction(title: "不感兴趣…", style: .default) { [weak self, weak presenter] _ in
                guard let presenter else { return }
                self?.presentDislikeReasons(aid: aid, context: feedDislike, from: presenter)
            })
        }

        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        presenter.present(alert, animated: true)
    }

    // MARK: - 稍后再看

    private func addToView(aid: Int, presenter: UIViewController?) {
        guard !inFlightAids.contains(aid) else { return }
        inFlightAids.insert(aid)
        Task { [weak self] in
            do {
                try await WebRequest.requestAddToView(aid: aid)
                self?.inFlightAids.remove(aid)
                self?.addedToViewAids.insert(aid)
            } catch let err {
                self?.inFlightAids.remove(aid)
                self?.showError(title: "加入稍后再看失败", error: err, presenter: presenter)
            }
        }
    }

    private func removeFromToView(aid: Int, presenter: UIViewController?) {
        guard !inFlightAids.contains(aid) else { return }
        inFlightAids.insert(aid)
        Task { [weak self] in
            do {
                try await WebRequest.requestRemoveToView(aid: aid)
                self?.inFlightAids.remove(aid)
                self?.addedToViewAids.remove(aid)
            } catch let err {
                self?.inFlightAids.remove(aid)
                self?.showError(title: "移出稍后再看失败", error: err, presenter: presenter)
            }
        }
    }

    // MARK: - 收藏

    private func favorite(aid: Int, presenter: UIViewController?) {
        Task { [weak self, weak presenter] in
            let favList: [FavListData]
            do {
                favList = try await WebRequest.requestFavVideosList()
            } catch let err {
                self?.showError(title: "获取收藏夹失败", error: err, presenter: presenter)
                return
            }
            guard let presenter, presenter.viewIfLoaded?.window != nil else { return }
            let alert = UIAlertController(title: "收藏", message: nil, preferredStyle: .actionSheet)
            for fav in favList {
                alert.addAction(UIAlertAction(title: fav.title, style: .default) { _ in
                    WebRequest.requestFavorite(aid: aid, mid: fav.id)
                })
            }
            alert.addAction(UIAlertAction(title: "取消", style: .cancel))
            presenter.present(alert, animated: true)
        }
    }

    // MARK: - 不感兴趣

    /// 第二级菜单：选「我不想看」的原因或「反馈」原因。接口没给原因列表时只提供一个「不感兴趣」
    private func presentDislikeReasons(aid: Int, context: FeedDislikeContext, from presenter: UIViewController) {
        guard presenter.viewIfLoaded?.window != nil else { return }
        let info = context.info
        let alert = UIAlertController(title: "不感兴趣", message: "选择原因后将减少相似内容推荐", preferredStyle: .actionSheet)
        if info.dislikeReasons.isEmpty, info.feedbacks.isEmpty {
            // 接口没给原因列表：用通用原因「不感兴趣」（社区接口文档示例中 id 为 1）
            alert.addAction(UIAlertAction(title: "不感兴趣", style: .default) { [weak self, weak presenter] _ in
                self?.submitDislike(aid: aid, context: context, reasonID: Self.genericDislikeReasonID, feedbackID: nil, presenter: presenter)
            })
        }
        for reason in info.dislikeReasons {
            alert.addAction(UIAlertAction(title: reason.name, style: .default) { [weak self, weak presenter] _ in
                self?.submitDislike(aid: aid, context: context, reasonID: reason.id, feedbackID: nil, presenter: presenter)
            })
        }
        for feedback in info.feedbacks {
            alert.addAction(UIAlertAction(title: "反馈：\(feedback.name)", style: .default) { [weak self, weak presenter] _ in
                self?.submitDislike(aid: aid, context: context, reasonID: nil, feedbackID: feedback.id, presenter: presenter)
            })
        }
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        presenter.present(alert, animated: true)
    }

    private static let genericDislikeReasonID = 1

    private func submitDislike(aid: Int, context: FeedDislikeContext, reasonID: Int?, feedbackID: Int?, presenter: UIViewController?) {
        // 提交时的账号：请求在途时切换了账号，结果只记到提交它的账号上
        guard let account = AccountManager.shared.activeAccount else {
            showError(title: "提交不感兴趣失败", error: RequestError.statusFail(code: -101, message: "请先登录"), presenter: presenter)
            return
        }
        let mid = account.profile.mid
        let accessKey = account.token.accessToken
        let key = DislikeKey(mid: mid, aid: aid)
        guard !inFlightDislikes.contains(key) else { return }
        inFlightDislikes.insert(key)
        let info = context.info
        Task { [weak self, weak presenter] in
            do {
                try await ApiRequest.requestFeedDislike(goto: info.goto,
                                                        id: info.id,
                                                        reasonID: reasonID,
                                                        feedbackID: feedbackID,
                                                        accessKey: accessKey)
                self?.inFlightDislikes.remove(key)
                // 先记下再移除，列表过滤迟到结果时就能看到这条
                FeedDislikeStore.shared.markDisliked(aid: aid, mid: mid)
                // 期间已切换账号：当前列表属于另一个账号，不动它
                guard FeedDislikeStore.activeMid == mid else { return }
                context.onDisliked()
            } catch let err {
                self?.inFlightDislikes.remove(key)
                self?.showError(title: "提交不感兴趣失败", error: err, presenter: presenter)
            }
        }
    }

    // MARK: - Helper

    private func showError(title: String, error: Error, presenter: UIViewController?) {
        guard let presenter, presenter.viewIfLoaded?.window != nil else { return }
        var message = "\(error)"
        if let requestError = error as? RequestError,
           case let .statusFail(code, msg) = requestError
        {
            message = "\(msg) (\(code))"
        }
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Ok", style: .cancel))
        presenter.present(alert, animated: true)
    }
}

extension WebRequest {
    /// POST /x/v2/history/toview/add，参数 aid + csrf（csrf 由 requestData 自动附带）
    static func requestAddToView(aid: Int) async throws {
        _ = try await requestJSON(method: .post,
                                  url: "https://api.bilibili.com/x/v2/history/toview/add",
                                  parameters: ["aid": aid])
    }

    /// POST /x/v2/history/toview/del，参数 aid + csrf
    static func requestRemoveToView(aid: Int) async throws {
        _ = try await requestJSON(method: .post,
                                  url: "https://api.bilibili.com/x/v2/history/toview/del",
                                  parameters: ["aid": aid])
    }
}
