import AppKit
import TTYVT

/// The platform half of mouse encoding: a point and AppKit's modifier flags
/// in the encoder's terms.
extension MouseEncoder {
    /// `position` is in raw surface pixels with the surface's top-left as the
    /// origin, matching the geometry given to
    /// ``setSurfaceGeometry(screenWidth:screenHeight:cellWidth:cellHeight:padding:)``.
    public func encode(
        action: Action, button: Button?, position: CGPoint, modifiers: NSEvent.ModifierFlags
    ) -> [UInt8]? {
        encode(
            action: action, button: button, position: (x: Double(position.x), y: Double(position.y)),
            modifiers: KeyEncoder.modifiers(from: modifiers))
    }
}
