//
//  ItemTransfer.swift
//  Pen&Pad Wallet
//
//  Moves inventory items and money between nearby devices with MultipeerConnectivity,
//  which picks Wi-Fi or Bluetooth by itself. The flow for one transfer:
//
//  1. The sender invites the receiver and attaches a `TransferOffer` (what and how much).
//  2. The receiver's player sees the offer and accepts or declines; only accepting connects.
//  3. Once connected, the sender sends the `TransferPayload`, the receiver stores it and
//     answers `received`. Only then does the sender remove the item or coins on its side,
//     so a broken connection can never make anything disappear.
//

import MultipeerConnectivity
import UIKit

/// What the sender offers; travels with the invitation so the receiver can decide before connecting.
struct TransferOffer: Codable {
    enum Content: Codable {
        case item(name: String, count: Int)
        case money(coin: Coin, amount: Int)
    }

    let id: UUID
    let content: Content
}

/// What is actually handed over, after the receiver has accepted.
enum TransferPayload: Codable {
    case item(TransferredItem)
    case money(coin: Coin, amount: Int)
}

/// An inventory item as sent to another device.
struct TransferredItem: Codable {
    let predefined: PredefinedItem?
    let caption: String?
    let count: Int
    /// The picture of a gallery item, with its file extension ("jpg" or "png").
    let imageData: Data?
    let imageExtension: String?
}

private enum TransferMessage: Codable {
    case payload(offerID: UUID, TransferPayload)
    case received(offerID: UUID)
    case failed(offerID: UUID, reason: String)
}

enum TransferError: LocalizedError {
    case declinedOrUnreachable(peer: String)
    case connectionLost(peer: String)
    case rejected(peer: String, reason: String)
    case busy

    var errorDescription: String? {
        switch self {
        case .declinedOrUnreachable(let peer):
            return String(format: NSLocalizedString("%@ declined or could not be reached.", comment: ""), peer)
        case .connectionLost(let peer):
            return String(format: NSLocalizedString("The connection to %@ was lost. Nothing was handed over.", comment: ""), peer)
        case .rejected(let peer, let reason):
            return String(format: NSLocalizedString("%@ could not take it: %@", comment: ""), peer, reason)
        case .busy:
            return NSLocalizedString("Another transfer is still running.", comment: "")
        }
    }
}

protocol ItemTransferServiceDelegate: AnyObject {
    /// Another device offers an item or money. Call `decision` once, with true to accept.
    func transferService(_ service: ItemTransferService, didReceive offer: TransferOffer,
                         from peerName: String, decision: @escaping (Bool) -> Void)
    /// Stores an accepted item or money. Throw if it cannot be stored; the sender then keeps it.
    func transferService(_ service: ItemTransferService, store payload: TransferPayload, from peerName: String) throws
    /// An accepted transfer did not complete.
    func transferService(_ service: ItemTransferService, didFailReceivingFrom peerName: String)
}

/// Finds nearby devices running the app and moves items and money between them.
/// All callbacks and state changes happen on the main queue.
final class ItemTransferService: NSObject {

    /// Bonjour service name; must match NSBonjourServices in Info.plist.
    static let serviceType = "ppwallet-inv"

    weak var delegate: ItemTransferServiceDelegate?

    /// Called whenever the list of nearby devices changes while browsing.
    var onPeersChanged: (([MCPeerID]) -> Void)?
    /// Called when nearby devices cannot be searched (for example without local network access).
    var onBrowsingError: ((Error) -> Void)?
    private(set) var nearbyPeers: [MCPeerID] = []

    private var peerID: MCPeerID
    private var advertiser: MCNearbyServiceAdvertiser?
    private var browser: MCNearbyServiceBrowser?
    private var isAdvertising = false

    private struct Outgoing {
        let session: MCSession
        let peer: MCPeerID
        let offerID: UUID
        let payload: TransferPayload
        let completion: (Result<Void, TransferError>) -> Void
        var connected = false
    }
    private var outgoing: Outgoing?

    private struct Incoming {
        let session: MCSession
        let peer: MCPeerID
        let offer: TransferOffer
        var finished = false
    }
    private var incoming: Incoming?

    override init() {
        peerID = ItemTransferService.makePeerID(displayName: ItemTransferService.displayName)
        super.init()
    }

    // MARK: - Name

    private static let nameKey = "sharingName"

    /// The name other players see. Since iOS 16 apps only get a generic device name
    /// ("iPhone"), so the player can choose their own.
    static var displayName: String {
        return sanitized(UserDefaults.standard.string(forKey: nameKey) ?? UIDevice.current.name)
    }

    func setDisplayName(_ name: String) {
        UserDefaults.standard.set(ItemTransferService.sanitized(name), forKey: ItemTransferService.nameKey)
        let wasAdvertising = isAdvertising
        let wasBrowsing = browser != nil
        stopAdvertising()
        stopBrowsing()
        peerID = ItemTransferService.makePeerID(displayName: ItemTransferService.displayName)
        if wasAdvertising { startAdvertising() }
        if wasBrowsing { startBrowsing() }
    }

    /// MCPeerID names must not be empty and at most 63 bytes of UTF-8.
    private static func sanitized(_ name: String) -> String {
        var result = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if result.isEmpty { result = UIDevice.current.name }
        while result.utf8.count > 63 { result.removeLast() }
        return result
    }

    /// Reuses the saved peer ID for the same name, as Apple recommends, so other devices
    /// don't see a stale duplicate after a restart.
    private static func makePeerID(displayName: String) -> MCPeerID {
        let defaults = UserDefaults.standard
        if defaults.string(forKey: "transferPeerName") == displayName,
           let data = defaults.data(forKey: "transferPeerID"),
           let saved = try? NSKeyedUnarchiver.unarchivedObject(ofClass: MCPeerID.self, from: data) {
            return saved
        }
        let peer = MCPeerID(displayName: displayName)
        if let data = try? NSKeyedArchiver.archivedData(withRootObject: peer, requiringSecureCoding: true) {
            defaults.set(data, forKey: "transferPeerID")
            defaults.set(displayName, forKey: "transferPeerName")
        }
        return peer
    }

    // MARK: - Receiving side

    /// Makes this device visible to senders. Call while the app is in the foreground.
    func startAdvertising() {
        guard !isAdvertising else { return }
        let advertiser = MCNearbyServiceAdvertiser(peer: peerID, discoveryInfo: nil,
                                                   serviceType: ItemTransferService.serviceType)
        advertiser.delegate = self
        advertiser.startAdvertisingPeer()
        self.advertiser = advertiser
        isAdvertising = true
    }

    func stopAdvertising() {
        advertiser?.stopAdvertisingPeer()
        advertiser = nil
        isAdvertising = false
    }

    // MARK: - Sending side

    func startBrowsing() {
        guard browser == nil else { return }
        nearbyPeers = []
        onPeersChanged?(nearbyPeers)
        let browser = MCNearbyServiceBrowser(peer: peerID, serviceType: ItemTransferService.serviceType)
        browser.delegate = self
        browser.startBrowsingForPeers()
        self.browser = browser
    }

    func stopBrowsing() {
        browser?.stopBrowsingForPeers()
        browser = nil
        nearbyPeers = []
    }

    /// Offers `payload` to `peer`. `completion` reports success only after the receiver has stored it.
    func send(_ payload: TransferPayload, offer: TransferOffer, to peer: MCPeerID,
              completion: @escaping (Result<Void, TransferError>) -> Void) {
        guard outgoing == nil, let browser = browser, let context = try? JSONEncoder().encode(offer) else {
            completion(.failure(.busy))
            return
        }
        let session = MCSession(peer: peerID, securityIdentity: nil, encryptionPreference: .required)
        session.delegate = self
        outgoing = Outgoing(session: session, peer: peer, offerID: offer.id, payload: payload, completion: completion)
        // Gives the other player a minute to decide.
        browser.invitePeer(peer, to: session, withContext: context, timeout: 60)
    }

    /// Stops a running send without reporting back (the sheet was closed).
    func cancelSending() {
        guard let running = outgoing else { return }
        outgoing = nil
        running.session.disconnect()
    }

    private func finishOutgoing(_ result: Result<Void, TransferError>) {
        guard let running = outgoing else { return }
        outgoing = nil
        running.session.disconnect()
        running.completion(result)
    }

    private func sendMessage(_ message: TransferMessage, on session: MCSession, to peer: MCPeerID) -> Bool {
        guard let data = try? JSONEncoder().encode(message) else { return false }
        do {
            try session.send(data, toPeers: [peer], with: .reliable)
            return true
        } catch {
            return false
        }
    }

    // MARK: - Session events (main queue)

    private func session(_ session: MCSession, peer: MCPeerID, changedTo state: MCSessionState) {
        if let running = outgoing, running.session === session, running.peer == peer {
            switch state {
            case .connected:
                outgoing?.connected = true
                if !sendMessage(.payload(offerID: running.offerID, running.payload), on: session, to: peer) {
                    finishOutgoing(.failure(.connectionLost(peer: peer.displayName)))
                }
            case .notConnected:
                finishOutgoing(.failure(running.connected
                    ? .connectionLost(peer: peer.displayName)
                    : .declinedOrUnreachable(peer: peer.displayName)))
            default:
                break
            }
        } else if let receiving = incoming, receiving.session === session, receiving.peer == peer,
                  state == .notConnected {
            incoming = nil
            if !receiving.finished {
                delegate?.transferService(self, didFailReceivingFrom: peer.displayName)
            }
        }
    }

    private func session(_ session: MCSession, received data: Data, from peer: MCPeerID) {
        guard let message = try? JSONDecoder().decode(TransferMessage.self, from: data) else { return }
        switch message {
        case .payload(let offerID, let payload):
            guard let receiving = incoming, receiving.session === session,
                  receiving.peer == peer, !receiving.finished, offerID == receiving.offer.id else { return }
            incoming?.finished = true
            do {
                try delegate?.transferService(self, store: payload, from: peer.displayName)
                _ = sendMessage(.received(offerID: offerID), on: session, to: peer)
            } catch {
                _ = sendMessage(.failed(offerID: offerID, reason: error.localizedDescription), on: session, to: peer)
            }
            // The sender disconnects when it gets the answer; don't wait forever if it doesn't.
            DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak session] in
                session?.disconnect()
            }
        case .received(let offerID):
            guard let running = outgoing, running.session === session, running.offerID == offerID else { return }
            finishOutgoing(.success(()))
        case .failed(let offerID, let reason):
            guard let running = outgoing, running.session === session, running.offerID == offerID else { return }
            finishOutgoing(.failure(.rejected(peer: peer.displayName, reason: reason)))
        }
    }
}

extension ItemTransferService: MCNearbyServiceAdvertiserDelegate {

    func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didReceiveInvitationFromPeer peerID: MCPeerID,
                    withContext context: Data?, invitationHandler: @escaping (Bool, MCSession?) -> Void) {
        DispatchQueue.main.async {
            guard self.incoming == nil,
                  let context = context,
                  let offer = try? JSONDecoder().decode(TransferOffer.self, from: context),
                  let delegate = self.delegate else {
                invitationHandler(false, nil)
                return
            }
            delegate.transferService(self, didReceive: offer, from: peerID.displayName) { accept in
                guard accept, self.incoming == nil else {
                    invitationHandler(false, nil)
                    return
                }
                let session = MCSession(peer: self.peerID, securityIdentity: nil, encryptionPreference: .required)
                session.delegate = self
                self.incoming = Incoming(session: session, peer: peerID, offer: offer)
                invitationHandler(true, session)
            }
        }
    }

    func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didNotStartAdvertisingPeer error: Error) {
        // Without local network access this device simply can't receive; sending shows the error.
        DispatchQueue.main.async {
            self.isAdvertising = false
            self.advertiser = nil
        }
    }
}

extension ItemTransferService: MCNearbyServiceBrowserDelegate {

    func browser(_ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID, withDiscoveryInfo info: [String: String]?) {
        DispatchQueue.main.async {
            guard browser === self.browser, !self.nearbyPeers.contains(peerID) else { return }
            self.nearbyPeers.append(peerID)
            self.onPeersChanged?(self.nearbyPeers)
        }
    }

    func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {
        DispatchQueue.main.async {
            guard browser === self.browser else { return }
            self.nearbyPeers.removeAll { $0 == peerID }
            self.onPeersChanged?(self.nearbyPeers)
        }
    }

    func browser(_ browser: MCNearbyServiceBrowser, didNotStartBrowsingForPeers error: Error) {
        DispatchQueue.main.async {
            guard browser === self.browser else { return }
            self.onBrowsingError?(error)
        }
    }
}

extension ItemTransferService: MCSessionDelegate {

    func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        DispatchQueue.main.async {
            self.session(session, peer: peerID, changedTo: state)
        }
    }

    func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        DispatchQueue.main.async {
            self.session(session, received: data, from: peerID)
        }
    }

    func session(_ session: MCSession, didReceive stream: InputStream, withName streamName: String, fromPeer peerID: MCPeerID) {}

    func session(_ session: MCSession, didStartReceivingResourceWithName resourceName: String,
                 fromPeer peerID: MCPeerID, with progress: Progress) {}

    func session(_ session: MCSession, didFinishReceivingResourceWithName resourceName: String,
                 fromPeer peerID: MCPeerID, at localURL: URL?, withError error: Error?) {}
}
