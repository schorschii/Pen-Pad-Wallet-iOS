//
//  Inventory.swift
//  Pen&Pad Wallet
//

import UIKit

/// The built-in items the player can put into the inventory.
enum PredefinedItem: String, Codable, CaseIterable {
    // New cases go at the end: the raw values are stored in saved inventories.
    case sword, hammer, torch, compass, flower, armour

    var name: String {
        switch self {
        case .sword: return NSLocalizedString("Sword", comment: "")
        case .hammer: return NSLocalizedString("Hammer", comment: "")
        case .torch: return NSLocalizedString("Torch", comment: "")
        case .compass: return NSLocalizedString("Compass", comment: "")
        case .flower: return NSLocalizedString("Flower", comment: "")
        case .armour: return NSLocalizedString("Armour", comment: "")
        }
    }

    /// Pixel-art picture from the asset catalog (item_sword.svg, …), 16 × 16 art pixels.
    var image: UIImage? {
        return UIImage(named: "item_" + rawValue)
    }

    /// Art pixels per side of the item images.
    static let artPixels = 16
}

/// One occupied inventory slot: a stack of a predefined item, or a picture from the gallery.
struct InventoryItem: Codable, Equatable {
    enum Content: Codable, Equatable {
        case predefined(PredefinedItem)
        /// A picture the player picked; the file lives in the inventory's image folder.
        case photo(fileName: String)
    }

    let id: UUID
    let content: Content
    var count: Int
    /// The player's own label; nil shows the default name.
    var caption: String?
    /// The grid position, 0 ..< capacity. Slots in between may be empty.
    var slot: Int

    var name: String {
        if let caption = caption, !caption.isEmpty { return caption }
        return defaultName
    }

    var defaultName: String {
        switch content {
        case .predefined(let item): return item.name
        case .photo: return NSLocalizedString("Picture", comment: "")
        }
    }

    /// Whether adding another one of these joins this slot. Only predefined items do;
    /// every picture gets its own slot (its amount can still be changed by hand).
    var isStackable: Bool {
        if case .predefined = content { return true }
        return false
    }
}

enum InventoryError: LocalizedError {
    /// Every slot is taken.
    case full(capacity: Int)
    /// The new size has fewer slots than are in use.
    case tooSmall(itemCount: Int)

    var errorDescription: String? {
        switch self {
        case .full: return NSLocalizedString("Inventory Is Full", comment: "")
        case .tooSmall: return NSLocalizedString("Inventory Too Small", comment: "")
        }
    }

    var failureReason: String? {
        switch self {
        case .full(let capacity):
            return String(format: NSLocalizedString("All %d slots are in use. Remove an item or make the inventory bigger in the menu.", comment: ""), capacity)
        case .tooSmall(let itemCount):
            return String(format: NSLocalizedString("%d slots are in use. Remove some items first.", comment: ""), itemCount)
        }
    }
}

extension InventoryItem {
    /// Inventories saved before items had positions have no `slot`; those get -1 here
    /// and are given free slots, in their saved order, when the inventory loads.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        content = try container.decode(Content.self, forKey: .content)
        count = try container.decode(Int.self, forKey: .count)
        caption = try container.decodeIfPresent(String.self, forKey: .caption)
        slot = try container.decodeIfPresent(Int.self, forKey: .slot) ?? -1
    }
}

/// The player's items, saved as JSON in Application Support. Pictures are saved next to it.
final class Inventory {

    static let defaultCapacity = 36
    static let maxCapacity = 500
    private static let capacityKey = "inventorySize"

    /// A slot holds at most 64 of the same item.
    static let maxStack = 64

    private(set) var items: [InventoryItem] = []

    private let fileURL: URL
    private let imagesDirectory: URL
    private let photoCache = NSCache<NSString, UIImage>()
    private let defaults: UserDefaults

    /// Number of slots. Never below the number of items, even for data saved before a resize.
    private(set) var capacity: Int

    var isFull: Bool { return items.count >= capacity }

    init(directory: URL? = nil, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let savedCapacity = defaults.integer(forKey: Inventory.capacityKey)
        capacity = savedCapacity > 0 ? savedCapacity : Inventory.defaultCapacity
        let base = directory
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("Inventory", isDirectory: true)
        fileURL = base.appendingPathComponent("inventory.json")
        imagesDirectory = base.appendingPathComponent("Images", isDirectory: true)
        if let data = try? Data(contentsOf: fileURL) {
            do {
                items = try JSONDecoder().decode([InventoryItem].self, from: data)
            } catch {
                // Keep a file we cannot read instead of overwriting it with the next save.
                let backup = fileURL.deletingPathExtension()
                    .appendingPathExtension("unreadable-\(Int(Date().timeIntervalSince1970)).json")
                try? FileManager.default.moveItem(at: fileURL, to: backup)
            }
        }
        capacity = max(capacity, items.count)
        normalizeSlots()
    }

    /// Changes the number of slots. Items in slots that no longer exist move to free ones.
    func setCapacity(_ newCapacity: Int) throws {
        guard newCapacity >= items.count else { throw InventoryError.tooSmall(itemCount: items.count) }
        capacity = min(max(1, newCapacity), Inventory.maxCapacity)
        defaults.set(capacity, forKey: Inventory.capacityKey)
        if normalizeSlots() {
            try save()
        }
    }

    // MARK: - Slots

    func index(ofSlot slot: Int) -> Int? {
        return items.firstIndex { $0.slot == slot }
    }

    /// The lowest empty slot, if any.
    var firstFreeSlot: Int? {
        let used = Set(items.map { $0.slot })
        return (0..<capacity).first { !used.contains($0) }
    }

    /// `preferred` if it is an empty slot, otherwise the first free one.
    private func freeSlot(preferring preferred: Int?) throws -> Int {
        if let slot = preferred, (0..<capacity).contains(slot), index(ofSlot: slot) == nil {
            return slot
        }
        guard let free = firstFreeSlot else { throw InventoryError.full(capacity: capacity) }
        return free
    }

    /// Gives every item a valid slot of its own: items without one (older saves), outside the
    /// grid or sharing one get the lowest free slots, in their order. Returns whether anything moved.
    @discardableResult
    private func normalizeSlots() -> Bool {
        var used = Set<Int>()
        var homeless: [Int] = []
        for index in items.indices {
            let slot = items[index].slot
            if (0..<capacity).contains(slot) && !used.contains(slot) {
                used.insert(slot)
            } else {
                homeless.append(index)
            }
        }
        var next = 0
        for index in homeless {
            while used.contains(next) { next += 1 }
            items[index].slot = next
            used.insert(next)
        }
        return !homeless.isEmpty
    }

    /// Puts the item in `source` into `destination`; an item already there swaps places with it.
    func moveItem(fromSlot source: Int, toSlot destination: Int) throws {
        guard source != destination, (0..<capacity).contains(destination),
              let moving = index(ofSlot: source) else { return }
        if let other = index(ofSlot: destination) {
            items[other].slot = source
        }
        items[moving].slot = destination
        try save()
    }

    // MARK: - Changes

    /// Puts one `item` into `slot` if it is given and empty. Without a slot it goes onto the
    /// first stack that has room (stacks with a caption are left alone), or the first free slot.
    func add(_ item: PredefinedItem, inSlot slot: Int? = nil) throws {
        if slot == nil, let index = items.firstIndex(where: {
            $0.content == .predefined(item) && $0.caption == nil && $0.count < Inventory.maxStack
        }) {
            items[index].count += 1
        } else {
            let target = try freeSlot(preferring: slot)
            items.append(InventoryItem(id: UUID(), content: .predefined(item), count: 1, slot: target))
        }
        try save()
    }

    /// Stores a copy of `image`, scaled down to slot-friendly size, in `slot` if it is empty,
    /// otherwise in the first free slot.
    func addPhoto(_ image: UIImage, inSlot slot: Int? = nil) throws {
        let target = try freeSlot(preferring: slot)
        let scaled = image.scaledToFit(maxSide: 512)
        let fileName: String
        let data: Data?
        if scaled.hasAlpha {
            fileName = UUID().uuidString + ".png"
            data = scaled.pngData()
        } else {
            fileName = UUID().uuidString + ".jpg"
            data = scaled.jpegData(compressionQuality: 0.85)
        }
        guard let imageData = data else { throw CocoaError(.fileWriteUnknown) }
        try FileManager.default.createDirectory(at: imagesDirectory, withIntermediateDirectories: true)
        try imageData.write(to: imagesDirectory.appendingPathComponent(fileName), options: .atomic)
        photoCache.setObject(scaled, forKey: fileName as NSString)

        items.append(InventoryItem(id: UUID(), content: .photo(fileName: fileName), count: 1, slot: target))
        do {
            try save()
        } catch {
            items.removeLast()
            try? FileManager.default.removeItem(at: imagesDirectory.appendingPathComponent(fileName))
            throw error
        }
    }

    /// Sets the slot's caption; an empty or blank one goes back to the default name.
    func setCaption(_ caption: String?, at index: Int) throws {
        let trimmed = caption?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        items[index].caption = trimmed.isEmpty ? nil : trimmed
        try save()
    }

    func index(of id: UUID) -> Int? {
        return items.firstIndex { $0.id == id }
    }

    func increment(at index: Int) throws {
        guard items[index].count < Inventory.maxStack else { return }
        items[index].count += 1
        try save()
    }

    /// Sets how many items the slot holds, limited to 1…`maxStack`.
    func setCount(_ count: Int, at index: Int) throws {
        items[index].count = min(max(1, count), Inventory.maxStack)
        try save()
    }

    /// Takes `count` items off the stack; the slot is cleared when none are left.
    func remove(_ count: Int, at index: Int) throws {
        if items[index].count > count {
            items[index].count -= count
            try save()
        } else {
            try remove(at: index)
        }
    }

    /// Takes one item off the stack; the slot is cleared when the last one is gone.
    func decrement(at index: Int) throws {
        if items[index].count > 1 {
            items[index].count -= 1
            try save()
        } else {
            try remove(at: index)
        }
    }

    /// Clears the whole slot.
    func remove(at index: Int) throws {
        let removed = items.remove(at: index)
        try save()
        if case .photo(let fileName) = removed.content {
            photoCache.removeObject(forKey: fileName as NSString)
            try? FileManager.default.removeItem(at: imagesDirectory.appendingPathComponent(fileName))
        }
    }

    // MARK: - Transfer to other devices

    /// The item at `index`, packed for sending, including the picture of a gallery item.
    /// `count` of the item at `index` (at most what the slot holds), packed for sending,
    /// including the picture of a gallery item.
    func transferItem(at index: Int, count: Int) -> TransferredItem? {
        let item = items[index]
        guard count >= 1, count <= item.count else { return nil }
        switch item.content {
        case .predefined(let predefined):
            return TransferredItem(predefined: predefined, caption: item.caption,
                                   count: count, imageData: nil, imageExtension: nil)
        case .photo(let fileName):
            guard let data = try? Data(contentsOf: imagesDirectory.appendingPathComponent(fileName)) else { return nil }
            return TransferredItem(predefined: nil, caption: item.caption, count: count,
                                   imageData: data, imageExtension: (fileName as NSString).pathExtension.lowercased())
        }
    }

    /// Puts an item received from another device into the first free slot, with its caption and amount.
    func addReceived(_ received: TransferredItem) throws {
        let target = try freeSlot(preferring: nil)
        let content: InventoryItem.Content
        var savedFile: URL?
        if let predefined = received.predefined {
            content = .predefined(predefined)
        } else if let data = received.imageData, UIImage(data: data) != nil {
            let fileName = UUID().uuidString + (received.imageExtension == "png" ? ".png" : ".jpg")
            let url = imagesDirectory.appendingPathComponent(fileName)
            try FileManager.default.createDirectory(at: imagesDirectory, withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            savedFile = url
            content = .photo(fileName: fileName)
        } else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let caption = received.caption?.trimmingCharacters(in: .whitespacesAndNewlines)
        items.append(InventoryItem(id: UUID(), content: content,
                                   count: min(max(1, received.count), Inventory.maxStack),
                                   caption: caption?.isEmpty == false ? caption : nil,
                                   slot: target))
        do {
            try save()
        } catch {
            items.removeLast()
            if let url = savedFile { try? FileManager.default.removeItem(at: url) }
            throw error
        }
    }

    // MARK: - Images

    func image(for item: InventoryItem) -> UIImage? {
        switch item.content {
        case .predefined(let predefined):
            return predefined.image
        case .photo(let fileName):
            if let cached = photoCache.object(forKey: fileName as NSString) { return cached }
            guard let image = UIImage(contentsOfFile: imagesDirectory.appendingPathComponent(fileName).path) else {
                return nil
            }
            photoCache.setObject(image, forKey: fileName as NSString)
            return image
        }
    }

    // MARK: - Saving

    private func save() throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try JSONEncoder().encode(items).write(to: fileURL, options: .atomic)
    }
}

private extension UIImage {
    /// An upright copy whose longer side is at most `maxSide` pixels.
    func scaledToFit(maxSide: CGFloat) -> UIImage {
        let pixelSize = CGSize(width: size.width * scale, height: size.height * scale)
        let factor = min(1, maxSide / max(pixelSize.width, pixelSize.height))
        let target = CGSize(width: (pixelSize.width * factor).rounded(),
                            height: (pixelSize.height * factor).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = !hasAlpha
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            draw(in: CGRect(origin: .zero, size: target))
        }
    }

    var hasAlpha: Bool {
        guard let alphaInfo = cgImage?.alphaInfo else { return false }
        switch alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: return false
        default: return true
        }
    }
}
