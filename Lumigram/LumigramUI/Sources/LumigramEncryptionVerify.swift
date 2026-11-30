import Foundation
import UIKit
import CoreImage
import AsyncDisplayKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import AccountContext
import QrCodeUI
import LumigramCore
import LumigramPGP

/// What the QR code holds: the safety code, marked so a scan of anything else is ignored. The code is the same on
/// both phones (it is made from both fingerprints), so scanning theirs and finding ours verifies both keys at once.
private let qrPrefix = "lumigram-verify:"

private func qrImage(_ text: String) -> UIImage? {
    guard let filter = CIFilter(name: "CIQRCodeGenerator") else {
        return nil
    }
    filter.setValue(Data(text.utf8), forKey: "inputMessage")
    filter.setValue("M", forKey: "inputCorrectionLevel")
    guard let output = filter.outputImage else {
        return nil
    }
    let scaled = output.transformed(by: CGAffineTransform(scaleX: 10.0, y: 10.0))
    guard let cgImage = CIContext().createCGImage(scaled, from: scaled.extent) else {
        return nil
    }
    return UIImage(cgImage: cgImage)
}

/// Verifying in person: this phone's code as a QR code and in digits, and Scan to read the other phone's.
final class LumigramVerifyScreen: ViewController {
    private let context: AccountContext
    private let code: String
    /// The one-time secret in this phone's QR code (empty when none could be made).
    private let secret: String
    private let strings: LumigramStrings
    /// The other phone's code matched: called with the secret read from its QR code.
    private let verified: (String?) -> Void
    private let imageView = UIImageView()
    private let label = UILabel()

    init(context: AccountContext, code: String, secret: String, verified: @escaping (String?) -> Void) {
        self.context = context
        self.code = code
        self.secret = secret
        self.verified = verified
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        self.strings = LumigramStrings(presentationData.strings)
        super.init(navigationBarPresentationData: NavigationBarPresentationData(presentationData: presentationData))
        self.title = self.strings.verify
        self.navigationItem.rightBarButtonItem = UIBarButtonItem(title: self.strings.scan, style: .plain, target: self, action: #selector(self.scanPressed))
    }

    required init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadDisplayNode() {
        self.displayNode = ASDisplayNode()
        self.displayNode.backgroundColor = .white
        self.imageView.image = qrImage(qrPrefix + self.code.filter(\.isNumber) + (self.secret.isEmpty ? "" : ":" + self.secret))
        self.imageView.layer.magnificationFilter = .nearest
        self.imageView.contentMode = .scaleAspectFit
        self.label.text = self.code
        self.label.textColor = .black
        self.label.numberOfLines = 0
        self.label.textAlignment = .center
        self.label.font = UIFont.monospacedDigitSystemFont(ofSize: 17.0, weight: .regular)
        self.displayNode.view.addSubview(self.imageView)
        self.displayNode.view.addSubview(self.label)
        self.displayNodeDidLoad()
    }

    override func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)
        let top = self.navigationLayout(layout: layout).navigationFrame.maxY + 32.0
        let side = min(layout.size.width - 64.0, 320.0)
        self.imageView.frame = CGRect(x: floor((layout.size.width - side) / 2.0), y: top, width: side, height: side)
        let labelSize = self.label.sizeThatFits(CGSize(width: side, height: .greatestFiniteMagnitude))
        self.label.frame = CGRect(x: floor((layout.size.width - side) / 2.0), y: top + side + 24.0, width: side, height: labelSize.height)
    }

    @objc private func scanPressed() {
        let expected = qrPrefix + self.code.filter(\.isNumber)
        let scanner = QrCodeScanScreen(context: self.context, subject: .customValidated(info: self.strings.verify, validate: { scanned in
            return scanned.hasPrefix(qrPrefix)
        }))
        scanner.completion = { [weak self, weak scanner] scanned in
            guard let self, let scanned else {
                return
            }
            scanner?.dismiss()
            // "lumigram-verify:<digits>" and, from Lumigram that can prove the scan, ":<secret>".
            let parts = scanned.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
            if parts.count >= 2, qrPrefix + parts[1] == expected {
                self.verified(parts.count == 3 && parts[2].count == 64 ? parts[2] : nil)
                lumigramAlert(self.context, self.strings.codesMatch)
            } else {
                lumigramAlert(self.context, self.strings.codesDiffer)
            }
        }
        self.push(scanner)
    }
}
