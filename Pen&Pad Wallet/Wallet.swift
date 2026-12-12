//
//  Wallet.swift
//  Pen&Pad Wallet
//

import UIKit

/// The coin types in the wallet, from most to least valuable.
/// 1 gold = 10 silver, 1 silver = 10 copper.
enum Coin: Int, CaseIterable, Codable {
    case gold, silver, copper

    /// What one coin of this type is worth in copper.
    var valueInCopper: Int {
        switch self {
        case .gold: return 100
        case .silver: return 10
        case .copper: return 1
        }
    }

    var name: String {
        switch self {
        case .gold: return NSLocalizedString("Gold", comment: "")
        case .silver: return NSLocalizedString("Silver", comment: "")
        case .copper: return NSLocalizedString("Copper", comment: "")
        }
    }

    /// Pixel-art coin from the asset catalog (coin_gold.svg, …), 12 × 12 art pixels.
    var image: UIImage? {
        switch self {
        case .gold: return UIImage(named: "coin_gold")
        case .silver: return UIImage(named: "coin_silver")
        case .copper: return UIImage(named: "coin_copper")
        }
    }

    /// Art pixels per side of the coin image.
    static let artPixels = 12
}

/// The player's money. Stored as a single copper total, so coins are exchanged automatically:
/// adding 15 silver shows up as 1 gold and 5 silver, and paying 3 silver with only gold left
/// breaks a gold coin.
final class Wallet {

    private static let defaultsKey = "walletCopper"
    private let defaults: UserDefaults

    /// The whole wallet's value in copper.
    private(set) var totalCopper: Int {
        didSet { defaults.set(totalCopper, forKey: Wallet.defaultsKey) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        totalCopper = max(0, defaults.integer(forKey: Wallet.defaultsKey))
    }

    /// How many coins of `coin` the wallet holds after exchanging into the largest coins.
    func amount(of coin: Coin) -> Int {
        switch coin {
        case .gold: return totalCopper / 100
        case .silver: return totalCopper % 100 / 10
        case .copper: return totalCopper % 10
        }
    }

    func add(_ count: Int, of coin: Coin) {
        precondition(count >= 0)
        totalCopper += count * coin.valueInCopper
    }

    /// Takes `count` coins out, breaking larger coins as needed.
    /// Returns false, and changes nothing, if the wallet does not hold enough money.
    func remove(_ count: Int, of coin: Coin) -> Bool {
        precondition(count >= 0)
        let value = count * coin.valueInCopper
        guard value <= totalCopper else { return false }
        totalCopper -= value
        return true
    }

    /// For example "1 Gold, 2 Silver, 3 Copper".
    var summary: String {
        return Coin.allCases
            .map { "\(Wallet.format(amount(of: $0))) \($0.name)" }
            .joined(separator: ", ")
    }

    private static let formatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        return formatter
    }()

    static func format(_ number: Int) -> String {
        return formatter.string(from: NSNumber(value: number)) ?? String(number)
    }
}
