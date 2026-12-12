//
//  WalletViews.swift
//  Pen&Pad Wallet
//

import UIKit

/// The largest side, at most `maximum` points, at which every art pixel of a square
/// pixel-art image covers a whole number of screen pixels, so its edges stay sharp.
func crispPixelArtSide(fitting maximum: CGFloat, artPixels: Int, scale: CGFloat) -> CGFloat {
    let blockPixels = max(1, floor(maximum * scale / CGFloat(artPixels)))
    return blockPixels * CGFloat(artPixels) / scale
}

/// A rounded card with the system's frosted material behind `content`.
func makeCard(containing content: UIView, padding: CGFloat = 16) -> UIView {
    let card = UIVisualEffectView(effect: UIBlurEffect(style: .systemMaterial))
    card.layer.cornerRadius = 26
    card.layer.cornerCurve = .continuous
    card.clipsToBounds = true
    content.translatesAutoresizingMaskIntoConstraints = false
    card.contentView.addSubview(content)
    NSLayoutConstraint.activate([
        content.topAnchor.constraint(equalTo: card.contentView.topAnchor, constant: padding),
        content.bottomAnchor.constraint(equalTo: card.contentView.bottomAnchor, constant: -padding),
        content.leadingAnchor.constraint(equalTo: card.contentView.leadingAnchor, constant: padding),
        content.trailingAnchor.constraint(equalTo: card.contentView.trailingAnchor, constant: -padding),
    ])
    return card
}

extension UIButton {
    /// A round icon button in the Liquid Glass style (iOS 26), or a grey one on earlier systems.
    static func glassIcon(systemName: String, accessibilityLabel: String, size: CGFloat = 44) -> UIButton {
        var configuration: UIButton.Configuration
        if #available(iOS 26.0, *) {
            configuration = .glass()
        } else {
            configuration = .gray()
        }
        configuration.image = UIImage(systemName: systemName,
                                      withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold))
        configuration.cornerStyle = .capsule
        let button = UIButton(configuration: configuration)
        button.accessibilityLabel = accessibilityLabel
        button.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: size),
            button.heightAnchor.constraint(equalToConstant: size),
        ])
        return button
    }
}

/// A rounded number field on a subtle fill, like the system's grouped inputs.
final class AmountTextField: UITextField {
    private let padding = UIEdgeInsets(top: 0, left: 12, bottom: 0, right: 12)

    override init(frame: CGRect) {
        super.init(frame: frame)
        borderStyle = .none
        backgroundColor = .tertiarySystemFill
        layer.cornerRadius = 12
        layer.cornerCurve = .continuous
        font = .monospacedDigitSystemFont(ofSize: 17, weight: .semibold)
        textAlignment = .right
        keyboardType = .numberPad
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func textRect(forBounds bounds: CGRect) -> CGRect {
        return bounds.inset(by: padding)
    }

    override func editingRect(forBounds bounds: CGRect) -> CGRect {
        return bounds.inset(by: padding)
    }

    override func placeholderRect(forBounds bounds: CGRect) -> CGRect {
        return bounds.inset(by: padding)
    }
}

/// One wallet line: coin, how many the player has, an amount field and −/+ buttons.
final class CoinRowView: UIView, UITextFieldDelegate {

    let coin: Coin
    /// Called with a positive amount for Add, a negative one for Subtract.
    /// Return false if the change was refused, to keep the entered amount.
    var onChange: ((Coin, Int) -> Bool)?
    /// Called with the entered amount when the player wants to send coins to another device.
    var onSend: ((Coin, Int) -> Void)?

    private let icon = UIImageView()
    private let amountLabel = UILabel()
    private let field = AmountTextField()
    private var iconSize: NSLayoutConstraint!

    /// At most a million coins at once.
    private let maxDigits = 6

    init(coin: Coin) {
        self.coin = coin
        super.init(frame: .zero)

        icon.image = coin.image
        icon.contentMode = .scaleAspectFit
        icon.translatesAutoresizingMaskIntoConstraints = false
        iconSize = icon.widthAnchor.constraint(equalToConstant: 28)

        let nameLabel = UILabel()
        nameLabel.text = coin.name
        nameLabel.font = .preferredFont(forTextStyle: .subheadline)
        nameLabel.textColor = .secondaryLabel
        amountLabel.font = .monospacedDigitSystemFont(ofSize: 22, weight: .bold)
        amountLabel.textColor = .label
        amountLabel.adjustsFontSizeToFitWidth = true
        amountLabel.minimumScaleFactor = 0.5
        let labels = UIStackView(arrangedSubviews: [nameLabel, amountLabel])
        labels.axis = .vertical
        labels.setContentHuggingPriority(.defaultLow, for: .horizontal)
        labels.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        field.placeholder = "1"
        field.delegate = self
        field.accessibilityLabel = String(format: NSLocalizedString("Amount of %@", comment: ""), coin.name)
        field.inputAccessoryView = makeKeyboardToolbar()
        field.translatesAutoresizingMaskIntoConstraints = false

        // One ± button; tapping it asks whether to add or subtract the entered amount.
        let change = UIButton.glassIcon(
            systemName: "plusminus",
            accessibilityLabel: String(format: NSLocalizedString("Add or Subtract %@", comment: ""), coin.name))
        change.menu = UIMenu(title: "", children: [
            UIAction(title: NSLocalizedString("Add", comment: ""), image: UIImage(systemName: "plus")) { [weak self] _ in
                self?.submit(sign: 1)
            },
            UIAction(title: NSLocalizedString("Subtract", comment: ""), image: UIImage(systemName: "minus")) { [weak self] _ in
                self?.submit(sign: -1)
            },
        ])
        change.showsMenuAsPrimaryAction = true
        if #available(iOS 16.0, *) {
            change.preferredMenuElementOrder = .fixed
        }

        let send = UIButton.glassIcon(
            systemName: "paperplane",
            accessibilityLabel: String(format: NSLocalizedString("Send %@ to Device", comment: ""), coin.name))
        send.addTarget(self, action: #selector(sendTapped), for: .touchUpInside)

        let row = UIStackView(arrangedSubviews: [icon, labels, field, change, send])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 8
        row.setCustomSpacing(12, after: icon)
        row.setCustomSpacing(10, after: field)
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)

        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor),
            row.bottomAnchor.constraint(equalTo: bottomAnchor),
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
            iconSize,
            icon.heightAnchor.constraint(equalTo: icon.widthAnchor),
            field.widthAnchor.constraint(equalToConstant: 84),
            field.heightAnchor.constraint(equalToConstant: 44),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        // Size the pixel-art coin so each art pixel is a whole number of screen pixels.
        iconSize.constant = crispPixelArtSide(fitting: 30, artPixels: Coin.artPixels, scale: traitCollection.displayScale)
    }

    func setAmount(_ amount: Int) {
        amountLabel.text = Wallet.format(amount)
        accessibilityValue = amountLabel.text
    }

    /// The entered amount; an empty field counts as 1, so a quick tap moves a single coin.
    private var enteredAmount: Int? {
        let text = field.text ?? ""
        let amount = text.isEmpty ? 1 : (Int(text) ?? 0)
        return amount > 0 ? amount : nil
    }

    private func submit(sign: Int) {
        guard let amount = enteredAmount else { return }
        if onChange?(coin, sign * amount) == true {
            clearAmount()
        }
    }

    @objc private func sendTapped() {
        field.resignFirstResponder()
        guard let amount = enteredAmount else { return }
        onSend?(coin, amount)
    }

    func clearAmount() {
        field.text = nil
    }

    private func makeKeyboardToolbar() -> UIToolbar {
        let toolbar = UIToolbar(frame: CGRect(x: 0, y: 0, width: 320, height: 44))
        toolbar.items = [
            UIBarButtonItem(barButtonSystemItem: .flexibleSpace, target: nil, action: nil),
            UIBarButtonItem(title: NSLocalizedString("Done", comment: ""), style: .done,
                            target: field, action: #selector(UIResponder.resignFirstResponder)),
        ]
        toolbar.sizeToFit()
        return toolbar
    }

    // Digits only, limited length (also for pasted text).
    func textField(_ textField: UITextField, shouldChangeCharactersIn range: NSRange, replacementString string: String) -> Bool {
        guard string.allSatisfy({ $0.isASCII && $0.isNumber }) else { return false }
        let current = (textField.text ?? "") as NSString
        return current.replacingCharacters(in: range, with: string).count <= maxDigits
    }
}

/// An inventory slot: a rounded tile with the item picture and, for stacks, a count badge,
/// with the item's caption below.
final class InventorySlotCell: UICollectionViewCell {
    static let reuseIdentifier = "InventorySlot"
    /// Height of the caption line below the square tile.
    static let captionHeight: CGFloat = 16

    /// The square tile, in the cell's coordinates (for drag and menu previews).
    var tileFrame: CGRect {
        return CGRect(x: 0, y: 0, width: bounds.width, height: bounds.width)
    }

    /// Shows the item's menu when the slot is tapped (see `showMenu(_:)`). It lies behind the
    /// tile, so it never receives touches itself: long press and drag stay with the collection view.
    private let menuButton = UIButton(type: .custom)

    private let tile = UIView()
    private let captionLabel = UILabel()
    private let imageView = UIImageView()
    private let countLabel = UILabel()
    private var isPixelArt = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        menuButton.showsMenuAsPrimaryAction = true
        menuButton.isAccessibilityElement = false
        contentView.addSubview(menuButton)

        tile.backgroundColor = .tertiarySystemFill
        tile.layer.cornerRadius = 12
        tile.layer.cornerCurve = .continuous
        contentView.addSubview(tile)

        imageView.clipsToBounds = true
        imageView.layer.cornerCurve = .continuous
        contentView.addSubview(imageView)

        countLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .bold)
        countLabel.textColor = .white
        countLabel.textAlignment = .center
        countLabel.backgroundColor = UIColor(white: 0, alpha: 0.6)
        countLabel.clipsToBounds = true
        contentView.addSubview(countLabel)

        captionLabel.font = .systemFont(ofSize: 11, weight: .medium)
        captionLabel.textColor = .secondaryLabel
        captionLabel.textAlignment = .center
        captionLabel.lineBreakMode = .byTruncatingTail
        contentView.addSubview(captionLabel)

        isAccessibilityElement = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(item: InventoryItem?, image: UIImage?) {
        imageView.image = image
        if case .predefined? = item?.content {
            isPixelArt = true
            imageView.contentMode = .scaleAspectFit
        } else {
            isPixelArt = false
            imageView.contentMode = .scaleAspectFill
        }
        let count = item?.count ?? 0
        countLabel.text = count > 1 ? String(count) : nil
        countLabel.isHidden = count <= 1
        captionLabel.text = item?.name
        if let item = item {
            accessibilityLabel = item.name
            accessibilityValue = count > 1 ? String(count) : nil
            accessibilityHint = NSLocalizedString("Tap for actions, touch and hold to move", comment: "")
        } else {
            accessibilityLabel = NSLocalizedString("Empty slot", comment: "")
            accessibilityValue = nil
            accessibilityHint = NSLocalizedString("Adds an item", comment: "")
        }
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let bounds = tileFrame
        menuButton.frame = bounds
        tile.frame = bounds
        captionLabel.frame = CGRect(x: -2, y: bounds.maxY + 2, width: bounds.width + 4,
                                    height: InventorySlotCell.captionHeight - 2)
        if isPixelArt {
            // Whole screen pixels per art pixel, placed on the pixel grid, so edges stay sharp.
            let scale = traitCollection.displayScale
            let side = crispPixelArtSide(fitting: bounds.width - 12, artPixels: PredefinedItem.artPixels, scale: scale)
            let origin = CGPoint(x: ((bounds.width - side) / 2 * scale).rounded() / scale,
                                 y: ((bounds.height - side) / 2 * scale).rounded() / scale)
            imageView.frame = CGRect(origin: origin, size: CGSize(width: side, height: side))
            imageView.layer.cornerRadius = 0
        } else {
            imageView.frame = bounds.insetBy(dx: 3, dy: 3)
            imageView.layer.cornerRadius = 9
        }
        countLabel.sizeToFit()
        let badgeHeight: CGFloat = 16
        let badgeWidth = max(badgeHeight, countLabel.bounds.width + 8)
        countLabel.frame = CGRect(x: bounds.width - badgeWidth - 3, y: bounds.height - badgeHeight - 3,
                                  width: badgeWidth, height: badgeHeight)
        countLabel.layer.cornerRadius = badgeHeight / 2
    }

    override var isHighlighted: Bool {
        didSet {
            UIView.animate(withDuration: 0.15) {
                self.tile.backgroundColor = self.isHighlighted ? .secondarySystemFill : .tertiarySystemFill
                self.contentView.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.94, y: 0.94) : .identity
            }
        }
    }

    /// Opens `menu` anchored on this slot, the same menu a long press shows.
    @available(iOS 17.4, *)
    func showMenu(_ menu: UIMenu) {
        menuButton.menu = menu
        menuButton.performPrimaryAction()
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        menuButton.menu = nil
        configure(item: nil, image: nil)
    }
}

/// The inventory grid: as many square slots per row as fit (each at least
/// `minimumSlotSize` wide), sized from the collection view's own width whenever it changes.
/// Every slot is placed by its index, so a partly filled last row starts at the left
/// (a plain flow layout centres a lone cell) and all columns line up.
final class InventoryGridLayout: UICollectionViewFlowLayout {
    var minimumSlotSize: CGFloat = 48 {
        didSet { invalidateLayout() }
    }
    /// Extra height below each square, for the caption.
    var captionHeight: CGFloat = 0 {
        didSet { invalidateLayout() }
    }
    private(set) var columns = 1

    override func prepare() {
        if let width = collectionView?.bounds.width, width > 0 {
            let spacing = minimumInteritemSpacing
            columns = max(5, Int((width + spacing) / (minimumSlotSize + spacing)))
            let side = floor((width - spacing * CGFloat(columns - 1)) / CGFloat(columns))
            let size = CGSize(width: side, height: side + captionHeight)
            if itemSize != size {
                itemSize = size
            }
        }
        super.prepare()
    }

    override func shouldInvalidateLayout(forBoundsChange newBounds: CGRect) -> Bool {
        return newBounds.width != collectionView?.bounds.width
    }

    override func layoutAttributesForElements(in rect: CGRect) -> [UICollectionViewLayoutAttributes]? {
        return super.layoutAttributesForElements(in: rect)?.map(aligned)
    }

    override func layoutAttributesForItem(at indexPath: IndexPath) -> UICollectionViewLayoutAttributes? {
        return super.layoutAttributesForItem(at: indexPath).map(aligned)
    }

    private func aligned(_ attributes: UICollectionViewLayoutAttributes) -> UICollectionViewLayoutAttributes {
        guard attributes.representedElementCategory == .cell,
              columns > 1,
              let width = collectionView?.bounds.width,
              let copy = attributes.copy() as? UICollectionViewLayoutAttributes else {
            return attributes
        }
        // Spread the leftover width evenly, exactly as in full rows.
        let spacing = (width - sectionInset.left - sectionInset.right - itemSize.width * CGFloat(columns)) / CGFloat(columns - 1)
        let column = CGFloat(attributes.indexPath.item % columns)
        copy.frame.origin.x = sectionInset.left + column * (itemSize.width + spacing)
        return copy
    }
}

/// A non-scrolling collection view that is exactly as tall as its content, so Auto Layout
/// (here: the inventory card) grows and shrinks with the number of rows.
final class SelfSizingCollectionView: UICollectionView {
    override var intrinsicContentSize: CGSize {
        return CGSize(width: UIView.noIntrinsicMetric, height: collectionViewLayout.collectionViewContentSize.height)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // The content height is only known once the layout has seen the real width;
        // when it differs from the current height, ask Auto Layout for another pass.
        if abs(bounds.height - intrinsicContentSize.height) > 0.5 {
            invalidateIntrinsicContentSize()
        }
    }

    override func reloadData() {
        super.reloadData()
        setNeedsLayout()
    }
}
