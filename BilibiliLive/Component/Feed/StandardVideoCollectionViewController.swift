//
//  StandardVideoCollectionViewController.swift
//  BilibiliLive
//
//  Created by yicheng on 2022/11/5.
//

import UIKit

protocol PlayableData: DisplayData {
    var aid: Int { get }
    var cid: Int { get }
}

class StandardVideoCollectionViewController<T: PlayableData>: UIViewController, BLTabBarContentVCProtocol {
    let collectionVC = FeedCollectionViewController()
    var lastReloadDate = Date()
    var reloadInterval: TimeInterval = 60 * 60
    var reloading = false
    private var page = 0
    /// 每发起一次翻页、或整表重载时加一。翻页请求返回时令牌变了，说明已有更新的翻页或重载接手，
    /// 这次结果既不追加、也不能清掉别人的加载中状态
    private var loadMoreToken = 0
    override var preferredFocusEnvironments: [UIFocusEnvironment] {
        return [collectionVC.collectionView]
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        setupCollectionView()
        collectionVC.show(in: self)
        reloadData()
        NotificationCenter.default.addObserver(self, selector: #selector(didBecomeActive), name: UIApplication.didBecomeActiveNotification, object: nil)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        autoReloadIfNeed()
    }

    func setupCollectionView() {
        collectionVC.pageSize = 20
        collectionVC.didSelect = {
            [weak self] in
            self?.goDetail(with: $0 as! T)
        }
        collectionVC.loadMore = {
            [weak self] in
            self?.loadMore()
        }
        if supportVideoQuickActions() {
            collectionVC.didLongPress = {
                [weak self] record in
                guard let self, let record = record as? T else { return }
                VideoQuickActionMenu.shared.present(aid: record.aid,
                                                    title: record.title,
                                                    from: self,
                                                    feedDislike: self.feedDislikeContext(for: record))
            }
        }
    }

    func supportPullToLoad() -> Bool {
        return true
    }

    /// 长按视频时是否弹出视频快捷操作菜单（加入稍后再看 / 收藏视频，推荐流另有不感兴趣）
    func supportVideoQuickActions() -> Bool {
        return false
    }

    /// 推荐流覆写：返回这张卡片的「不感兴趣」上下文。默认 nil，菜单不显示「不感兴趣」
    func feedDislikeContext(for record: T) -> FeedDislikeContext? {
        return nil
    }

    func request(page: Int) async throws -> [T] {
        return [T]()
    }

    /// 刚完成的 request 之后是否还有更多。返回 nil 表示不知道，由列表按返回条数推断；
    /// 数据源会跳过条目或分批拉取时应明确给出，避免条数不足被误判到底。
    func hasMoreAfterRequest() -> Bool? {
        return nil
    }

    func goDetail(with record: T) {
        let detailVC = VideoDetailViewController.create(aid: record.aid, cid: record.cid)
        detailVC.present(from: self)
    }

    func reloadData() {
        Task {
            await reallyReloadData()
        }
    }

    func reallyReloadData() async {
        if reloading { return }
        reloading = true
        defer {
            reloading = false
        }
        lastReloadDate = Date()
        loadMoreToken += 1
        page = 1
        do {
            let res = try await request(page: 1)
            collectionVC.displayDatas = []
            collectionVC.appendData(displayData: res, hasMore: hasMoreAfterRequest())
        } catch is CancellationError {
            // 子类判定结果已过期（例如加载期间切换了筛选），不更新列表也不提示
        } catch let err {
            // 重载前可能有翻页在途（其令牌已作废、不会再清状态），这里清掉，之后滚到末尾可重试
            collectionVC.loadMoreDidFail()
            let alert = UIAlertController(title: "Error", message: "\(err)", preferredStyle: .alert)
            alert.addAction(.init(title: "Ok", style: .cancel))
            present(alert, animated: true)
        }
    }

    // MARK: - Private

    private func loadMore() {
        guard supportPullToLoad() else { return }
        loadMoreToken += 1
        let token = loadMoreToken
        Task {
            let res = try? await request(page: page + 1)
            guard token == loadMoreToken else { return }
            if let res {
                page = page + 1
                collectionVC.appendData(displayData: res, hasMore: hasMoreAfterRequest())
            } else {
                // 失败或被子类作废：只清掉加载中状态，滚到末尾时可重试，否则翻页会一直卡住
                collectionVC.loadMoreDidFail()
            }
        }
    }

    func autoReloadIfNeed() {
        guard isViewLoaded, view.window != nil else { return }
        guard Date().timeIntervalSince(lastReloadDate) > reloadInterval else { return }
        Task {
            await reallyReloadData()
        }
    }

    @objc private func didBecomeActive() {
        autoReloadIfNeed()
    }
}
