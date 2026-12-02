//
//  PGCBrowseViewController.swift
//  BilibiliLive
//
//  「影视」页：按类别浏览番剧、国创、电影、电视剧、纪录片、综艺（PGC 片库）。
//  每个类别顶部一行筛选：排序、类型、地区、年份、付费等，选项来自片库的筛选条件接口。
//  播放沿用现有番剧链路：点开进入 `VideoDetailViewController.create(seasonId:)`。
//

import SnapKit
import UIKit

struct PGCCategory {
    let title: String
    /// 1 番剧 2 电影 3 纪录片 4 国创 5 电视剧 7 综艺
    let seasonType: Int

    static let all = [PGCCategory(title: "番剧", seasonType: 1),
                      PGCCategory(title: "国创", seasonType: 4),
                      PGCCategory(title: "电影", seasonType: 2),
                      PGCCategory(title: "电视剧", seasonType: 5),
                      PGCCategory(title: "纪录片", seasonType: 3),
                      PGCCategory(title: "综艺", seasonType: 7)]

    /// 番剧、国创按 season_type 查询；电影、电视剧等按 index_type 查询（与网页端和 PiliPlus 等客户端一致）。
    var usesIndexType: Bool { seasonType != 1 && seasonType != 4 }

    /// 筛选条件接口与片库接口共用的类别参数。
    /// - Parameter legacy: 为 true 时一律按 season_type 查询（index_type 查询失败时的兜底）
    func scopeParameters(legacy: Bool) -> [String: Any] {
        if usesIndexType, !legacy {
            return ["index_type": seasonType]
        }
        return ["season_type": seasonType, "st": seasonType]
    }

    /// 筛选条件接口的类别参数。番剧、国创各客户端写法不一（PiliPlus、LiLite 用 season_type，
    /// 也有客户端用 index_type），两者取值相同，一并带上，服务端按哪个选类别都能拿到本类别的条件，
    /// 不会让国创拿到番剧的默认条件。
    func conditionParameters(legacy: Bool) -> [String: Any] {
        var parameters = scopeParameters(legacy: legacy)
        // 电影、电视剧等本来就按 index_type 查；兜底（legacy）时要的正是只按 season_type 查，不能再加回去
        if !usesIndexType {
            parameters["index_type"] = seasonType
        }
        return parameters
    }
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
    /// 筛选条件；拉取失败时退回只有排序的内置条件
    private var condition: PGCIndexCondition?
    /// index_type 查询失败后改用 season_type
    private var useLegacyScope = false
    /// 当前筛选：字段 → 取值（含排序 `order`）
    private var choices = [String: String]()
    private var defaultChoices = [String: String]()
    /// 每次改筛选加一；请求返回时代数变了说明结果已过期，丢弃（抛 CancellationError，基类不追加、不弹错）
    private var selectionGeneration = 0
    /// 改筛选后、新筛选的第一页成功返回之前为 true，期间滚动触发的翻页一律拦下，
    /// 否则第 2 页可能先于第 1 页返回并推进页码，或在第 1 页失败后接到不属于当前筛选的列表后面
    private var awaitingFirstPage = false
    private var pendingReload = false
    private weak var headerView: PGCFilterHeaderView?

    init(category: PGCCategory) {
        self.category = category
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func setupCollectionView() {
        super.setupCollectionView()
        collectionVC.pageSize = WebRequest.pgcIndexPageSize
        collectionVC.showHeader = true
        collectionVC.customHeaderConfig = FeedHeaderConfig(viewType: PGCFilterHeaderView.self,
                                                           estimatedHeight: PGCFilterHeaderView.height)
        { [weak self] header, _ in
            guard let self else { return }
            self.headerView = header
            header.leadingInset = Settings.displayStyle == .large ? 35 : 30
            header.onSelect = { [weak self] chip in
                self?.handle(chip: chip)
            }
            header.update(chips: self.makeChips())
        }
    }

    override func reallyReloadData() async {
        // 改筛选时可能正在加载，记下来等这次加载结束后按新的筛选再重载一次
        if reloading {
            pendingReload = true
            return
        }
        repeat {
            pendingReload = false
            await super.reallyReloadData()
        } while pendingReload
    }

    override func request(page: Int) async throws -> [PGCIndexItem] {
        if condition == nil {
            await loadCondition()
        }
        if page > 1, awaitingFirstPage {
            // 基类翻页用 try?：抛出后既不追加也不推进页码
            throw CancellationError()
        }
        let generation = selectionGeneration
        do {
            var parameters = category.scopeParameters(legacy: useLegacyScope)
            parameters["type"] = category.usesIndexType && !useLegacyScope ? 0 : 1
            for (field, value) in choices {
                parameters[field] = value
            }
            if parameters["sort"] == nil {
                parameters["sort"] = 0
            }
            let res = try await WebRequest.requestPGCIndex(parameters: parameters, page: page)
            guard generation == selectionGeneration else { throw CancellationError() }
            if page == 1 {
                // 新筛选的第一页成功返回才恢复翻页；失败时保持暂停，避免把第 2 页接在空列表或旧数据后面
                awaitingFirstPage = false
            }
            hasNext = res.has_next.map { $0 != 0 }
            return res.list ?? []
        } catch {
            if generation != selectionGeneration { throw CancellationError() }
            throw error
        }
    }

    override func hasMoreAfterRequest() -> Bool? {
        hasNext
    }

    override func goDetail(with record: PGCIndexItem) {
        let detailVC = VideoDetailViewController.create(seasonId: record.season_id)
        detailVC.present(from: self)
    }

    // MARK: - 筛选

    private func loadCondition() async {
        var loaded: PGCIndexCondition?
        do {
            loaded = try await WebRequest.requestPGCIndexCondition(scope: category.conditionParameters(legacy: false))
        } catch {
            Logger.warn("[pgc] 筛选条件获取失败 type=\(category.seasonType): \(error)")
        }
        if loaded?.isUsable != true, category.usesIndexType {
            // 按 index_type 拿不到条件时改用 season_type，片库请求也一并改用
            useLegacyScope = true
            loaded = try? await WebRequest.requestPGCIndexCondition(scope: category.conditionParameters(legacy: true))
        }
        let resolved = loaded.flatMap { $0.isUsable ? $0 : nil } ?? .fallback
        condition = resolved
        defaultChoices = resolved.defaultChoices
        choices = defaultChoices
        headerView?.update(chips: makeChips())
    }

    private func makeChips() -> [PGCFilterHeaderView.Chip] {
        guard let condition else { return [] }
        var chips = [PGCFilterHeaderView.Chip]()
        if let orders = condition.order, !orders.isEmpty {
            let current = orders.first { $0.field == choices["order"] }?.name ?? orders[0].name
            chips.append(.init(kind: .order, title: current, isActive: choices["order"] != defaultChoices["order"]))
        }
        for group in condition.visibleFilters {
            let values = group.values ?? []
            let current = values.first { $0.keyword == choices[group.field] } ?? values[0]
            let isActive = choices[group.field] != defaultChoices[group.field]
            // 未筛选时显示分组名（如「地区」），筛选后显示所选值（如「日本」）
            chips.append(.init(kind: .filter(field: group.field), title: isActive ? current.name : group.name, isActive: isActive))
        }
        if choices != defaultChoices {
            chips.append(.init(kind: .reset, title: "重置", isActive: false))
        }
        return chips
    }

    private func handle(chip: PGCFilterHeaderView.Chip) {
        guard let condition else { return }
        switch chip.kind {
        case .order:
            let options = (condition.order ?? []).map { (value: $0.field, name: $0.name) }
            presentPicker(title: "排序", field: "order", options: options)
        case let .filter(field):
            guard let group = condition.filter?.first(where: { $0.field == field }) else { return }
            let options = (group.values ?? []).map { (value: $0.keyword, name: $0.name) }
            presentPicker(title: group.name, field: field, options: options)
        case .reset:
            apply(choices: defaultChoices)
        }
    }

    private func presentPicker(title: String, field: String, options: [(value: String, name: String)]) {
        let alert = UIAlertController(title: title, message: nil, preferredStyle: .actionSheet)
        for option in options {
            let isCurrent = choices[field] == option.value
            alert.addAction(UIAlertAction(title: isCurrent ? "✓ \(option.name)" : option.name, style: .default) { [weak self] _ in
                guard let self else { return }
                var newChoices = self.choices
                newChoices[field] = option.value
                self.apply(choices: newChoices)
            })
        }
        alert.addAction(UIAlertAction(title: nil, style: .cancel))
        present(alert, animated: true)
    }

    private func apply(choices newChoices: [String: String]) {
        guard newChoices != choices else { return }
        choices = newChoices
        selectionGeneration += 1
        awaitingFirstPage = true
        headerView?.update(chips: makeChips())
        // 立即清掉旧筛选的结果：加载中或加载失败时都不会再显示、也不会被接上新筛选的分页
        collectionVC.displayDatas = []
        super.reloadData()
    }
}

// MARK: - 筛选行

/// 片库上方的一行筛选标签：排序、各筛选分组、重置。已改过的标签高亮。
final class PGCFilterHeaderView: UICollectionReusableView {
    struct Chip {
        enum Kind {
            case order
            case filter(field: String)
            case reset
        }

        let kind: Kind
        let title: String
        let isActive: Bool
    }

    static let height: CGFloat = 100
    private static let chipHeight: CGFloat = 60

    var onSelect: ((Chip) -> Void)?

    var leadingInset: CGFloat = 30 {
        didSet {
            guard leadingInset != oldValue else { return }
            layout.sectionInset = UIEdgeInsets(top: 0, left: leadingInset, bottom: 0, right: leadingInset)
        }
    }

    private var chips = [Chip]()
    private let layout = UICollectionViewFlowLayout()
    private lazy var collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)

    override init(frame: CGRect) {
        super.init(frame: frame)
        layout.scrollDirection = .horizontal
        layout.minimumLineSpacing = 16
        layout.sectionInset = UIEdgeInsets(top: 0, left: leadingInset, bottom: 0, right: leadingInset)

        collectionView.backgroundColor = .clear
        collectionView.clipsToBounds = false
        collectionView.showsHorizontalScrollIndicator = false
        collectionView.contentInsetAdjustmentBehavior = .never
        collectionView.remembersLastFocusedIndexPath = true
        collectionView.register(CategoryChipCell.self, forCellWithReuseIdentifier: CategoryChipCell.reuseID)
        collectionView.dataSource = self
        collectionView.delegate = self
        addSubview(collectionView)
        collectionView.snp.makeConstraints { make in
            make.top.leading.trailing.equalToSuperview()
            make.height.equalTo(Self.chipHeight)
            make.bottom.equalToSuperview().inset(Self.height - Self.chipHeight)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(chips newChips: [Chip]) {
        chips = newChips
        collectionView.reloadData()
    }

    private static func displayTitle(of chip: Chip) -> String {
        switch chip.kind {
        case .reset:
            return chip.title
        case .order, .filter:
            return chip.title + " ▾"
        }
    }
}

extension PGCFilterHeaderView: UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        chips.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: CategoryChipCell.reuseID, for: indexPath) as! CategoryChipCell
        let chip = chips[indexPath.item]
        cell.title = Self.displayTitle(of: chip)
        cell.isCurrent = chip.isActive
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout, sizeForItemAt indexPath: IndexPath) -> CGSize {
        CGSize(width: CategoryChipCell.width(for: Self.displayTitle(of: chips[indexPath.item])), height: Self.chipHeight)
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        onSelect?(chips[indexPath.item])
    }
}

// MARK: - Request

extension WebRequest.EndPoint {
    static let pgcIndex = "https://api.bilibili.com/pgc/season/index/result"
    static let pgcIndexCondition = "https://api.bilibili.com/pgc/season/index/condition"
}

extension WebRequest {
    static let pgcIndexPageSize = 24

    static func requestPGCIndex(parameters: [String: Any], page: Int) async throws -> PGCIndexResult {
        var parameters = parameters
        parameters["page"] = page
        parameters["pagesize"] = pgcIndexPageSize
        return try await request(url: EndPoint.pgcIndex, parameters: parameters)
    }

    static func requestPGCIndexCondition(scope: [String: Any]) async throws -> PGCIndexCondition {
        var parameters = scope
        parameters["type"] = 0
        return try await request(url: EndPoint.pgcIndexCondition, parameters: parameters)
    }
}

// MARK: - Model

struct PGCIndexCondition: Codable {
    struct Order: Codable {
        let field: String
        let name: String
    }

    struct Filter: Codable {
        struct Value: Codable {
            let keyword: String
            let name: String
        }

        let field: String
        let name: String
        let values: [Value]?
    }

    let order: [Order]?
    let filter: [Filter]?

    /// 这些参数由页面自己控制，不当作筛选项
    private static let reservedFields: Set<String> = ["page", "pagesize", "season_type", "st", "type", "index_type", "order"]

    var isUsable: Bool {
        !(order ?? []).isEmpty || !visibleFilters.isEmpty
    }

    /// 至少有两个取值、可以选的筛选分组
    var visibleFilters: [Filter] {
        (filter ?? []).filter { !Self.reservedFields.contains($0.field) && ($0.values?.count ?? 0) > 1 }
    }

    /// 默认筛选：排序取第一项，各分组取第一项（通常是「全部」）
    var defaultChoices: [String: String] {
        var result = [String: String]()
        if let first = order?.first {
            result["order"] = first.field
        }
        for group in visibleFilters {
            result[group.field] = group.values?.first?.keyword
        }
        return result
    }

    /// 筛选条件接口不可用时的内置条件：只有排序（取值见片库接口文档）
    static let fallback = PGCIndexCondition(order: [.init(field: "2", name: "最多播放"),
                                                    .init(field: "4", name: "最高评分"),
                                                    .init(field: "0", name: "最近更新")],
                                            filter: nil)
}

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
    /// 随排序变化的展示文本，例如「5180.1万次播放」「9.9分」「123万追剧」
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
        // 按评分排序时 order 就是评分，右侧已经显示，不重复
        if let order, !order.isEmpty, !order.hasSuffix("分") {
            let icon: String? = order.contains("播放") ? "play.rectangle" : (order.contains("追") ? "heart" : nil)
            leftItems.append(.init(icon: icon, text: order))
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
