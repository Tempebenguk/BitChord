import AVFoundation
import SwiftUI
import UIKit

struct VideoSurface: View {
    @Environment(Player.self) private var player
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        PlayerLayer(player: player.avPlayer, attached: scenePhase != .background)
            .aspectRatio(16 / 9, contentMode: .fit)
            .background(Color.black)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .accessibilityLabel("Music video")
    }
}

private struct PlayerLayer: UIViewRepresentable {
    let player: AVPlayer
    let attached: Bool

    func makeUIView(context: Context) -> PlayerLayerView {
        let view = PlayerLayerView()
        view.backgroundColor = .black
        view.playerLayer.videoGravity = .resizeAspect
        return view
    }

    func updateUIView(_ view: PlayerLayerView, context: Context) {
        view.playerLayer.player = attached ? player : nil
    }

    static func dismantleUIView(_ view: PlayerLayerView, coordinator: ()) {
        view.playerLayer.player = nil
    }
}

final class PlayerLayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }

    var playerLayer: AVPlayerLayer {
        guard let layer = layer as? AVPlayerLayer else {
            preconditionFailure("PlayerLayerView is backed by AVPlayerLayer")
        }
        return layer
    }
}
