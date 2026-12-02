import Foundation
import SwiftSignalKit

public extension TelegramEngine.Messages {
    func uploadStaticGramProfileBanner(
        data: Data,
        fileName: String,
        mimeType: String
    ) -> Signal<StandaloneUploadMediaEvent, StandaloneUploadMediaError> {
        return standaloneUploadedFile(
            postbox: self.account.postbox,
            network: self.account.network,
            peerId: self.account.peerId,
            text: "",
            source: .data(data),
            mimeType: mimeType,
            attributes: [.FileName(fileName: fileName)],
            hintFileIsLarge: false
        )
    }
}
