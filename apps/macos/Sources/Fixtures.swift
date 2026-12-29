import Foundation
import CoreGraphics
import CoreText

enum Fixtures {
    static let titles = ["A-101  PLANTA ARQUITECTONICA", "A-102  PLANTA DE CUBIERTA", "A-201  SECCION LONGITUDINAL", "A-301  ELEVACION SUR", "A-401  DETALLES CONSTRUCTIVOS", "A-601  CUADRO DE ACABADOS"]

    static func generate(at root: URL) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try makePDF(at: root.appendingPathComponent("demo-r0.pdf"), revised: false)
        try makePDF(at: root.appendingPathComponent("demo-r1.pdf"), revised: true)
    }

    static func makePDF(at url: URL, revised: Bool, count: Int = 6) throws {
        var mediaBox = CGRect(x: 0, y: 0, width: 1190.55, height: 841.89)
        guard let consumer = CGDataConsumer(url: url as CFURL),
              let context = CGContext(consumer: consumer, mediaBox: &mediaBox, [kCGPDFContextTitle: "Drawings · Casa del patio · Demostración", kCGPDFContextCreator: "Drawings Pilot Fixtures"] as CFDictionary) else {
            throw PilotError.message("No se pudo generar el PDF de prueba.")
        }
        for i in 0..<count {
            context.beginPDFPage(nil)
            drawSheet(context, index: i % 6, revised: revised)
            context.endPDFPage()
        }
        context.closePDF()
    }

    private static func text(_ context: CGContext, _ value: String, at point: CGPoint, size: CGFloat = 10, bold: Bool = false, color: CGColor? = nil) {
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName((bold ? "Helvetica-Bold" : "Helvetica") as CFString, size, nil),
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color ?? CGColor(gray: 0.20, alpha: 1)
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: value, attributes: attributes))
        context.textPosition = point
        CTLineDraw(line, context)
    }

    private static func line(_ c: CGContext, _ points: [CGPoint], width: CGFloat = 0.6, gray: CGFloat = 0.35) {
        guard let first = points.first else { return }
        c.setStrokeColor(CGColor(gray: gray, alpha: 1)); c.setLineWidth(width)
        c.beginPath(); c.move(to: first); for p in points.dropFirst() { c.addLine(to: p) }; c.strokePath()
    }
    private static func rect(_ c: CGContext, _ rect: CGRect, width: CGFloat = 1, fill: CGFloat? = nil) {
        if let fill { c.setFillColor(CGColor(gray: fill, alpha: 1)); c.fill(rect) }
        c.setStrokeColor(CGColor(gray: 0.25, alpha: 1)); c.setLineWidth(width); c.stroke(rect)
    }

    private static func drawSheet(_ c: CGContext, index: Int, revised: Bool) {
        c.setFillColor(CGColor(gray: 1, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 1191, height: 842))
        // The first text is also the searchable sheet title.
        text(c, titles[index], at: CGPoint(x: 47, y: 786), size: 15, bold: true)
        text(c, "CASA DEL PATIO  /  ESTUDIO DE ARQUITECTURA", at: CGPoint(x: 47, y: 768), size: 8)
        rect(c, CGRect(x: 30, y: 30, width: 1130, height: 782), width: 0.7)
        line(c, [CGPoint(x: 985, y: 30), CGPoint(x: 985, y: 812)])
        text(c, "drawings", at: CGPoint(x: 1005, y: 774), size: 24, bold: true)
        text(c, "PILOT / 01", at: CGPoint(x: 1005, y: 751), size: 9)
        line(c, [CGPoint(x: 985, y: 720), CGPoint(x: 1160, y: 720)])
        text(c, "PROYECTO", at: CGPoint(x: 1005, y: 693), size: 7)
        text(c, "Casa del patio", at: CGPoint(x: 1005, y: 672), size: 13, bold: true)
        text(c, "DEMOSTRACION", at: CGPoint(x: 1005, y: 644), size: 8)
        text(c, "Geometria sintetica", at: CGPoint(x: 1005, y: 626), size: 8)
        text(c, "Sin uso constructivo", at: CGPoint(x: 1005, y: 611), size: 8)
        line(c, [CGPoint(x: 985, y: 587), CGPoint(x: 1160, y: 587)])
        for (offset, pair) in [("DISCIPLINA", "Arquitectura"), ("ESTADO", "Recibida / no emitida"), ("REVISION", revised ? "R01" : "R00"), ("FECHA", "28 OCT 2026"), ("PAPEL", "ISO A3 / horizontal")].enumerated() {
            let y = CGFloat(559 - offset * 57)
            text(c, pair.0, at: CGPoint(x: 1005, y: y), size: 7)
            text(c, pair.1, at: CGPoint(x: 1005, y: y - 18), size: 10, bold: true)
        }
        text(c, String(titles[index].prefix(5)), at: CGPoint(x: 1005, y: 120), size: 29, bold: true)
        text(c, "\(index + 1) / 6", at: CGPoint(x: 1005, y: 96), size: 10)
        text(c, "NO MEDIR SOBRE ESTE DEMO", at: CGPoint(x: 47, y: 52), size: 7)
        text(c, "DRAWINGS  /  PLANOS DE PRUEBA ORIGINALES", at: CGPoint(x: 47, y: 39), size: 6)
        if index == 0 || index == 1 { plan(c, roof: index == 1, revised: revised) }
        else if index == 2 || index == 3 { elevation(c, section: index == 2, revised: revised) }
        else if index == 4 { details(c) }
        else { schedule(c) }
    }

    private static func plan(_ c: CGContext, roof: Bool, revised: Bool) {
        // Grid axes.
        c.saveGState(); c.setLineDash(phase: 0, lengths: [8, 4, 1, 4])
        for (i, x) in [150.0, 375, 600, 825].enumerated() {
            line(c, [CGPoint(x: x, y: 160), CGPoint(x: x, y: 728)], width: 0.4, gray: 0.7)
            c.setFillColor(CGColor(gray: 1, alpha: 1)); c.fillEllipse(in: CGRect(x: x - 11, y: 723, width: 22, height: 22))
            c.setStrokeColor(CGColor(gray: 0.4, alpha: 1)); c.strokeEllipse(in: CGRect(x: x - 11, y: 723, width: 22, height: 22))
            text(c, "\(i + 1)", at: CGPoint(x: x - 3, y: 731), size: 9)
        }
        c.restoreGState()
        // Main footprint and wall thickness.
        rect(c, CGRect(x: 150, y: 210, width: 675, height: 450), width: 5, fill: 0.96)
        rect(c, CGRect(x: 162, y: 222, width: 651, height: 426), width: 0.8, fill: 1)
        rect(c, CGRect(x: 375, y: 360, width: 225, height: 170), width: 5, fill: 0.96)
        rect(c, CGRect(x: 387, y: 372, width: 201, height: 146), width: 0.7, fill: 0.98)
        if roof {
            c.saveGState(); c.setLineDash(phase: 0, lengths: [4, 4])
            line(c, [CGPoint(x: 162, y: 648), CGPoint(x: 375, y: 530), CGPoint(x: 162, y: 222)], gray: 0.6)
            line(c, [CGPoint(x: 813, y: 648), CGPoint(x: 600, y: 530), CGPoint(x: 813, y: 222)], gray: 0.6)
            line(c, [CGPoint(x: 162, y: 648), CGPoint(x: 813, y: 648)], gray: 0.6)
            c.restoreGState()
            text(c, "CUBIERTA PLANA", at: CGPoint(x: 215, y: 450), size: 10)
            text(c, "PENDIENTE 2%", at: CGPoint(x: 638, y: 450), size: 9)
        } else {
            // Interior divisions and furnishings.
            line(c, [CGPoint(x: 375, y: 530), CGPoint(x: 375, y: 660)], width: 5)
            line(c, [CGPoint(x: 600, y: 530), CGPoint(x: 600, y: 660)], width: 5)
            line(c, [CGPoint(x: 150, y: 360), CGPoint(x: 310, y: 360)], width: 5)
            line(c, [CGPoint(x: 665, y: 360), CGPoint(x: 825, y: 360)], width: 5)
            rect(c, CGRect(x: 198, y: 549, width: 116, height: 67), width: 0.8, fill: 0.96)
            rect(c, CGRect(x: 204, y: 590, width: 45, height: 19), width: 0.5)
            rect(c, CGRect(x: 257, y: 590, width: 45, height: 19), width: 0.5)
            rect(c, CGRect(x: 657, y: 550, width: 116, height: 67), width: 0.8, fill: 0.96)
            rect(c, CGRect(x: 663, y: 591, width: 45, height: 19), width: 0.5)
            rect(c, CGRect(x: 716, y: 591, width: 45, height: 19), width: 0.5)
            rect(c, CGRect(x: 196, y: 260, width: 120, height: 45), width: 0.8, fill: 0.95)
            rect(c, CGRect(x: 218, y: 318, width: 75, height: 24), width: 0.5)
            rect(c, CGRect(x: 675, y: 253, width: 100, height: 50), width: 0.8)
            for x in [687.0, 727, 767] { c.strokeEllipse(in: CGRect(x: x - 10, y: 315, width: 20, height: 20)) }
            text(c, "DORMITORIO 01", at: CGPoint(x: 218, y: 498), size: 9)
            text(c, "DORMITORIO 02", at: CGPoint(x: 665, y: 498), size: 9)
            text(c, "ESTANCIA", at: CGPoint(x: 227, y: 241), size: 9)
            text(c, "COCINA / COMEDOR", at: CGPoint(x: 659, y: 241), size: 9)
            text(c, "ACCESO", at: CGPoint(x: 468, y: 270), size: 9)
            // Openings.
            c.setStrokeColor(CGColor(gray: 1, alpha: 1)); c.setLineWidth(7)
            c.move(to: CGPoint(x: 438, y: 210)); c.addLine(to: CGPoint(x: 540, y: 210)); c.strokePath()
            line(c, [CGPoint(x: 438, y: 210), CGPoint(x: 438, y: 310)], width: 0.6)
            c.setLineWidth(0.5); c.addArc(center: CGPoint(x: 438, y: 210), radius: 100, startAngle: 0, endAngle: .pi / 2, clockwise: false); c.strokePath()
        }
        text(c, "PATIO CENTRAL", at: CGPoint(x: 441, y: 430), size: 9)
        // Landscape symbols.
        for (x, y) in [(421.0, 480.0), (550, 407)] {
            c.setStrokeColor(CGColor(gray: 0.55, alpha: 1)); c.setLineWidth(0.6)
            c.strokeEllipse(in: CGRect(x: x - 19, y: y - 19, width: 38, height: 38))
            line(c, [CGPoint(x: x - 14, y: y), CGPoint(x: x + 14, y: y)], width: 0.4, gray: 0.6)
            line(c, [CGPoint(x: x, y: y - 14), CGPoint(x: x, y: y + 14)], width: 0.4, gray: 0.6)
        }
        // Dimension strings and witness lines.
        line(c, [CGPoint(x: 150, y: 185), CGPoint(x: 825, y: 185)], width: 0.5)
        for x in [150.0, 375, 600, 825] {
            line(c, [CGPoint(x: x, y: 173), CGPoint(x: x, y: 204)], width: 0.4)
            line(c, [CGPoint(x: x - 4, y: 181), CGPoint(x: x + 4, y: 189)], width: 1)
        }
        for (x, label) in [(241.0, "4.50"), (468, "4.50"), (691, "4.50")] { text(c, label, at: CGPoint(x: x, y: 190), size: 8) }
        text(c, "13.50", at: CGPoint(x: 473, y: 156), size: 9)
        line(c, [CGPoint(x: 865, y: 210), CGPoint(x: 865, y: 660)], width: 0.5)
        text(c, "9.00", at: CGPoint(x: 875, y: 435), size: 9)
        // North arrow and scale bar.
        line(c, [CGPoint(x: 900, y: 650), CGPoint(x: 900, y: 709), CGPoint(x: 891, y: 689), CGPoint(x: 909, y: 689), CGPoint(x: 900, y: 709)], width: 1)
        text(c, "N", at: CGPoint(x: 896, y: 718), size: 10, bold: true)
        line(c, [CGPoint(x: 160, y: 104), CGPoint(x: 360, y: 104)], width: 2)
        for x in [160.0, 210, 260, 310, 360] { line(c, [CGPoint(x: x, y: 100), CGPoint(x: x, y: 110)]) }
        text(c, "ESCALA GRAFICA ILUSTRATIVA", at: CGPoint(x: 160, y: 85), size: 6)
        if revised {
            line(c, [CGPoint(x: 700, y: 360), CGPoint(x: 700, y: 460)], width: 5)
            c.saveGState(); c.setLineDash(phase: 0, lengths: [5, 3]); c.setStrokeColor(CGColor(red: 0.8, green: 0.28, blue: 0.12, alpha: 1)); c.setLineWidth(1.2)
            c.stroke(CGRect(x: 665, y: 345, width: 80, height: 130)); c.restoreGState()
            text(c, "R01 / NUEVO TABIQUE", at: CGPoint(x: 690, y: 483), size: 7)
        }
    }

    private static func elevation(_ c: CGContext, section: Bool, revised: Bool) {
        line(c, [CGPoint(x: 100, y: 270), CGPoint(x: 925, y: 270)], width: 1.3)
        rect(c, CGRect(x: 155, y: 270, width: 670, height: 260), width: 3, fill: 0.97)
        rect(c, CGRect(x: 155, y: 520, width: 670, height: 20), width: 2, fill: 0.9)
        for x in [195.0, 420, 645] { rect(c, CGRect(x: x, y: 310, width: 125, height: 165), width: 2, fill: 1); line(c, [CGPoint(x: x + 62, y: 310), CGPoint(x: x + 62, y: 475)]) }
        if section {
            rect(c, CGRect(x: 155, y: 250, width: 670, height: 20), width: 2, fill: 0.85)
            for x in stride(from: 160.0, to: 825, by: 12) { line(c, [CGPoint(x: x, y: 250), CGPoint(x: x + 20, y: 270)], width: 0.35) }
        }
        for (y, value) in [(270.0, "+0.00"), (530, "+3.20")] { line(c, [CGPoint(x: 840, y: y), CGPoint(x: 925, y: y)]); text(c, value, at: CGPoint(x: 866, y: y + 7), size: 10) }
        text(c, section ? "SECCION A-A" : "ELEVACION SUR", at: CGPoint(x: 375, y: 184), size: 13, bold: true)
    }
    private static func details(_ c: CGContext) {
        for i in 0..<3 {
            let x = CGFloat(140 + i * 270)
            rect(c, CGRect(x: x, y: 310, width: 120, height: 270), width: 2, fill: 0.95)
            rect(c, CGRect(x: x - 20, y: 300, width: 160, height: 20), width: 2, fill: 0.8)
            for y in stride(from: 320.0, to: 580, by: 18) { line(c, [CGPoint(x: x, y: y), CGPoint(x: x + 120, y: y)]) }
            line(c, [CGPoint(x: x + 120, y: 540), CGPoint(x: x + 175, y: 610), CGPoint(x: x + 205, y: 610)])
            text(c, "D-0\(i + 1)", at: CGPoint(x: x + 25, y: 230), size: 15, bold: true)
            text(c, ["ENCUENTRO MURO", "APOYO DE LOSA", "PRETIL DE CUBIERTA"][i], at: CGPoint(x: x - 8, y: 206), size: 8)
        }
    }
    private static func schedule(_ c: CGContext) {
        let rows = ["CLAVE        ESPACIO                        PISO                 MURO                 CIELO", "01                ESTANCIA                        CONCRETO        APLANADO         PINTURA", "02                COCINA                           PORCELANATO  CERAMICO          PINTURA", "03                DORMITORIO 01              MADERA             APLANADO         PINTURA", "04                DORMITORIO 02              MADERA             APLANADO         PINTURA", "05                PATIO                              PIEDRA              APARENTE         EXTERIOR"]
        for (index, row) in rows.enumerated() {
            let y = CGFloat(650 - index * 58)
            rect(c, CGRect(x: 100, y: y - 16, width: 820, height: 58), width: 0.5, fill: index == 0 ? 0.93 : 1)
            text(c, row, at: CGPoint(x: 118, y: y + 5), size: 9, bold: index == 0)
        }
    }
}
