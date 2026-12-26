import UIKit

// TASK-458 / SCOPE_1.9.8 §16 and `#artboard-PostcardOpen`: the framed postcard, at today's share
// card size (1080×1350) so sharing works the same way. A cream border, the picture (the world's
// snapshot, or the season's fallback frame), the checkpoint's name, "Postcard 5 of 23 · date" and
// the TrackMe World mark. Never a rider name, coordinates or a real place name.
enum PostcardRenderer {
    static let cream = UIColor(red: 1.0, green: 0.992, blue: 0.965, alpha: 1)      // #FFFDF6
    static let ink = UIColor(red: 0.067, green: 0.094, blue: 0.153, alpha: 1)      // #111827
    static let meta = UIColor(red: 0.294, green: 0.333, blue: 0.388, alpha: 1)     // #4B5563
    static let lineColor = UIColor(red: 0.278, green: 0.333, blue: 0.412, alpha: 1) // #475569
    static let brand = UIColor(red: 0.0, green: 0.467, blue: 0.714, alpha: 1)      // #0077B6
    static let pictureBackground = UIColor(red: 0.063, green: 0.161, blue: 0.239, alpha: 1)

    static func render(
        picture: UIImage?,
        title: String,
        countText: String,
        dateText: String?,
        size: CGSize = CGSize(width: Postcards.framedWidth, height: Postcards.framedHeight),
        line: String? = nil,
        maxLineCount: Int = 2,
        locale: Locale = LocalizationHelper.selectedLocale
    ) -> UIImage {
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let width = size.width
            let height = size.height
            cream.setFill()
            context.fill(CGRect(origin: .zero, size: size))

            let trimmedLine = line?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let hasLine = !trimmedLine.isEmpty
            let pad = (width * 0.045).rounded()
            let textWidth = width - pad * 2
            let titleFont = UIFont.systemFont(ofSize: width * 0.064, weight: .bold)
            let metaFont = UIFont.systemFont(ofSize: width * 0.032, weight: .regular)
            let brandFont = UIFont.systemFont(ofSize: width * 0.032, weight: .bold)

            let topGap = height * 0.024
            let titleHeight = titleFont.lineHeight * 1.08
            let titleToLineGap = height * 0.008
            let lineToMetaGap = height * 0.014
            let metaHeight = metaFont.lineHeight * 1.15

            var lineAttrs: [NSAttributedString.Key: Any]?
            var lineDrawHeight: CGFloat = 0
            if hasLine {
                let lineFontSize = width * 0.036
                let lineFont = Postcards.isItalicLine(trimmedLine, locale: locale)
                    ? UIFont.italicSystemFont(ofSize: lineFontSize)
                    : UIFont.systemFont(ofSize: lineFontSize, weight: .regular)
                let style = NSMutableParagraphStyle()
                // Use byWordWrapping so boundingRect and draw wrap across lines instead of
                // truncating to one line; .truncatesLastVisibleLine handles overflow cleanly.
                style.lineBreakMode = .byWordWrapping
                style.lineHeightMultiple = 1.35
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: lineFont,
                    .foregroundColor: lineColor,
                    .paragraphStyle: style,
                ]
                let allowedLines = max(2, min(3, maxLineCount))
                let lineHeightCap = lineFont.lineHeight * 1.4 * CGFloat(allowedLines)
                let measured = (trimmedLine as NSString).boundingRect(
                    with: CGSize(width: textWidth, height: lineHeightCap),
                    options: [.usesLineFragmentOrigin, .usesFontLeading],
                    attributes: attrs,
                    context: nil
                )
                lineDrawHeight = min(ceil(measured.height) + 4, ceil(lineHeightCap))
                lineAttrs = attrs
            }

            let captionHeight: CGFloat
            if hasLine {
                let needed = topGap + titleHeight + titleToLineGap + lineDrawHeight + lineToMetaGap + metaHeight + pad
                captionHeight = max((height * 0.25).rounded(), ceil(needed))
            } else {
                captionHeight = (height * 0.17).rounded()
            }

            let pictureRect = CGRect(x: pad, y: pad, width: textWidth, height: height - pad - captionHeight)
            let clip = UIBezierPath(roundedRect: pictureRect, cornerRadius: width * 0.022)
            context.cgContext.saveGState()
            clip.addClip()
            pictureBackground.setFill()
            context.fill(pictureRect)
            if let picture, picture.size.width > 0, picture.size.height > 0 {
                picture.draw(in: aspectFill(picture.size, in: pictureRect))
            }
            context.cgContext.restoreGState()

            let titleY = pictureRect.maxY + (hasLine ? topGap : height * 0.028)
            draw(title, font: titleFont, color: ink, in: CGRect(x: pad, y: titleY, width: textWidth, height: titleFont.lineHeight * 1.1))

            let metaLine = [countText, dateText].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
            let metaY: CGFloat
            if let lineAttrs {
                let lineY = titleY + titleHeight + titleToLineGap
                (trimmedLine as NSString).draw(
                    with: CGRect(x: pad, y: lineY, width: textWidth, height: lineDrawHeight),
                    options: [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine],
                    attributes: lineAttrs,
                    context: nil
                )
                metaY = height - pad - metaHeight
            } else {
                metaY = titleY + titleFont.lineHeight * 1.15
            }

            // Brand mark on the right: a flag symbol and "TrackMe World" (a brand name, not translated).
            let brandText = "TrackMe World"
            let brandAttributes: [NSAttributedString.Key: Any] = [.font: brandFont, .foregroundColor: brand]
            let brandSize = (brandText as NSString).size(withAttributes: brandAttributes)
            let flagSide = brandFont.pointSize * 1.05
            let brandX = width - pad - brandSize.width
            (brandText as NSString).draw(at: CGPoint(x: brandX, y: metaY), withAttributes: brandAttributes)
            let flagConfig = UIImage.SymbolConfiguration(pointSize: flagSide, weight: .semibold)
            if let flag = UIImage(systemName: "flag", withConfiguration: flagConfig)?
                .withTintColor(brand, renderingMode: .alwaysOriginal) {
                let flagRect = CGRect(x: brandX - flag.size.width - width * 0.012,
                                      y: metaY + (brandSize.height - flag.size.height) / 2,
                                      width: flag.size.width, height: flag.size.height)
                flag.draw(in: flagRect)
            }

            let metaMaxWidth = max(0, brandX - pad - flagSide - width * 0.04)
            draw(metaLine, font: metaFont, color: meta,
                 in: CGRect(x: pad, y: metaY, width: metaMaxWidth, height: metaFont.lineHeight * 1.2))
        }
    }

    /// The rect that fills `rect` with an image of `imageSize`, centered, aspect kept.
    static func aspectFill(_ imageSize: CGSize, in rect: CGRect) -> CGRect {
        let scale = max(rect.width / imageSize.width, rect.height / imageSize.height)
        let size = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
        return CGRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2, width: size.width, height: size.height)
    }

    /// One line, shrunk to fit (down to 70%) and then truncated, so long names in any of the
    /// 7 languages never run into the brand mark.
    private static func draw(_ text: String, font: UIFont, color: UIColor, in rect: CGRect) {
        guard !text.isEmpty, rect.width > 0 else { return }
        var drawFont = font
        let minimum = font.pointSize * 0.7
        while (text as NSString).size(withAttributes: [.font: drawFont]).width > rect.width,
              drawFont.pointSize > minimum {
            drawFont = drawFont.withSize(drawFont.pointSize - 1)
        }
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        (text as NSString).draw(
            with: rect,
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
            attributes: [.font: drawFont, .foregroundColor: color, .paragraphStyle: style],
            context: nil
        )
    }
}
