//
//  WalletViewController.swift
//  Pen&Pad Wallet
//

import UIKit
import PhotosUI

/// The main screen: the coin wallet on top, the inventory grid below.
class WalletViewController: UIViewController {

    private let wallet = Wallet()
    private let inventory = Inventory()
    private let transfers = ItemTransferService()
    /// The empty slot a picture from the library should go into, while the picker is open.
    private var photoTargetSlot: Int?

    private let scrollView = UIScrollView()
    private var coinRows: [CoinRowView] = []
    private let totalLabel = UILabel()

    private let gridLayout = InventoryGridLayout()
    private lazy var collectionView = SelfSizingCollectionView(frame: .zero, collectionViewLayout: gridLayout)

    private let slotSpacing: CGFloat = 8

    override func viewDidLoad() {
        super.viewDidLoad()
        title = NSLocalizedString("Pen&Pad Wallet", comment: "")
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: NSLocalizedString("Menu", comment: ""),
            image: UIImage(systemName: "ellipsis.circle"),
            primaryAction: nil,
            menu: makeMainMenu())
        view.backgroundColor = .black

        let background = UIImageView(image: UIImage(named: "trianglify"))
        background.contentMode = .scaleAspectFill
        background.clipsToBounds = true
        background.frame = view.bounds
        background.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(background)

        scrollView.alwaysBounceVertical = true
        scrollView.keyboardDismissMode = .interactive
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scrollView)

        let tap = UITapGestureRecognizer(target: self, action: #selector(dismissKeyboard))
        tap.cancelsTouchesInView = false
        scrollView.addGestureRecognizer(tap)

        let content = UIStackView(arrangedSubviews: [makeWalletPanel(), makeInventoryPanel()])
        content.axis = .vertical
        content.spacing = 16
        content.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(content)

        let safe = view.safeAreaLayoutGuide
        let contentGuide = scrollView.contentLayoutGuide
        let fullWidth = content.widthAnchor.constraint(equalTo: safe.widthAnchor, constant: -32)
        fullWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),

            contentGuide.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor),
            content.topAnchor.constraint(equalTo: contentGuide.topAnchor, constant: 16),
            content.bottomAnchor.constraint(equalTo: contentGuide.bottomAnchor, constant: -16),
            content.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            content.widthAnchor.constraint(lessThanOrEqualToConstant: 640),
            fullWidth,
        ])

        updateWallet()

        // Be visible to nearby players who want to send an item, while the app is open.
        transfers.delegate = self
        transfers.startAdvertising()
        NotificationCenter.default.addObserver(self, selector: #selector(appDidEnterBackground),
                                               name: UIApplication.didEnterBackgroundNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(appWillEnterForeground),
                                               name: UIApplication.willEnterForegroundNotification, object: nil)
    }

    @objc private func appDidEnterBackground() {
        transfers.stopAdvertising()
    }

    @objc private func appWillEnterForeground() {
        transfers.startAdvertising()
    }

    @objc private func dismissKeyboard() {
        view.endEditing(true)
    }

    // MARK: - Wallet

    private func makeWalletPanel() -> UIView {
        let stack = UIStackView(arrangedSubviews: [makeHeaderLabel(NSLocalizedString("Wallet", comment: ""))])
        stack.axis = .vertical
        stack.spacing = 14
        for coin in Coin.allCases {
            let row = CoinRowView(coin: coin)
            row.onChange = { [weak self] coin, delta in
                return self?.changeWallet(coin: coin, by: delta) ?? false
            }
            row.onSend = { [weak self] coin, amount in
                self?.send(amount, of: coin)
            }
            coinRows.append(row)
            stack.addArrangedSubview(row)
        }
        totalLabel.font = .preferredFont(forTextStyle: .footnote)
        totalLabel.textColor = .secondaryLabel
        totalLabel.numberOfLines = 0
        stack.addArrangedSubview(totalLabel)
        let infoLabel = UILabel()
        infoLabel.text = NSLocalizedString("1 gold = 10 silver = 100 copper", comment: "")
        infoLabel.font = .preferredFont(forTextStyle: .footnote)
        infoLabel.textColor = .secondaryLabel
        infoLabel.numberOfLines = 0
        stack.addArrangedSubview(infoLabel)
        return makeCard(containing: stack)
    }

    private func changeWallet(coin: Coin, by delta: Int) -> Bool {
        if delta >= 0 {
            wallet.add(delta, of: coin)
        } else if !wallet.remove(-delta, of: coin) {
            showNotEnoughMoney()
            return false
        }
        updateWallet()
        return true
    }

    private func showNotEnoughMoney() {
        let alert = UIAlertController(
            title: NSLocalizedString("Not Enough Money", comment: ""),
            message: String(format: NSLocalizedString("The wallet only holds %@.", comment: ""), wallet.summary),
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: NSLocalizedString("OK", comment: ""), style: .cancel, handler: nil))
        present(alert, animated: true, completion: nil)
    }

    private func updateWallet() {
        for row in coinRows {
            row.setAmount(wallet.amount(of: row.coin))
        }
        totalLabel.text = String(format: NSLocalizedString("Total: %@ copper", comment: ""),
                                 Wallet.format(wallet.totalCopper))
    }

    // MARK: - Inventory

    private func makeInventoryPanel() -> UIView {
        let addButton = UIButton.glassIcon(systemName: "plus",
                                           accessibilityLabel: NSLocalizedString("Add Item", comment: ""))
        addButton.menu = makeAddMenu()
        addButton.showsMenuAsPrimaryAction = true
        if #available(iOS 16.0, *) {
            addButton.preferredMenuElementOrder = .fixed
        }

        let header = UIStackView(arrangedSubviews: [makeHeaderLabel(NSLocalizedString("Inventory", comment: "")), addButton])
        header.alignment = .center

        gridLayout.minimumInteritemSpacing = slotSpacing
        gridLayout.minimumLineSpacing = slotSpacing
        collectionView.backgroundColor = .clear
        collectionView.isScrollEnabled = false
        collectionView.dataSource = self
        collectionView.delegate = self
        // Long press lifts an item: drag it to reorder, or let go to get its menu.
        collectionView.dragInteractionEnabled = true
        collectionView.dragDelegate = self
        collectionView.dropDelegate = self
        collectionView.register(InventorySlotCell.self, forCellWithReuseIdentifier: InventorySlotCell.reuseIdentifier)
        gridLayout.captionHeight = InventorySlotCell.captionHeight

        let stack = UIStackView(arrangedSubviews: [header, collectionView])
        stack.axis = .vertical
        stack.spacing = 12
        return makeCard(containing: stack)
    }

    /// One cell per slot of the configured inventory size.
    private var slotCount: Int {
        return inventory.capacity
    }

    /// The item in the slot shown at `indexPath`, if the slot isn't empty.
    private func item(at indexPath: IndexPath) -> InventoryItem? {
        return inventory.index(ofSlot: indexPath.item).map { inventory.items[$0] }
    }

    private func inventoryChanged() {
        collectionView.reloadData()
        view.setNeedsLayout()
    }

    private func makeAddMenu() -> UIMenu {
        let items = PredefinedItem.allCases.map { item in
            UIAction(title: item.name, image: item.image?.withRenderingMode(.alwaysOriginal)) { [weak self] _ in
                self?.add(item)
            }
        }
        let photo = UIAction(title: NSLocalizedString("Picture from Library…", comment: ""),
                             image: UIImage(systemName: "photo")) { [weak self] _ in
            self?.pickPhoto()
        }
        return UIMenu(title: "", children: items + [UIMenu(title: "", options: .displayInline, children: [photo])])
    }

    /// The same choices as the + menu, as a sheet, for taps on an empty slot;
    /// the new item goes into that slot.
    private func showAddSheet(from sourceView: UIView, slot: Int) {
        let sheet = UIAlertController(title: NSLocalizedString("Add Item", comment: ""),
                                      message: nil, preferredStyle: .actionSheet)
        for item in PredefinedItem.allCases {
            sheet.addAction(UIAlertAction(title: item.name, style: .default) { [weak self] _ in
                self?.add(item, inSlot: slot)
            })
        }
        sheet.addAction(UIAlertAction(title: NSLocalizedString("Picture from Library…", comment: ""), style: .default) { [weak self] _ in
            self?.pickPhoto(inSlot: slot)
        })
        sheet.addAction(UIAlertAction(title: NSLocalizedString("Cancel", comment: ""), style: .cancel, handler: nil))
        sheet.popoverPresentationController?.sourceView = sourceView
        sheet.popoverPresentationController?.sourceRect = sourceView.bounds
        present(sheet, animated: true, completion: nil)
    }

    /// Lets the player rename a slot. An empty name goes back to the item's default name.
    private func rename(itemWithID id: UUID) {
        guard let index = inventory.index(of: id) else { return }
        let item = inventory.items[index]
        let alert = UIAlertController(title: NSLocalizedString("Rename", comment: ""),
                                      message: nil, preferredStyle: .alert)
        alert.addTextField { field in
            field.text = item.caption
            field.placeholder = item.defaultName
            field.clearButtonMode = .whileEditing
            field.autocapitalizationType = .sentences
            field.returnKeyType = .done
        }
        alert.addAction(UIAlertAction(title: NSLocalizedString("Cancel", comment: ""), style: .cancel, handler: nil))
        alert.addAction(UIAlertAction(title: NSLocalizedString("Save", comment: ""), style: .default) { [weak self, weak alert] _ in
            let caption = alert?.textFields?.first?.text
            self?.updateInventory(itemID: id) { try $0.setCaption(caption, at: $1) }
        })
        alert.preferredAction = alert.actions.last
        present(alert, animated: true, completion: nil)
    }

    /// Asks for an exact amount, 1…`Inventory.maxStack`.
    private func setAmount(ofItemWithID id: UUID) {
        guard let index = inventory.index(of: id) else { return }
        let item = inventory.items[index]
        let alert = UIAlertController(
            title: NSLocalizedString("Set Amount", comment: ""),
            message: String(format: NSLocalizedString("%@ · 1–%d", comment: ""), item.name, Inventory.maxStack),
            preferredStyle: .alert)
        alert.addTextField { field in
            field.keyboardType = .numberPad
            field.text = String(item.count)
            field.clearButtonMode = .whileEditing
        }
        alert.addAction(UIAlertAction(title: NSLocalizedString("Cancel", comment: ""), style: .cancel, handler: nil))
        alert.addAction(UIAlertAction(title: NSLocalizedString("Save", comment: ""), style: .default) { [weak self, weak alert] _ in
            guard let self = self else { return }
            guard let amount = Int(alert?.textFields?.first?.text ?? ""), (1...Inventory.maxStack).contains(amount) else {
                let invalid = UIAlertController(
                    title: NSLocalizedString("Invalid Amount", comment: ""),
                    message: String(format: NSLocalizedString("Please enter a number from 1 to %d.", comment: ""), Inventory.maxStack),
                    preferredStyle: .alert)
                invalid.addAction(UIAlertAction(title: NSLocalizedString("OK", comment: ""), style: .cancel, handler: nil))
                self.present(invalid, animated: true, completion: nil)
                return
            }
            self.updateInventory(itemID: id) { try $0.setCount(amount, at: $1) }
        })
        alert.preferredAction = alert.actions.last
        present(alert, animated: true, completion: nil)
    }

    /// One thing the player can do with an inventory item.
    private struct ItemAction {
        let title: String
        let systemImage: String
        var isDestructive = false
        let perform: () -> Void
    }

    /// The actions for `item`, in groups; shared by the tap sheet and the long-press menu.
    private func itemActions(for item: InventoryItem) -> [[ItemAction]] {
        let id = item.id
        let rename = ItemAction(title: NSLocalizedString("Rename…", comment: ""), systemImage: "pencil") { [weak self] in
            self?.rename(itemWithID: id)
        }

        var amount: [ItemAction] = []
        if item.count < Inventory.maxStack {
            amount.append(ItemAction(title: NSLocalizedString("Add 1", comment: ""), systemImage: "plus") { [weak self] in
                self?.updateInventory(itemID: id) { try $0.increment(at: $1) }
            })
        }
        if item.count > 1 {
            amount.append(ItemAction(title: NSLocalizedString("Remove 1", comment: ""), systemImage: "minus") { [weak self] in
                self?.updateInventory(itemID: id) { try $0.decrement(at: $1) }
            })
        }
        amount.append(ItemAction(title: NSLocalizedString("Set Amount…", comment: ""), systemImage: "number") { [weak self] in
            self?.setAmount(ofItemWithID: id)
        })

        let removeTitle = item.count > 1
            ? NSLocalizedString("Remove All", comment: "")
            : NSLocalizedString("Remove", comment: "")
        let remove = ItemAction(title: removeTitle, systemImage: "trash", isDestructive: true) { [weak self] in
            self?.confirmRemoval(ofItemWithID: id)
        }
        let send = ItemAction(title: NSLocalizedString("Send to Device…", comment: ""), systemImage: "paperplane") { [weak self] in
            self?.send(itemWithID: id)
        }
        return [[rename], amount, [send], [remove]]
    }

    /// Asks before clearing a slot, since removed items (and pictures) can't be brought back.
    private func confirmRemoval(ofItemWithID id: UUID) {
        guard let index = inventory.index(of: id) else { return }
        let item = inventory.items[index]
        let alert = UIAlertController(
            title: String(format: NSLocalizedString("Remove “%@”?", comment: ""), offerTitle(name: item.name, count: item.count)),
            message: NSLocalizedString("The item will be deleted from your inventory. This can’t be undone.", comment: ""),
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: NSLocalizedString("Cancel", comment: ""), style: .cancel, handler: nil))
        alert.addAction(UIAlertAction(title: NSLocalizedString("Remove", comment: ""), style: .destructive) { [weak self] _ in
            self?.updateInventory(itemID: id) { try $0.remove(at: $1) }
        })
        present(alert, animated: true, completion: nil)
    }

    private func itemTitle(for item: InventoryItem) -> String {
        return item.count > 1
            ? String(format: NSLocalizedString("%@ · Amount: %d", comment: ""), item.name, item.count)
            : item.name
    }

    /// Fallback for systems before iOS 17.4, which can't open a menu from code:
    /// the same actions as a sheet.
    private func showActions(for item: InventoryItem, from sourceView: UIView) {
        let sheet = UIAlertController(title: itemTitle(for: item), message: nil, preferredStyle: .actionSheet)
        for action in itemActions(for: item).joined() {
            sheet.addAction(UIAlertAction(title: action.title, style: action.isDestructive ? .destructive : .default) { _ in
                action.perform()
            })
        }
        sheet.addAction(UIAlertAction(title: NSLocalizedString("Cancel", comment: ""), style: .cancel, handler: nil))
        sheet.popoverPresentationController?.sourceView = sourceView
        sheet.popoverPresentationController?.sourceRect = (sourceView as? InventorySlotCell)?.tileFrame ?? sourceView.bounds
        present(sheet, animated: true, completion: nil)
    }

    /// Menu shown when an item is touched and held, then let go without dragging.
    private func makeItemMenu(for item: InventoryItem) -> UIMenu {
        let groups: [UIMenuElement] = itemActions(for: item).map { group in
            UIMenu(title: "", options: .displayInline, children: group.map { action in
                UIAction(title: action.title, image: UIImage(systemName: action.systemImage),
                         attributes: action.isDestructive ? .destructive : []) { _ in
                    action.perform()
                }
            })
        }
        return UIMenu(title: itemTitle(for: item), children: groups)
    }

    /// Changes the item with `id`, wherever it is now; does nothing if it is gone.
    private func updateInventory(itemID id: UUID, _ change: @escaping (Inventory, Int) throws -> Void) {
        updateInventory { inventory in
            guard let index = inventory.index(of: id) else { return }
            try change(inventory, index)
        }
    }

    private func add(_ item: PredefinedItem, inSlot slot: Int? = nil) {
        updateInventory { try $0.add(item, inSlot: slot) }
    }

    private func updateInventory(_ change: (Inventory) throws -> Void) {
        do {
            try change(inventory)
        } catch {
            showError(title: NSLocalizedString("Saving Failed", comment: ""), error: error)
        }
        inventoryChanged()
    }

    private func pickPhoto(inSlot slot: Int? = nil) {
        photoTargetSlot = slot
        if inventory.isFull {
            showError(title: NSLocalizedString("Saving Failed", comment: ""),
                      error: InventoryError.full(capacity: inventory.capacity))
            return
        }
        var configuration = PHPickerConfiguration()
        configuration.filter = .images
        configuration.selectionLimit = 1
        let picker = PHPickerViewController(configuration: configuration)
        picker.delegate = self
        present(picker, animated: true, completion: nil)
    }

    // MARK: - Menu

    private let inventorySizes = [12, 24, 36, 48, 60]
    private let homepage = URL(string: "https://georg-sieber.de")!

    /// Rebuilt every time it opens, so checkmarks and disabled sizes are current.
    private func makeMainMenu() -> UIMenu {
        let deferred = UIDeferredMenuElement.uncached { [weak self] completion in
            guard let self = self else { return completion([]) }
            completion([self.makeSizeMenu(), self.makeSharingNameAction(), self.makeAboutSection()])
        }
        return UIMenu(title: "", children: [deferred])
    }

    private func makeSizeMenu() -> UIMenu {
        let used = inventory.items.count
        let presets: [UIMenuElement] = inventorySizes.map { size in
            UIAction(title: String(format: NSLocalizedString("%d Slots", comment: ""), size),
                     attributes: size < used ? .disabled : [],
                     state: size == inventory.capacity ? .on : .off) { [weak self] _ in
                self?.setInventorySize(size)
            }
        }
        let isCustom = !inventorySizes.contains(inventory.capacity)
        let customTitle = isCustom
            ? String(format: NSLocalizedString("Other Size (%d)…", comment: ""), inventory.capacity)
            : NSLocalizedString("Other Size…", comment: "")
        let custom = UIAction(title: customTitle, state: isCustom ? .on : .off) { [weak self] _ in
            self?.askForInventorySize()
        }
        return UIMenu(title: NSLocalizedString("Inventory Size", comment: ""),
                      image: UIImage(systemName: "square.grid.3x3"),
                      children: presets + [UIMenu(title: "", options: .displayInline, children: [custom])])
    }

    private func makeAboutSection() -> UIMenu {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        let versionItem = UIAction(title: String(format: NSLocalizedString("Version %@ (%@)", comment: ""), version, build),
                                   image: UIImage(systemName: "info.circle"),
                                   attributes: .disabled) { _ in }
        let homepageItem = UIAction(title: NSLocalizedString("georg-sieber.de", comment: ""),
                                    image: UIImage(systemName: "safari")) { [weak self] _ in
            guard let self = self else { return }
            UIApplication.shared.open(self.homepage, options: [:], completionHandler: nil)
        }
        return UIMenu(title: "", options: .displayInline, children: [versionItem, homepageItem])
    }

    private func makeSharingNameAction() -> UIAction {
        return UIAction(title: NSLocalizedString("Sharing Name…", comment: ""),
                        image: UIImage(systemName: "person.crop.circle")) { [weak self] _ in
            self?.askForSharingName()
        }
    }

    /// The name other players see when sending or receiving items.
    private func askForSharingName() {
        let alert = UIAlertController(
            title: NSLocalizedString("Sharing Name", comment: ""),
            message: NSLocalizedString("Other players see this name when you send them items or they send items to you.", comment: ""),
            preferredStyle: .alert)
        alert.addTextField { field in
            field.text = ItemTransferService.displayName
            field.clearButtonMode = .whileEditing
            field.autocapitalizationType = .words
        }
        alert.addAction(UIAlertAction(title: NSLocalizedString("Cancel", comment: ""), style: .cancel, handler: nil))
        alert.addAction(UIAlertAction(title: NSLocalizedString("Save", comment: ""), style: .default) { [weak self, weak alert] _ in
            self?.transfers.setDisplayName(alert?.textFields?.first?.text ?? "")
        })
        alert.preferredAction = alert.actions.last
        present(alert, animated: true, completion: nil)
    }

    private func askForInventorySize() {
        let alert = UIAlertController(
            title: NSLocalizedString("Inventory Size", comment: ""),
            message: String(format: NSLocalizedString("Number of slots (%d–%d)", comment: ""),
                            max(1, inventory.items.count), Inventory.maxCapacity),
            preferredStyle: .alert)
        alert.addTextField { [weak self] field in
            field.keyboardType = .numberPad
            field.text = self.map { String($0.inventory.capacity) }
        }
        alert.addAction(UIAlertAction(title: NSLocalizedString("Cancel", comment: ""), style: .cancel, handler: nil))
        alert.addAction(UIAlertAction(title: NSLocalizedString("Apply", comment: ""), style: .default) { [weak self, weak alert] _ in
            guard let self = self else { return }
            guard let size = Int(alert?.textFields?.first?.text ?? ""), (1...Inventory.maxCapacity).contains(size) else {
                let invalid = UIAlertController(
                    title: NSLocalizedString("Invalid Size", comment: ""),
                    message: String(format: NSLocalizedString("Please enter a number from 1 to %d.", comment: ""), Inventory.maxCapacity),
                    preferredStyle: .alert)
                invalid.addAction(UIAlertAction(title: NSLocalizedString("OK", comment: ""), style: .cancel, handler: nil))
                self.present(invalid, animated: true, completion: nil)
                return
            }
            self.setInventorySize(size)
        })
        alert.preferredAction = alert.actions.last
        present(alert, animated: true, completion: nil)
    }

    private func setInventorySize(_ size: Int) {
        updateInventory { try $0.setCapacity(size) }
    }

    // MARK: - Sending to another device

    /// For a stack, first asks how many to send; a single item is sent right away.
    private func send(itemWithID id: UUID) {
        guard let index = inventory.index(of: id) else { return }
        let item = inventory.items[index]
        guard item.count > 1 else {
            send(1, ofItemWithID: id)
            return
        }
        let alert = UIAlertController(
            title: NSLocalizedString("Send How Many?", comment: ""),
            message: String(format: NSLocalizedString("%@ · 1–%d", comment: ""), item.name, item.count),
            preferredStyle: .alert)
        alert.addTextField { field in
            field.keyboardType = .numberPad
            field.text = String(item.count)
            field.clearButtonMode = .whileEditing
        }
        alert.addAction(UIAlertAction(title: NSLocalizedString("Cancel", comment: ""), style: .cancel, handler: nil))
        alert.addAction(UIAlertAction(title: NSLocalizedString("Continue", comment: ""), style: .default) { [weak self, weak alert] _ in
            guard let self = self else { return }
            guard let amount = Int(alert?.textFields?.first?.text ?? ""), (1...item.count).contains(amount) else {
                let invalid = UIAlertController(
                    title: NSLocalizedString("Invalid Amount", comment: ""),
                    message: String(format: NSLocalizedString("Please enter a number from 1 to %d.", comment: ""), item.count),
                    preferredStyle: .alert)
                invalid.addAction(UIAlertAction(title: NSLocalizedString("OK", comment: ""), style: .cancel, handler: nil))
                self.present(invalid, animated: true, completion: nil)
                return
            }
            self.send(amount, ofItemWithID: id)
        })
        alert.preferredAction = alert.actions.last
        present(alert, animated: true, completion: nil)
    }

    private func send(_ amount: Int, ofItemWithID id: UUID) {
        guard let index = inventory.index(of: id) else { return }
        let item = inventory.items[index]
        let sendController = SendViewController(
            service: transfers,
            subject: offerTitle(name: item.name, count: amount),
            note: NSLocalizedString("The item is moved: it leaves your inventory once the other player has accepted and received it.", comment: "")
        ) { [weak self] in
            // Packed when a device is picked, so the latest name is sent; nil if the stack
            // no longer holds enough.
            guard let self = self, let index = self.inventory.index(of: id),
                  let packed = self.inventory.transferItem(at: index, count: amount) else { return nil }
            let offer = TransferOffer(id: UUID(), content: .item(name: self.inventory.items[index].name, count: amount))
            return (offer, .item(packed))
        }
        sendController.onSent = { [weak self, weak sendController] _ in
            // The other device has stored them: now they leave this inventory.
            self?.updateInventory(itemID: id) { try $0.remove(amount, at: $1) }
            sendController?.dismiss(animated: true, completion: nil)
        }
        presentSendSheet(sendController)
    }

    private func send(_ amount: Int, of coin: Coin) {
        guard amount * coin.valueInCopper <= wallet.totalCopper else {
            showNotEnoughMoney()
            return
        }
        let sendController = SendViewController(
            service: transfers,
            subject: moneyTitle(amount, of: coin),
            note: NSLocalizedString("The coins are moved: they leave your wallet once the other player has accepted and received them. Larger coins are exchanged if needed.", comment: "")
        ) { [weak self] in
            // Checked again when a device is picked: the wallet may have changed meanwhile.
            guard let self = self, amount * coin.valueInCopper <= self.wallet.totalCopper else { return nil }
            return (TransferOffer(id: UUID(), content: .money(coin: coin, amount: amount)),
                    .money(coin: coin, amount: amount))
        }
        sendController.onSent = { [weak self, weak sendController] _ in
            guard let self = self else { return }
            // The other device has the coins: now they leave this wallet.
            _ = self.wallet.remove(amount, of: coin)
            self.updateWallet()
            self.coinRows.first { $0.coin == coin }?.clearAmount()
            sendController?.dismiss(animated: true, completion: nil)
        }
        presentSendSheet(sendController)
    }

    private func presentSendSheet(_ sendController: SendViewController) {
        let navigation = UINavigationController(rootViewController: sendController)
        navigation.modalPresentationStyle = .formSheet
        present(navigation, animated: true, completion: nil)
    }

    /// "5 Gold".
    private func moneyTitle(_ amount: Int, of coin: Coin) -> String {
        return String(format: NSLocalizedString("%@ %@", comment: "amount and coin, e.g. 5 Gold"), Wallet.format(amount), coin.name)
    }

    /// "Sword" or "Sword ×3".
    private func offerTitle(name: String, count: Int) -> String {
        return count > 1 ? String(format: NSLocalizedString("%@ ×%d", comment: ""), name, count) : name
    }

    /// The controller alerts can be shown on, even while a sheet is open.
    private var topPresenter: UIViewController {
        var top: UIViewController = self
        while let presented = top.presentedViewController, !presented.isBeingDismissed {
            top = presented
        }
        return top
    }

    // MARK: - Helpers

    private func makeHeaderLabel(_ text: String) -> UILabel {
        let label = UILabel()
        label.text = text
        label.font = .preferredFont(forTextStyle: .title3).withBold()
        label.textColor = .label
        label.accessibilityTraits = .header
        return label
    }

    /// Inventory rule violations get their own title and explanation; other errors show `title`.
    private func showError(title: String, error: Error?) {
        var title = title
        var message = error?.localizedDescription
        if let inventoryError = error as? InventoryError {
            title = inventoryError.errorDescription ?? title
            message = inventoryError.failureReason
        }
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: NSLocalizedString("OK", comment: ""), style: .cancel, handler: nil))
        present(alert, animated: true, completion: nil)
    }
}

extension WalletViewController: UICollectionViewDataSource, UICollectionViewDelegate {

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        return slotCount
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: InventorySlotCell.reuseIdentifier, for: indexPath)
        if let slot = cell as? InventorySlotCell {
            let item = self.item(at: indexPath)
            slot.configure(item: item, image: item.flatMap { inventory.image(for: $0) })
        }
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: false)
        view.endEditing(true)
        guard let cell = collectionView.cellForItem(at: indexPath) else { return }
        if let item = item(at: indexPath) {
            // A tap shows the same menu as a long press.
            if #available(iOS 17.4, *), let slot = cell as? InventorySlotCell {
                slot.showMenu(makeItemMenu(for: item))
            } else {
                showActions(for: item, from: cell)
            }
        } else {
            showAddSheet(from: cell, slot: indexPath.item)
        }
    }
}

extension WalletViewController {

    func collectionView(_ collectionView: UICollectionView,
                        contextMenuConfigurationForItemAt indexPath: IndexPath,
                        point: CGPoint) -> UIContextMenuConfiguration? {
        guard let item = item(at: indexPath) else { return nil }
        return UIContextMenuConfiguration(identifier: item.id as NSUUID, previewProvider: nil) { [weak self] _ in
            return self?.makeItemMenu(for: item)
        }
    }

    func collectionView(_ collectionView: UICollectionView,
                        previewForHighlightingContextMenuWithConfiguration configuration: UIContextMenuConfiguration) -> UITargetedPreview? {
        return tilePreview(for: configuration)
    }

    func collectionView(_ collectionView: UICollectionView,
                        previewForDismissingContextMenuWithConfiguration configuration: UIContextMenuConfiguration) -> UITargetedPreview? {
        return tilePreview(for: configuration)
    }

    /// Lifts only the rounded tile, not the caption below it.
    private func tilePreview(for configuration: UIContextMenuConfiguration) -> UITargetedPreview? {
        guard let id = configuration.identifier as? UUID,
              let index = inventory.index(of: id),
              let cell = collectionView.cellForItem(at: IndexPath(item: inventory.items[index].slot, section: 0)) as? InventorySlotCell else {
            return nil
        }
        return UITargetedPreview(view: cell, parameters: tilePreviewParameters(for: cell))
    }

    private func tilePreviewParameters(for cell: InventorySlotCell) -> UIPreviewParameters {
        let parameters = UIPreviewParameters()
        parameters.visiblePath = UIBezierPath(roundedRect: cell.tileFrame, cornerRadius: 12)
        return parameters
    }
}

// MARK: - Moving items between slots

extension WalletViewController: UICollectionViewDragDelegate, UICollectionViewDropDelegate {

    func collectionView(_ collectionView: UICollectionView, itemsForBeginning session: UIDragSession,
                        at indexPath: IndexPath) -> [UIDragItem] {
        guard let item = item(at: indexPath) else { return [] }
        view.endEditing(true)
        let dragItem = UIDragItem(itemProvider: NSItemProvider())
        dragItem.localObject = item.id
        return [dragItem]
    }

    func collectionView(_ collectionView: UICollectionView, dragPreviewParametersForItemAt indexPath: IndexPath) -> UIDragPreviewParameters? {
        guard let cell = collectionView.cellForItem(at: indexPath) as? InventorySlotCell else { return nil }
        let parameters = UIDragPreviewParameters()
        parameters.visiblePath = UIBezierPath(roundedRect: cell.tileFrame, cornerRadius: 12)
        return parameters
    }

    func collectionView(_ collectionView: UICollectionView, dragSessionIsRestrictedToDraggingApplication session: UIDragSession) -> Bool {
        return true
    }

    func collectionView(_ collectionView: UICollectionView, dropSessionDidUpdate session: UIDropSession,
                        withDestinationIndexPath destinationIndexPath: IndexPath?) -> UICollectionViewDropProposal {
        guard session.localDragSession != nil, destinationIndexPath != nil else {
            return UICollectionViewDropProposal(operation: .cancel)
        }
        // Drop *onto* a slot (the slot is highlighted); the other items stay where they are.
        return UICollectionViewDropProposal(operation: .move, intent: .insertIntoDestinationIndexPath)
    }

    func collectionView(_ collectionView: UICollectionView, performDropWith coordinator: UICollectionViewDropCoordinator) {
        // Empty slot: the item moves there. Occupied slot: the two items swap places.
        guard let dropItem = coordinator.items.first,
              let source = dropItem.sourceIndexPath,
              let destination = coordinator.destinationIndexPath,
              source != destination,
              item(at: source) != nil else { return }
        do {
            try inventory.moveItem(fromSlot: source.item, toSlot: destination.item)
        } catch {
            showError(title: NSLocalizedString("Saving Failed", comment: ""), error: error)
            collectionView.reloadData()
            return
        }
        collectionView.reloadItems(at: [source, destination])
        coordinator.drop(dropItem.dragItem, toItemAt: destination)
    }
}

extension WalletViewController: PHPickerViewControllerDelegate {

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true, completion: nil)
        guard let provider = results.first?.itemProvider else { return }
        guard provider.canLoadObject(ofClass: UIImage.self) else {
            showError(title: NSLocalizedString("Couldn’t Load Picture", comment: ""), error: nil)
            return
        }
        provider.loadObject(ofClass: UIImage.self) { [weak self] object, error in
            DispatchQueue.main.async {
                guard let self = self else { return }
                guard let image = object as? UIImage else {
                    self.showError(title: NSLocalizedString("Couldn’t Load Picture", comment: ""), error: error)
                    return
                }
                let slot = self.photoTargetSlot
                self.updateInventory { try $0.addPhoto(image, inSlot: slot) }
            }
        }
    }
}

private extension UIFont {
    func withBold() -> UIFont {
        guard let descriptor = fontDescriptor.withSymbolicTraits(.traitBold) else { return self }
        return UIFont(descriptor: descriptor, size: 0)
    }
}

// MARK: - Receiving from another device

extension WalletViewController: ItemTransferServiceDelegate {

    func transferService(_ service: ItemTransferService, didReceive offer: TransferOffer,
                         from peerName: String, decision: @escaping (Bool) -> Void) {
        let what: String
        switch offer.content {
        case .item(let name, let count):
            what = offerTitle(name: name, count: count)
        case .money(let coin, let amount):
            what = moneyTitle(amount, of: coin)
        }
        if case .item = offer.content, inventory.isFull {
            decision(false)
            let alert = UIAlertController(
                title: NSLocalizedString("Inventory Is Full", comment: ""),
                message: String(format: NSLocalizedString("%@ wanted to send you “%@”, but there is no free slot. Remove an item or make the inventory bigger, then ask again.", comment: ""), peerName, what),
                preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: NSLocalizedString("OK", comment: ""), style: .cancel, handler: nil))
            topPresenter.present(alert, animated: true, completion: nil)
            return
        }
        let alert = UIAlertController(
            title: NSLocalizedString("Incoming Transfer", comment: ""),
            message: String(format: NSLocalizedString("%@ wants to send you “%@”.", comment: ""), peerName, what),
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: NSLocalizedString("Decline", comment: ""), style: .cancel) { _ in
            decision(false)
        })
        alert.addAction(UIAlertAction(title: NSLocalizedString("Accept", comment: ""), style: .default) { _ in
            decision(true)
        })
        alert.preferredAction = alert.actions.last
        topPresenter.present(alert, animated: true, completion: nil)
    }

    func transferService(_ service: ItemTransferService, store payload: TransferPayload, from peerName: String) throws {
        switch payload {
        case .item(let item):
            defer { inventoryChanged() }
            try inventory.addReceived(item)
        case .money(let coin, let amount):
            guard amount > 0 else { throw CocoaError(.coderInvalidValue) }
            wallet.add(amount, of: coin)
            updateWallet()
        }
    }

    func transferService(_ service: ItemTransferService, didFailReceivingFrom peerName: String) {
        let alert = UIAlertController(
            title: NSLocalizedString("Nothing Received", comment: ""),
            message: String(format: NSLocalizedString("The connection to %@ was lost before the transfer finished. Nothing was handed over.", comment: ""), peerName),
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: NSLocalizedString("OK", comment: ""), style: .cancel, handler: nil))
        topPresenter.present(alert, animated: true, completion: nil)
    }
}
