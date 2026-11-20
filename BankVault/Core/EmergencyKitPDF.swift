import AppKit
import CoreText

/// Lays the kit out on A4 pages. With a password, the PDF is encrypted (it asks for it on open).
enum EmergencyKitPDF {
    static let page = CGRect(x: 0, y: 0, width: 595, height: 842)
    static let margin: CGFloat = 50
    static let labelWidth: CGFloat = 165

    static func make(_ kit: EmergencyKit, password: String?, date: Date = Date()) -> Data {
        let text = attributed(kit, date: date)
        let data = NSMutableData()
        var info: [CFString: Any] = [kCGPDFContextTitle: "Emergency Kit", kCGPDFContextCreator: "Asterism"]
        if let password, !password.isEmpty {
            info[kCGPDFContextUserPassword] = password
            info[kCGPDFContextOwnerPassword] = password
            info[kCGPDFContextEncryptionKeyLength] = 128
        }
        var box = page
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let ctx = CGContext(consumer: consumer, mediaBox: &box, info as CFDictionary) else { return Data() }

        let framesetter = CTFramesetterCreateWithAttributedString(text)
        let body = CGRect(x: margin, y: margin + 24, width: page.width - margin * 2, height: page.height - margin * 2 - 24)
        var start = 0, number = 1
        repeat {
            ctx.beginPDFPage(nil)
            let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: start, length: 0), CGPath(rect: body, transform: nil), nil)
            CTFrameDraw(frame, ctx)
            footer(ctx, number: number, date: date)
            ctx.endPDFPage()
            let visible = CTFrameGetVisibleStringRange(frame)
            guard visible.length > 0 else { break }
            start += visible.length
            number += 1
        } while start < text.length
        ctx.closePDF()
        return data as Data
    }

    private static func footer(_ ctx: CGContext, number: Int, date: Date) {
        let s = NSAttributedString(string: "Emergency Kit · Confidential · \(date.formatted(date: .abbreviated, time: .omitted)) · Page \(number)",
                                   attributes: [.font: NSFont.systemFont(ofSize: 8), .foregroundColor: NSColor(white: 0.5, alpha: 1)])
        let line = CTLineCreateWithAttributedString(s)
        ctx.textPosition = CGPoint(x: margin, y: margin - 10)
        CTLineDraw(line, ctx)
    }

    // MARK: Text

    static func attributed(_ kit: EmergencyKit, date: Date) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let ink = NSColor(white: 0.1, alpha: 1), soft = NSColor(white: 0.42, alpha: 1)
        let accent = NSColor(srgbRed: 0.0, green: 0.36, blue: 0.75, alpha: 1)
        func para(spacingBefore: CGFloat = 0, after: CGFloat = 0, indent: CGFloat = 0, tab: Bool = false) -> NSParagraphStyle {
            let p = NSMutableParagraphStyle()
            p.paragraphSpacingBefore = spacingBefore
            p.paragraphSpacing = after
            p.lineSpacing = 1.5
            if tab {
                p.tabStops = [NSTextTab(textAlignment: .left, location: labelWidth)]
                p.headIndent = labelWidth
            }
            p.firstLineHeadIndent = indent
            return p
        }
        func add(_ s: String, _ font: NSFont, _ color: NSColor, _ p: NSParagraphStyle) {
            out.append(NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: p]))
        }

        add("Emergency Kit\n", .systemFont(ofSize: 26, weight: .bold), ink, para(after: 2))
        add((kit.owner.isEmpty ? "" : "\(kit.owner) · ") + "Prepared \(date.formatted(date: .long, time: .omitted))\n",
            .systemFont(ofSize: 11), soft, para(after: 10))
        add("This lists what's needed to take care of my accounts if I can't. Keep it somewhere safe and private. "
            + "Everything here, with document scans and the rest, is in my Asterism app on my Mac.\n",
            .systemFont(ofSize: 10.5), ink, para(after: 6))

        for section in kit.sections {
            add(section.title.uppercased() + "\n", .systemFont(ofSize: 11, weight: .bold), accent, para(spacingBefore: 18, after: 4))
            if !section.intro.isEmpty { add(section.intro + "\n", .systemFont(ofSize: 9.5), soft, para(after: 4)) }
            for block in section.blocks {
                if !block.heading.isEmpty {
                    add(block.heading + "\n", .systemFont(ofSize: 11.5, weight: .semibold), ink, para(spacingBefore: 8, after: 2))
                }
                for row in block.rows {
                    if row.label.isEmpty {
                        add(row.value + "\n", .systemFont(ofSize: 10.5), ink, para(after: 3))
                    } else {
                        let p = para(after: 2, tab: true)
                        let line = NSMutableAttributedString(string: row.label + "\t", attributes: [.font: NSFont.systemFont(ofSize: 9.5), .foregroundColor: soft, .paragraphStyle: p])
                        // A line separator keeps later lines of the value in the value column.
                        let value = row.value.replacingOccurrences(of: "\n", with: "\u{2028}")
                        line.append(NSAttributedString(string: value + "\n", attributes: [.font: NSFont.systemFont(ofSize: 10.5), .foregroundColor: ink, .paragraphStyle: p]))
                        out.append(line)
                    }
                }
            }
        }
        return out
    }
}
