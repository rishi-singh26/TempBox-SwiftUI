//
//  MessageDetailView+macOS.swift
//  TempBox
//

#if os(macOS)
import SwiftUI

/// Mac. The toolbar lives in `MessageDetailToolbar`.
struct MessageDetailMac: View {
    let message: Message

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            MessageContentView(message: message)
                .id(message.remoteId)
        }
        .modifier(MessageDetailChrome(message: message))
    }
}
#endif
