import SwiftUI

extension EnvironmentValues {
    /// True while the winners' emoji bubbles are up: briefly on the stage reveal, always in its posted image and on a
    /// `!recap` slide (see `EmojiBubble.isShown`).
    @Entry var showsEmojiBubbles = false
}

/// A white chat bubble with someone's top emoji, its tail pointing down toward their avatar.
struct EmojiBubbleView: View {
    let bubble: EmojiBubble
    /// The emoji's size; the bubble is drawn around it.
    let size: CGFloat
    /// Which bottom corner the tail comes out of: leading for a bubble up and to the right of the avatar.
    var tailOnLeading = true

    var body: some View {
        let tail = size * 0.32
        RecapEmoji(label: bubble.label, custom: bubble.custom, size: size)
            .lineLimit(1)
            .minimumScaleFactor(0.4)
            .foregroundStyle(.black)
            .frame(width: size * 1.25, height: size * 1.25)
            .padding(size * 0.26)
            .padding(.bottom, tail)
            .background {
                ChatBubbleShape(tailHeight: tail, tailOnLeading: tailOnLeading)
                    .fill(.white)
                    .shadow(color: .black.opacity(0.45), radius: size * 0.2, y: size * 0.06)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Top emoji: \(bubble.label)")
    }
}

/// A rounded bubble with a little tail at one bottom corner, like a chat message.
struct ChatBubbleShape: Shape {
    var tailHeight: CGFloat
    var tailOnLeading = true

    func path(in rect: CGRect) -> Path {
        let body = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height - tailHeight)
        var path = Path(roundedRect: body, cornerRadius: min(body.width, body.height) * 0.4, style: .continuous)
        // Mirror x for a tail on the trailing corner.
        func x(_ fraction: CGFloat) -> CGFloat {
            tailOnLeading ? rect.minX + rect.width * fraction : rect.maxX - rect.width * fraction
        }
        var tail = Path()
        tail.move(to: CGPoint(x: x(0.22), y: body.maxY - 2))
        tail.addLine(to: CGPoint(x: x(0.06), y: rect.maxY))
        tail.addQuadCurve(to: CGPoint(x: x(0.46), y: body.maxY - 2), control: CGPoint(x: x(0.3), y: body.maxY + tailHeight * 0.2))
        tail.closeSubpath()
        path.addPath(tail)
        return path
    }
}

/// Puts the bubbles of a person (or a pair, one each) over the corners of their avatar while `showsEmojiBubbles` is
/// on. They pop in with a scale and fade, and fade away; with Reduce Motion they just appear and disappear.
struct EmojiBubbleOverlay: ViewModifier {
    let bubbles: [EmojiBubble]
    let avatarSize: CGFloat
    /// Tucks a lone bubble onto the avatar's top-right corner instead of beside it, where there's text right next to
    /// the avatar (the `!recap` header).
    var hugsCorner = false
    @Environment(\.showsEmojiBubbles) private var shows
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        // A pair's first person gets the bubble on the left; otherwise it sits up and to the right.
        let leading = bubbles.count >= 2 ? bubbles.first : nil
        let trailing = bubbles.last
        content
            .overlay(alignment: .topLeading) {
                if shows, let leading {
                    bubble(leading, tailOnLeading: false)
                        .offset(x: -avatarSize * 0.56, y: -avatarSize * 0.1)
                }
            }
            .overlay(alignment: .topTrailing) {
                if shows, let trailing {
                    bubble(trailing, tailOnLeading: true)
                        .offset(x: avatarSize * (hugsCorner ? 0.1 : 0.56), y: -avatarSize * (hugsCorner ? 0.34 : 0.1))
                }
            }
    }

    private func bubble(_ bubble: EmojiBubble, tailOnLeading: Bool) -> some View {
        EmojiBubbleView(bubble: bubble, size: max(30, avatarSize * 0.28), tailOnLeading: tailOnLeading)
            .fixedSize()
            .transition(reduceMotion ? .identity : .asymmetric(
                insertion: .scale(scale: 0.2, anchor: tailOnLeading ? .bottomLeading : .bottomTrailing).combined(with: .opacity),
                removal: .opacity))
    }
}

extension View {
    /// Overlays these emoji bubbles on an avatar of `avatarSize` (see `EmojiBubbleOverlay`).
    func emojiBubbles(_ bubbles: [EmojiBubble], avatarSize: CGFloat, hugsCorner: Bool = false) -> some View {
        modifier(EmojiBubbleOverlay(bubbles: bubbles, avatarSize: avatarSize, hugsCorner: hugsCorner))
    }
}
