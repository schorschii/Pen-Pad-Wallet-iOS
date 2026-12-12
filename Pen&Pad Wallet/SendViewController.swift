//
//  SendViewController.swift
//  Pen&Pad Wallet
//

import MultipeerConnectivity
import UIKit

/// Lists nearby devices running the app; picking one offers an item or money to it.
final class SendViewController: UITableViewController {

    /// Called after the other device has stored what was sent, with its name.
    var onSent: ((String) -> Void)?

    private let service: ItemTransferService
    /// What is sent, for example "Sword ×3" or "5 Gold".
    private let subject: String
    /// Explains what happens on this device after sending.
    private let note: String
    /// Builds the offer and payload at the moment of sending, or nil if it can't be sent any more.
    private let makeTransfer: () -> (TransferOffer, TransferPayload)?

    private var peers: [MCPeerID] = []
    private var sendingTo: MCPeerID?
    private var browsingError: Error?
    private let cellIdentifier = "PeerCell"

    init(service: ItemTransferService, subject: String, note: String,
         makeTransfer: @escaping () -> (TransferOffer, TransferPayload)?) {
        self.service = service
        self.subject = subject
        self.note = note
        self.makeTransfer = makeTransfer
        super.init(style: .insetGrouped)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = NSLocalizedString("Send to Device", comment: "")
        navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .cancel, target: self, action: #selector(close))
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: cellIdentifier)

        service.onPeersChanged = { [weak self] peers in
            guard let self = self else { return }
            self.peers = peers
            self.browsingError = nil
            self.tableView.reloadData()
        }
        service.onBrowsingError = { [weak self] error in
            self?.browsingError = error
            self?.tableView.reloadData()
        }
        service.startBrowsing()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        guard isBeingDismissed || navigationController?.isBeingDismissed == true else { return }
        service.cancelSending()
        service.stopBrowsing()
        service.onPeersChanged = nil
        service.onBrowsingError = nil
    }

    @objc private func close() {
        dismiss(animated: true, completion: nil)
    }

    // MARK: - Table

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return peers.count
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        return String(format: NSLocalizedString("Send “%@” to", comment: ""), subject)
    }

    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        if let error = browsingError {
            return String(format: NSLocalizedString("Can’t search for nearby devices: %@ Allow local network access for Pen&Pad Wallet in Settings.", comment: ""),
                          error.localizedDescription)
        }
        if let peer = sendingTo {
            return String(format: NSLocalizedString("Waiting for %@ to accept…", comment: ""), peer.displayName)
        }
        if peers.isEmpty {
            return NSLocalizedString("Looking for nearby devices… Open Pen&Pad Wallet on the other device and keep Wi-Fi or Bluetooth turned on.", comment: "")
        }
        return note
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: cellIdentifier, for: indexPath)
        let peer = peers[indexPath.row]
        var content = cell.defaultContentConfiguration()
        content.text = peer.displayName
        content.image = UIImage(systemName: "iphone")
        let isSending = peer == sendingTo
        content.textProperties.color = sendingTo == nil || isSending ? .label : .secondaryLabel
        cell.contentConfiguration = content
        if isSending {
            let spinner = UIActivityIndicatorView(style: .medium)
            spinner.startAnimating()
            cell.accessoryView = spinner
        } else {
            cell.accessoryView = nil
        }
        cell.selectionStyle = sendingTo == nil ? .default : .none
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard sendingTo == nil else { return }
        guard let (offer, payload) = makeTransfer() else {
            close()
            return
        }
        let peer = peers[indexPath.row]
        sendingTo = peer
        tableView.reloadData()
        service.send(payload, offer: offer, to: peer) { [weak self] result in
            guard let self = self else { return }
            self.sendingTo = nil
            self.tableView.reloadData()
            switch result {
            case .success:
                self.onSent?(peer.displayName)
            case .failure(let error):
                let alert = UIAlertController(title: NSLocalizedString("Not Sent", comment: ""),
                                              message: error.localizedDescription, preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: NSLocalizedString("OK", comment: ""), style: .cancel, handler: nil))
                self.present(alert, animated: true, completion: nil)
            }
        }
    }
}
