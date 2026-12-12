import AppKit
import Foundation

final class StatusBarMonitorRenderer {
    private let cpuBlockWidth: CGFloat = 30
    private let dividerSpacing: CGFloat = 7
    private let networkBlockWidth: CGFloat = 48
    private let canvasHeight: CGFloat = 22

    func requiredWidth(showCPU: Bool, showNetwork: Bool) -> CGFloat {
        var width: CGFloat = 0
        if showCPU {
            width += cpuBlockWidth
        }
        if showCPU && showNetwork {
            width += dividerSpacing
        }
        if showNetwork {
            width += networkBlockWidth
        }
        return max(30, width)
    }

    /// Renders a template NSImage so NSStatusBarButton automatically handles:
    /// - active screen vs. dimmed inactive secondary screen tinting
    /// - light/dark menu bar appearance adaptation
    /// - native pressed/active highlight inversion
    /// - per-display Retina backing scale rasterization
    func renderTemplateImage(
        cpuUsage: Double,
        uploadRate: Double,
        downloadRate: Double,
        showCPU: Bool,
        showNetwork: Bool
    ) -> NSImage {
        let width = requiredWidth(showCPU: showCPU, showNetwork: showNetwork)
        let size = NSSize(width: width, height: canvasHeight)
        let cpuText = ByteRateFormatter.percentString(cpuUsage)
        let upText = "↑ \(ByteRateFormatter.compactRate(uploadRate))"
        let downText = "↓ \(ByteRateFormatter.compactRate(downloadRate))"
        let cpuBlockWidth = self.cpuBlockWidth
        let dividerSpacing = self.dividerSpacing
        let networkBlockWidth = self.networkBlockWidth

        let image = NSImage(size: size, flipped: true) { rect in
            let topRowY = max(1, (rect.height - 20) / 2)
            let bottomRowY = topRowY + 10
            var cursorX: CGFloat = 0

            // For template images, AppKit uses alpha only and applies the system menu bar foreground color.
            let primaryColor = NSColor.black

            let leftAlign = NSMutableParagraphStyle()
            leftAlign.alignment = .left
            leftAlign.lineBreakMode = .byClipping

            let centerAlign = NSMutableParagraphStyle()
            centerAlign.alignment = .center
            centerAlign.lineBreakMode = .byClipping

            if showCPU {
                let labelAttrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: 7.5, weight: .semibold),
                    .foregroundColor: primaryColor,
                    .paragraphStyle: centerAlign
                ]

                let valueAttrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .semibold),
                    .foregroundColor: primaryColor,
                    .paragraphStyle: centerAlign
                ]

                let cpuValueRect = NSRect(x: cursorX, y: topRowY - 0.5, width: cpuBlockWidth, height: 11.5)
                let cpuLabelRect = NSRect(x: cursorX, y: topRowY + 10.5, width: cpuBlockWidth, height: 9.5)

                (cpuText as NSString).draw(in: cpuValueRect, withAttributes: valueAttrs)
                ("CPU" as NSString).draw(in: cpuLabelRect, withAttributes: labelAttrs)

                cursorX += cpuBlockWidth
            }

            if showCPU && showNetwork {
                let dividerX = cursorX + floor(dividerSpacing / 2)
                let dividerRect = NSRect(x: dividerX, y: topRowY + 3, width: 0.75, height: 14)
                primaryColor.withAlphaComponent(0.35).setFill()
                NSBezierPath(rect: dividerRect).fill()
                cursorX += dividerSpacing
            }

            if showNetwork {
                let netFont = NSFont.monospacedDigitSystemFont(ofSize: 8.5, weight: .medium)
                let netAttrs: [NSAttributedString.Key: Any] = [
                    .font: netFont,
                    .foregroundColor: primaryColor,
                    .paragraphStyle: leftAlign
                ]

                let upRect = NSRect(x: cursorX, y: topRowY - 0.5, width: networkBlockWidth, height: 10.5)
                let downRect = NSRect(x: cursorX, y: bottomRowY - 0.5, width: networkBlockWidth, height: 10.5)

                (upText as NSString).draw(in: upRect, withAttributes: netAttrs)
                (downText as NSString).draw(in: downRect, withAttributes: netAttrs)
            }

            return true
        }

        image.isTemplate = true
        return image
    }
}
