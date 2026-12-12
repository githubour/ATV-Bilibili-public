//
//  BLOverlayView.swift
//  ATV-Bilibili
//
//  Created by bitxeno on 2025/11/24.
//

import SnapKit
import UIKit

class BLOverlayView: UIView {
    // MARK: - UI Elements

    var fontSize: CGFloat = 21

    private let gradientLayer: CAGradientLayer = {
        let layer = CAGradientLayer()
        // 透明 -> 黑色(60%透明度)
        layer.colors = [UIColor.clear.cgColor, UIColor.black.withAlphaComponent(0.6).cgColor]
        layer.locations = [0.0, 1.0]
        return layer
    }()

    private let leftStackView: UIStackView = {
        let stack = UIStackView()
        stack.axis = .horizontal
        stack.spacing = 12
        stack.alignment = .center
        return stack
    }()

    private let rightStackView: UIStackView = {
        let stack = UIStackView()
        stack.axis = .horizontal
        stack.spacing = 12
        stack.alignment = .center
        return stack
    }()

    private let badgeContainer: UIView = {
        let view = UIView()
        view.backgroundColor = .bilibiliPink
        view.layer.cornerRadius = 12
        view.layer.maskedCorners = [.layerMinXMaxYCorner]
        view.layer.masksToBounds = true
        view.isHidden = true
        return view
    }()

    private let badgeLabel: UILabel = {
        let label = UILabel()
        label.textColor = .white
        label.font = .systemFont(ofSize: 20, weight: .semibold)
        label.textAlignment = .center
        return label
    }()

    // MARK: - Init

    override init(frame: CGRect) {
        super.init(frame: frame)
        setupUI()
        setupConstraints()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - Lifecycle

    override func layoutSubviews() {
        super.layoutSubviews()
        // 渐变层高度（历史值 40，现随代码为 60）
        let gradientHeight: CGFloat = 60
        gradientLayer.frame = CGRect(
            x: 0,
            y: bounds.height - gradientHeight,
            width: bounds.width,
            height: gradientHeight
        )
    }

    // MARK: - Setup

    private func setupUI() {
        layer.addSublayer(gradientLayer)

        addSubview(leftStackView)
        addSubview(rightStackView)

        addSubview(badgeContainer)
        badgeContainer.addSubview(badgeLabel)
    }

    private func setupConstraints() {
        leftStackView.snp.makeConstraints { make in
            make.leading.equalToSuperview().offset(8)
            make.bottom.equalToSuperview().offset(-6)
        }

        rightStackView.snp.makeConstraints { make in
            make.trailing.equalToSuperview().offset(-8)
            make.bottom.equalToSuperview().offset(-6)
        }

        badgeContainer.snp.makeConstraints { make in
            make.top.equalToSuperview()
            make.trailing.equalToSuperview()
        }

        badgeLabel.snp.makeConstraints { make in
            make.edges.equalToSuperview().inset(UIEdgeInsets(top: 6, left: 10, bottom: 6, right: 10))
        }
    }

    // MARK: - Public API

    func configure(_ overlay: DisplayOverlay) {
        leftStackView.arrangedSubviews.forEach { $0.removeFromSuperview() }
        rightStackView.arrangedSubviews.forEach { $0.removeFromSuperview() }

        for item in overlay.leftItems {
            let itemView = createInfoItem(icon: item.icon, text: item.text)
            leftStackView.addArrangedSubview(itemView)
        }

        for item in overlay.rightItems {
            let itemView = createInfoItem(icon: item.icon, text: item.text)
            rightStackView.addArrangedSubview(itemView)
        }

        if let badgeText = overlay.badge?.text, !badgeText.isEmpty {
            badgeLabel.text = badgeText
            badgeContainer.isHidden = false
        } else {
            badgeContainer.isHidden = true
        }
        if let color = overlay.badge?.color {
            badgeContainer.backgroundColor = color
        }
    }

    // MARK: - Helper Methods

    private func createInfoItem(icon: String?, text: String) -> UIView {
        let container = UIView()

        let label = UILabel()
        label.textColor = .white
        label.font = .systemFont(ofSize: fontSize)
        label.text = text

        container.addSubview(label)

        if let iconName = icon {
            let config = UIImage.SymbolConfiguration(pointSize: 10, weight: .regular)
            let image = UIImage(systemName: iconName, withConfiguration: config)?
                .withTintColor(.white, renderingMode: .alwaysOriginal)
            let imageView = UIImageView(image: image)

            container.addSubview(imageView)

            imageView.snp.makeConstraints { make in
                make.leading.centerY.equalToSuperview()
                make.size.equalTo(fontSize)
            }

            label.snp.makeConstraints { make in
                make.leading.equalTo(imageView.snp.trailing).offset(2)
                make.trailing.top.bottom.equalToSuperview()
            }
        } else {
            // 无图标时，label直接填充整个容器
            label.snp.makeConstraints { make in
                make.edges.equalToSuperview()
            }
        }

        return container
    }
}
