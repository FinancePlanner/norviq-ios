import SwiftUI

struct ErrorRetryView: View {
    let message: String
    let onRetry: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label("Something went wrong", systemImage: "wifi.exclamationmark")
        } description: {
            Text(message)
        } actions: {
            Button(action: onRetry) {
                // The label, not the button: an outer frame would not grow the hit area.
                Text("Try Again")
                    .frame(minHeight: 44)
            }
            .buttonStyle(.bordered)
        }
    }
}
