import SwiftUI

/// Minimalistic non-blocking status pill shown during dual photo or dual video processing.
public struct ProcessingBannerView: View {
    public let statusText: String
    public let progress: Double?

    public init(statusText: String, progress: Double?) {
        self.statusText = statusText
        self.progress = progress
    }

    public var body: some View {
        HStack(spacing: 10) {
            ProgressView()
                .progressViewStyle(.circular)
                .tint(.white)
                .scaleEffect(0.75)

            Text(statusText)
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .tracking(1.2)
                .foregroundStyle(.white)

            if let progress {
                Text("\(Int(progress * 100))%")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(Color(white: 0.72))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color(white: 0.11).opacity(0.95), in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
        )
    }
}
