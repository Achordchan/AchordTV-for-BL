//
//  FilterChipHeaderView.swift
//  BilibiliLive
//

import SnapKit
import UIKit

/// 列表上方的一行筛选标签：排序、各筛选分组、搜索、重置。已改过的标签高亮。
/// 用于影视片库、搜索结果、收藏夹等页面，作为 FeedCollectionViewController 的自定义 header。
final class FilterChipHeaderView: UICollectionReusableView {
    struct Chip {
        enum Kind {
            case order
            case filter(field: String)
            /// 弹出文本输入，不是下拉选择，标题不带「▾」
            case search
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
        case .search, .reset:
            return chip.title
        case .order, .filter:
            return chip.title + " ▾"
        }
    }
}

extension FilterChipHeaderView: UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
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

extension UIViewController {
    /// 弹出单选列表，当前项打勾；选中当前项时不回调
    func presentPicker(title: String, options: [(value: String, name: String)], current: String, onPick: @escaping (String) -> Void) {
        let alert = UIAlertController(title: title, message: nil, preferredStyle: .actionSheet)
        for option in options {
            let isCurrent = option.value == current
            alert.addAction(UIAlertAction(title: isCurrent ? "✓ \(option.name)" : option.name, style: .default) { _ in
                guard !isCurrent else { return }
                onPick(option.value)
            })
        }
        alert.addAction(UIAlertAction(title: nil, style: .cancel))
        present(alert, animated: true)
    }
}
