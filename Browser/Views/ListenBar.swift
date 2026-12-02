import SwiftUI

/// Mini player shown above the toolbar while a page is being read aloud.
struct ListenBar: View {
    @EnvironmentObject var player: SpeechPlayer

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 12) {
                Image(systemName: "waveform")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.orange)
                    .symbolEffect(.variableColor.iterative, isActive: player.isPlaying)
                    .frame(width: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text(player.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text("\(player.site.isEmpty ? "" : player.site + " · ")\(player.index + 1) of \(player.paragraphs.count)")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 4)
                Menu {
                    ForEach(SpeechPlayer.rates, id: \.self) { r in
                        Button { player.setRate(r) } label: {
                            if r == player.rate { Label(SpeechPlayer.label(for: r), systemImage: "checkmark") } else { Text(SpeechPlayer.label(for: r)) }
                        }
                    }
                } label: {
                    Text(player.rateLabel).font(.system(size: 13, weight: .semibold, design: .rounded))
                        .padding(.horizontal, 7).padding(.vertical, 4)
                        .background(Color.primary.opacity(0.08), in: Capsule())
                        .foregroundStyle(.primary)
                }
                .accessibilityLabel("Speed \(player.rateLabel)")
                Button { player.stop() } label: {
                    Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                }
                .accessibilityLabel("Stop listening")
            }
            HStack(spacing: 36) {
                control("backward.fill", label: "Previous paragraph") { player.previous() }
                control(player.isPlaying ? "pause.fill" : "play.fill", label: player.isPlaying ? "Pause" : "Play", size: 26) { player.togglePlay() }
                control("forward.fill", label: "Next paragraph") { player.next() }
            }
            ProgressView(value: player.progress).tint(.orange).scaleEffect(x: 1, y: 0.6, anchor: .center)
        }
        .padding(.horizontal, 14).padding(.top, 10).padding(.bottom, 8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Color.primary.opacity(0.06)))
        .shadow(color: .black.opacity(0.15), radius: 14, y: 4)
        .padding(.horizontal, 10)
        .padding(.bottom, 8)
    }

    private func control(_ icon: String, label: String, size: CGFloat = 18, action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            Image(systemName: icon).font(.system(size: size)).frame(width: 44, height: 34).foregroundStyle(.primary)
        }
        .accessibilityLabel(label)
    }
}
