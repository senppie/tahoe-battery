#if os(macOS)
import AppKit

/// Controls where the battery percentage text sits relative to the battery glyph.
enum PercentagePlacement: String, CaseIterable, Identifiable {
    /// Classic macOS 26 Tahoe layout: percentage displayed to the left of the battery icon.
    case leading
    /// Alternate layout: percentage displayed to the right of the battery icon.
    case trailing

    var id: String { rawValue }

    var label: String {
        switch self {
        case .leading:
            return "Left"
        case .trailing:
            return "Right"
        }
    }
}

/// Renders a crisp, Retina-sharp macOS 26 Tahoe-style menu bar battery indicator
/// with an optional percentage placed beside (never inside) the battery glyph.
enum TahoeBatteryIconRenderer {
    // Classic macOS 26 Tahoe horizontal battery proportions (in points).
    private static let canvasHeight: CGFloat = 22.0
    private static let bodyWidth: CGFloat = 23.0
    private static let bodyHeight: CGFloat = 11.5
    private static let bodyCornerRadius: CGFloat = 2.6
    private static let strokeWidth: CGFloat = 1.0
    private static let nubGap: CGFloat = 1.0
    private static let nubWidth: CGFloat = 1.6
    private static let nubHeight: CGFloat = 4.0
    private static let fillInset: CGFloat = 2.0
    private static let fillCornerRadius: CGFloat = 1.2
    private static let labelSpacing: CGFloat = 4.5
    private static let horizontalPadding: CGFloat = 1.0

    private static var totalGlyphWidth: CGFloat {
        bodyWidth + nubGap + nubWidth
    }

    static func makeMenuBarImage(
        for state: BatteryState,
        showPercentage: Bool,
        placement: PercentagePlacement,
        useStatusColors: Bool,
        isDarkMenuBar: Bool
    ) -> NSImage {
        let shouldShowText = showPercentage && state.hasBattery
        let percentageString = shouldShowText ? "\(state.clampedPercentage)%" : nil

        let font = NSFont.monospacedDigitSystemFont(ofSize: 13.0, weight: .regular)
        let shouldUseColor = useStatusColors && (state.iconTone == .lowPowerMode || state.iconTone == .lowBattery)

        let baseTextColor: NSColor = isDarkMenuBar
            ? NSColor.white.withAlphaComponent(0.95)
            : NSColor.black.withAlphaComponent(0.92)
        let effectiveTextColor: NSColor = shouldUseColor ? baseTextColor : .labelColor

        let attributedLabel: NSAttributedString? = percentageString.map {
            NSAttributedString(
                string: $0,
                attributes: [
                    .font: font,
                    .foregroundColor: effectiveTextColor
                ]
            )
        }

        let labelSize = attributedLabel?.size() ?? .zero
        let width = ceil(
            horizontalPadding * 2
            + totalGlyphWidth
            + (attributedLabel != nil ? labelSize.width + labelSpacing : 0)
        )
        let size = NSSize(width: width, height: canvasHeight)

        let image = NSImage(size: size, flipped: false) { bounds in
            guard let context = NSGraphicsContext.current?.cgContext else {
                return false
            }

            let glyphOriginX: CGFloat
            let labelOriginX: CGFloat

            if attributedLabel != nil {
                switch placement {
                case .leading:
                    labelOriginX = horizontalPadding
                    glyphOriginX = labelOriginX + labelSize.width + labelSpacing
                case .trailing:
                    glyphOriginX = horizontalPadding
                    labelOriginX = glyphOriginX + totalGlyphWidth + labelSpacing
                }
            } else {
                glyphOriginX = horizontalPadding
                labelOriginX = 0
            }

            // Draw the crisp full-size percentage text beside the battery icon.
            if let attributedLabel {
                let labelOriginY = (bounds.height - labelSize.height) / 2.0 + 0.5
                attributedLabel.draw(at: NSPoint(x: labelOriginX, y: labelOriginY))
            }

            // Resolve stroke and fill colors matching macOS 26 Tahoe styling.
            let outlineBase: NSColor = shouldUseColor ? baseTextColor : .labelColor
            let strokeColor = outlineBase.withAlphaComponent(0.50)
            let nubColor = outlineBase.withAlphaComponent(0.45)

            let fillColor: NSColor
            switch (state.iconTone, useStatusColors) {
            case (.lowPowerMode, true):
                fillColor = isDarkMenuBar
                    ? NSColor(srgbRed: 1.0, green: 0.84, blue: 0.04, alpha: 1.0)
                    : NSColor(srgbRed: 0.96, green: 0.72, blue: 0.0, alpha: 1.0)
            case (.lowBattery, true):
                fillColor = isDarkMenuBar
                    ? NSColor(srgbRed: 1.0, green: 0.27, blue: 0.23, alpha: 1.0)
                    : NSColor(srgbRed: 0.92, green: 0.20, blue: 0.16, alpha: 1.0)
            default:
                fillColor = outlineBase
            }

            let bodyRect = CGRect(
                x: glyphOriginX,
                y: (bounds.height - bodyHeight) / 2.0,
                width: bodyWidth,
                height: bodyHeight
            )

            // Draw inside a transparency layer so the charging/plug cutout stays razor-sharp.
            context.saveGState()
            context.beginTransparencyLayer(auxiliaryInfo: nil)

            // Outer battery body outline.
            let strokeRect = bodyRect.insetBy(dx: strokeWidth / 2.0, dy: strokeWidth / 2.0)
            let bodyPath = NSBezierPath(
                roundedRect: strokeRect,
                xRadius: bodyCornerRadius,
                yRadius: bodyCornerRadius
            )
            bodyPath.lineWidth = strokeWidth
            strokeColor.setStroke()
            bodyPath.stroke()

            // Positive terminal nub on the right edge.
            let nubRect = CGRect(
                x: bodyRect.maxX + nubGap,
                y: bodyRect.midY - nubHeight / 2.0,
                width: nubWidth,
                height: nubHeight
            )
            let nubPath = NSBezierPath()
            nubPath.move(to: NSPoint(x: nubRect.minX, y: nubRect.minY))
            nubPath.line(to: NSPoint(x: nubRect.minX + nubRect.width * 0.3, y: nubRect.minY))
            nubPath.curve(
                to: NSPoint(x: nubRect.maxX, y: nubRect.midY),
                controlPoint1: NSPoint(x: nubRect.maxX, y: nubRect.minY + 0.2),
                controlPoint2: NSPoint(x: nubRect.maxX, y: nubRect.midY - 0.9)
            )
            nubPath.curve(
                to: NSPoint(x: nubRect.minX + nubRect.width * 0.3, y: nubRect.maxY),
                controlPoint1: NSPoint(x: nubRect.maxX, y: nubRect.midY + 0.9),
                controlPoint2: NSPoint(x: nubRect.maxX, y: nubRect.maxY - 0.2)
            )
            nubPath.line(to: NSPoint(x: nubRect.minX, y: nubRect.maxY))
            nubPath.close()
            nubColor.setFill()
            nubPath.fill()

            if state.hasBattery {
                // Inner charge-level fill bar.
                let maxFillRect = bodyRect.insetBy(dx: fillInset, dy: fillInset)
                let fraction = CGFloat(state.clampedPercentage) / 100.0
                if fraction > 0 {
                    let fillWidth = max(1.6, maxFillRect.width * fraction)
                    let fillRect = CGRect(
                        x: maxFillRect.minX,
                        y: maxFillRect.minY,
                        width: fillWidth,
                        height: maxFillRect.height
                    )
                    let fillPath = NSBezierPath(
                        roundedRect: fillRect,
                        xRadius: fillCornerRadius,
                        yRadius: fillCornerRadius
                    )
                    fillColor.setFill()
                    fillPath.fill()
                }

                // Overlay symbol with clean transparent knockout border.
                switch state.symbolOverlay {
                case .chargingBolt:
                    let boltColor: NSColor = shouldUseColor
                        ? (isDarkMenuBar ? .white : .black)
                        : outlineBase
                    drawChargingBolt(in: bodyRect, fillColor: boltColor, context: context)
                case .pluggedIn:
                    let plugColor: NSColor = shouldUseColor
                        ? (isDarkMenuBar ? .white : .black)
                        : outlineBase
                    drawPlugSymbol(in: bodyRect, fillColor: plugColor, context: context)
                case .none:
                    break
                }
            } else {
                drawUnavailableSlash(in: bodyRect, color: outlineBase, context: context)
            }

            context.endTransparencyLayer()
            context.restoreGState()
            return true
        }

        image.isTemplate = !shouldUseColor
        return image
    }

    private static func drawChargingBolt(
        in bodyRect: CGRect,
        fillColor: NSColor,
        context: CGContext
    ) {
        let cx = bodyRect.midX
        let cy = bodyRect.midY

        let bolt = NSBezierPath()
        bolt.move(to: NSPoint(x: cx + 1.1, y: cy + 5.6))
        bolt.line(to: NSPoint(x: cx - 3.3, y: cy - 0.5))
        bolt.line(to: NSPoint(x: cx - 0.3, y: cy - 0.5))
        bolt.line(to: NSPoint(x: cx - 1.1, y: cy - 5.6))
        bolt.line(to: NSPoint(x: cx + 3.3, y: cy + 0.5))
        bolt.line(to: NSPoint(x: cx + 0.3, y: cy + 0.5))
        bolt.close()
        bolt.lineJoinStyle = .round

        // Clear knockout halo prevents visual bleeding against the fill bar.
        context.saveGState()
        context.setBlendMode(.clear)
        bolt.lineWidth = 1.9
        bolt.stroke()
        context.restoreGState()

        fillColor.setFill()
        bolt.fill()
    }

    private static func drawPlugSymbol(
        in bodyRect: CGRect,
        fillColor: NSColor,
        context: CGContext
    ) {
        let cx = bodyRect.midX
        let cy = bodyRect.midY

        // Horizontal compact AC plug silhouette.
        let plugBody = NSBezierPath()
        plugBody.move(to: NSPoint(x: cx - 1.6, y: cy - 2.9))
        plugBody.line(to: NSPoint(x: cx - 1.6, y: cy + 2.9))
        plugBody.line(to: NSPoint(x: cx + 0.4, y: cy + 2.9))
        plugBody.curve(
            to: NSPoint(x: cx + 3.0, y: cy),
            controlPoint1: NSPoint(x: cx + 2.0, y: cy + 2.9),
            controlPoint2: NSPoint(x: cx + 3.0, y: cy + 1.6)
        )
        plugBody.curve(
            to: NSPoint(x: cx + 0.4, y: cy - 2.9),
            controlPoint1: NSPoint(x: cx + 3.0, y: cy - 1.6),
            controlPoint2: NSPoint(x: cx + 2.0, y: cy - 2.9)
        )
        plugBody.close()

        let upperProng = NSBezierPath(
            roundedRect: CGRect(x: cx - 4.3, y: cy + 0.9, width: 2.9, height: 1.15),
            xRadius: 0.4,
            yRadius: 0.4
        )
        let lowerProng = NSBezierPath(
            roundedRect: CGRect(x: cx - 4.3, y: cy - 2.05, width: 2.9, height: 1.15),
            xRadius: 0.4,
            yRadius: 0.4
        )
        let cord = NSBezierPath(
            roundedRect: CGRect(x: cx + 2.6, y: cy - 0.6, width: 2.6, height: 1.2),
            xRadius: 0.4,
            yRadius: 0.4
        )

        let combined = NSBezierPath()
        combined.append(plugBody)
        combined.append(upperProng)
        combined.append(lowerProng)
        combined.append(cord)

        context.saveGState()
        context.setBlendMode(.clear)
        combined.lineWidth = 1.6
        combined.stroke()
        combined.fill()
        context.restoreGState()

        fillColor.setFill()
        combined.fill()
    }

    private static func drawUnavailableSlash(
        in bodyRect: CGRect,
        color: NSColor,
        context: CGContext
    ) {
        let slash = NSBezierPath()
        slash.move(to: NSPoint(x: bodyRect.midX - 5.2, y: bodyRect.midY - 3.6))
        slash.line(to: NSPoint(x: bodyRect.midX + 5.2, y: bodyRect.midY + 3.6))
        slash.lineCapStyle = .round

        context.saveGState()
        context.setBlendMode(.clear)
        slash.lineWidth = 2.4
        slash.stroke()
        context.restoreGState()

        slash.lineWidth = 1.2
        color.withAlphaComponent(0.75).setStroke()
        slash.stroke()
    }
}
#endif
