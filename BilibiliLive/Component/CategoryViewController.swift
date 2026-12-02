//
//  CategoryViewController.swift
//  BilibiliLive
//
//  Created by yicheng on 2023/2/26.
//
//  带分类的页面（排行榜、影视、直播、收藏）：导航栏下方一行横向分类条，下面是当前分类的内容。
//

import Foundation
import SnapKit
import UIKit

class CategoryViewController: UIViewController, BLTabBarContentVCProtocol {
    struct CategoryDisplayModel {
        let title: String
        let contentVC: UIViewController
        var autoSelect: Bool? = true
    }

    var typeCollectionView: UICollectionView!
    var categories = [CategoryDisplayModel]()
    let contentView = UIView()
    weak var currentViewController: UIViewController?

    /// 当前打开的分类
    private(set) var selectedIndex = 0
    /// 焦点是否在分类条里
    private var barHasFocus = false
    /// 覆盖整个分类条的落点：从内容区按上时，即使正上方是空白（标签只占左边一段）也能进入分类条
    private let barFocusGuide = UIFocusGuide()
    /// 从外面进入分类条时，把焦点改落到当前分类上
    private var redirectFocusToSelected = false
    /// 焦点在分类条里时收到的新分类，等焦点离开分类条再换上
    private var pendingCategories: [CategoryDisplayModel]?

    private static let barHeight: CGFloat = 96
    private static let chipHeight: CGFloat = 60

    override func viewDidLoad() {
        super.viewDidLoad()
        if categories.isEmpty {
        } else {
            initTypeCollectionView()
        }
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        updateBarInsets()
    }

    func initTypeCollectionView() {
        if typeCollectionView != nil {
            return
        }
        let layout = UICollectionViewFlowLayout()
        layout.scrollDirection = .horizontal
        layout.minimumLineSpacing = 16
        typeCollectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        typeCollectionView.register(CategoryChipCell.self, forCellWithReuseIdentifier: CategoryChipCell.reuseID)
        typeCollectionView.backgroundColor = .clear
        typeCollectionView.clipsToBounds = false
        typeCollectionView.showsHorizontalScrollIndicator = false
        typeCollectionView.contentInsetAdjustmentBehavior = .never
        typeCollectionView.remembersLastFocusedIndexPath = false
        typeCollectionView.dataSource = self
        typeCollectionView.delegate = self
        view.addSubview(typeCollectionView)
        typeCollectionView.snp.makeConstraints { make in
            make.top.equalTo(view.safeAreaLayoutGuide.snp.top)
            make.leading.trailing.equalToSuperview()
            make.height.equalTo(Self.barHeight)
        }

        view.addLayoutGuide(barFocusGuide)
        barFocusGuide.snp.makeConstraints { make in
            make.edges.equalTo(typeCollectionView)
        }
        barFocusGuide.preferredFocusEnvironments = [typeCollectionView]

        view.addSubview(contentView)
        contentView.snp.makeConstraints { make in
            make.top.equalTo(typeCollectionView.snp.bottom)
            make.leading.trailing.bottom.equalToSuperview()
        }
        updateBarInsets()
        select(index: 0)
    }

    override var preferredFocusEnvironments: [UIFocusEnvironment] {
        if redirectFocusToSelected, let typeCollectionView {
            return [typeCollectionView]
        }
        return super.preferredFocusEnvironments
    }

    func setViewController(vc: UIViewController) {
        currentViewController?.willMove(toParent: nil)
        currentViewController?.view.removeFromSuperview()
        currentViewController?.removeFromParent()
        currentViewController = vc
        addChild(vc)
        contentView.addSubview(vc.view)
        vc.view.makeConstraintsToBindToSuperview()
        vc.didMove(toParent: self)
    }

    func reloadData() {
        (currentViewController as? BLTabBarContentVCProtocol)?.reloadData()
    }

    /// 页面加载后替换分类（如直播分区树从接口拿到后）。当前打开的内容页保持选中、不重建，
    /// 新列表里没有它时把它留在原位置。焦点在分类条里时先记下，等焦点离开分类条再换，
    /// 避免刷新分类条时焦点跳到别的标签上。
    func updateCategories(_ newCategories: [CategoryDisplayModel]) {
        guard let typeCollectionView else {
            categories = newCategories
            if isViewLoaded, !newCategories.isEmpty {
                initTypeCollectionView()
            }
            return
        }
        if barHasFocus {
            pendingCategories = newCategories
            return
        }
        pendingCategories = nil
        var updated = newCategories
        var newIndex = 0
        if categories.indices.contains(selectedIndex) {
            let current = categories[selectedIndex]
            if let index = updated.firstIndex(where: { $0.contentVC === current.contentVC }) {
                newIndex = index
            } else {
                // 正在看的分类不在新列表里：留在原位置，不把当前页面换掉
                newIndex = min(selectedIndex, updated.count)
                updated.insert(current, at: newIndex)
            }
        }
        guard updated.indices.contains(newIndex) else { return }
        categories = updated
        selectedIndex = newIndex
        typeCollectionView.reloadData()
    }

    // MARK: - Private

    private func select(index: Int) {
        guard categories.indices.contains(index) else { return }
        selectedIndex = index
        for case let cell as CategoryChipCell in typeCollectionView.visibleCells {
            guard let indexPath = typeCollectionView.indexPath(for: cell) else { continue }
            cell.isCurrent = indexPath.item == index
        }
        setViewController(vc: categories[index].contentVC)
    }

    /// 标签左边与下方视频卡片对齐
    private func updateBarInsets() {
        guard let layout = typeCollectionView?.collectionViewLayout as? UICollectionViewFlowLayout else { return }
        let itemInset: CGFloat = Settings.displayStyle == .large ? 35 : 30
        let inset = UIEdgeInsets(top: 0,
                                 left: view.safeAreaInsets.left + itemInset,
                                 bottom: 0,
                                 right: view.safeAreaInsets.right + itemInset)
        guard layout.sectionInset != inset else { return }
        layout.sectionInset = inset
        layout.invalidateLayout()
    }
}

extension CategoryViewController: UICollectionViewDataSource {
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        return categories.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: CategoryChipCell.reuseID, for: indexPath) as! CategoryChipCell
        cell.title = categories[indexPath.item].title
        cell.isCurrent = indexPath.item == selectedIndex
        return cell
    }
}

extension CategoryViewController: UICollectionViewDelegateFlowLayout {
    func collectionView(_ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout, sizeForItemAt indexPath: IndexPath) -> CGSize {
        CGSize(width: CategoryChipCell.width(for: categories[indexPath.item].title), height: Self.chipHeight)
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard indexPath.item != selectedIndex else { return }
        select(index: indexPath.item)
    }

    func collectionView(_ collectionView: UICollectionView, shouldUpdateFocusIn context: UICollectionViewFocusUpdateContext) -> Bool {
        // 从内容区进入分类条、落点又不是当前分类：拦下这次移动，改为聚焦当前分类。
        // 只处理来自本页内部的焦点：`setNeedsFocusUpdate()` 只在本页包含当前焦点时生效，
        // 从导航栏下来时焦点在本页之外，拦下后无法改道，会卡在导航栏，所以照常放行。
        guard !redirectFocusToSelected,
              context.previouslyFocusedIndexPath == nil,
              let previous = context.previouslyFocusedView,
              previous.isDescendant(of: view),
              let next = context.nextFocusedIndexPath,
              next.item != selectedIndex,
              categories.indices.contains(selectedIndex)
        else { return true }
        redirectFocusToSelected = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.setNeedsFocusUpdate()
            self.updateFocusIfNeeded()
            self.redirectFocusToSelected = false
        }
        return false
    }

    func indexPathForPreferredFocusedView(in collectionView: UICollectionView) -> IndexPath? {
        categories.indices.contains(selectedIndex) ? IndexPath(item: selectedIndex, section: 0) : nil
    }

    func collectionView(_ collectionView: UICollectionView, didUpdateFocusIn context: UICollectionViewFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        let focusInBar = context.nextFocusedIndexPath != nil
        if focusInBar != barHasFocus {
            barHasFocus = focusInBar
            // 焦点在分类条里时关掉引导，否则左右移动会被拉回当前分类
            barFocusGuide.isEnabled = !focusInBar
            if !focusInBar, pendingCategories != nil {
                // 焦点在这次更新结束后才真正离开，等下一轮再刷新分类条
                DispatchQueue.main.async { [weak self] in
                    guard let self, !self.barHasFocus, let pending = self.pendingCategories else { return }
                    self.updateCategories(pending)
                }
            }
        }

        guard Settings.sideMenuAutoSelectChange,
              let nextFocusedIndexPath = context.nextFocusedIndexPath,
              categories.indices.contains(nextFocusedIndexPath.item),
              nextFocusedIndexPath.item != selectedIndex,
              categories[nextFocusedIndexPath.item].autoSelect != false
        else { return }
        select(index: nextFocusedIndexPath.item)
    }
}

/// 分类条里的一个标签：当前分类是玻璃底 + 粗体，其余只有文字；聚焦时白底黑字并放大
final class CategoryChipCell: UICollectionViewCell {
    static let reuseID = "CategoryChipCell"

    private static let horizontalPadding: CGFloat = 30

    static func width(for title: String) -> CGFloat {
        let textWidth = (title as NSString).size(withAttributes: [.font: BLFont.listItemEmphasized]).width
        return ceil(textWidth) + horizontalPadding * 2
    }

    var title: String = "" {
        didSet { label.text = title }
    }

    var isCurrent = false {
        didSet {
            guard oldValue != isCurrent else { return }
            updateAppearance()
        }
    }

    private let glass = BLGlass.makeView(cornerRadius: 30)
    private let focusFill = UIView()
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.addSubview(glass)
        glass.snp.makeConstraints { make in
            make.edges.equalToSuperview()
        }
        focusFill.backgroundColor = BLGlass.Color.focusedFill
        focusFill.layer.cornerCurve = .continuous
        contentView.addSubview(focusFill)
        focusFill.snp.makeConstraints { make in
            make.edges.equalToSuperview()
        }

        label.textAlignment = .center
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.8
        contentView.addSubview(label)
        label.snp.makeConstraints { make in
            make.centerY.equalToSuperview()
            make.leading.trailing.equalToSuperview().inset(Self.horizontalPadding / 2)
        }

        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOffset = CGSize(width: 0, height: 10)
        layer.shadowRadius = 14
        updateAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let radius = bounds.height / 2
        glass.layer.cornerRadius = radius
        focusFill.layer.cornerRadius = radius
    }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        coordinator.addCoordinatedAnimations { [weak self] in
            self?.updateAppearance()
        }
    }

    private func updateAppearance() {
        label.font = isCurrent || isFocused ? BLFont.listItemEmphasized : BLFont.listItem
        if isFocused {
            focusFill.alpha = 1
            glass.alpha = 0
            label.textColor = BLGlass.Color.focusedText
            transform = CGAffineTransform(scaleX: 1.1, y: 1.1)
            layer.shadowOpacity = 0.3
        } else {
            focusFill.alpha = 0
            glass.alpha = isCurrent ? 1 : 0
            // 当前分类在玻璃上（固定深色）；其余直接在页面背景上，跟随系统深浅色
            label.textColor = isCurrent ? BLGlass.Color.text : BLGlass.Color.pageSecondaryText
            transform = .identity
            layer.shadowOpacity = 0
        }
    }
}
