import CoreGraphics
import Foundation

// Straight path segments of one PDF page, in page space (points, Y up), read from the
// content stream with the current transformation matrix applied. Curves keep only their
// end point; text and images are ignored. Used to check printed scale against geometry.
enum PDFVectorScan {
    struct Segment { let a: CGPoint; let b: CGPoint }

    static func segments(of page: CGPDFPage) -> [Segment] {
        guard let table = CGPDFOperatorTableCreate() else { return [] }
        CGPDFOperatorTableSetCallback(table, "q") { _, info in let s = scanState(info); s.stack.append(s.ctm) }
        CGPDFOperatorTableSetCallback(table, "Q") { _, info in let s = scanState(info); if let t = s.stack.popLast() { s.ctm = t } }
        CGPDFOperatorTableSetCallback(table, "cm") { scanner, info in
            guard let n = scanNumbers(scanner, 6) else { return }
            let s = scanState(info); s.ctm = CGAffineTransform(a: n[0], b: n[1], c: n[2], d: n[3], tx: n[4], ty: n[5]).concatenating(s.ctm)
        }
        CGPDFOperatorTableSetCallback(table, "m") { scanner, info in
            guard let n = scanNumbers(scanner, 2) else { return }
            let s = scanState(info); s.current = CGPoint(x: n[0], y: n[1]); s.start = s.current
        }
        CGPDFOperatorTableSetCallback(table, "l") { scanner, info in
            guard let n = scanNumbers(scanner, 2) else { return }
            let s = scanState(info), p = CGPoint(x: n[0], y: n[1])
            if let c = s.current { s.add(c, p) }; s.current = p
        }
        CGPDFOperatorTableSetCallback(table, "c") { scanner, info in
            guard let n = scanNumbers(scanner, 6) else { return }
            scanState(info).current = CGPoint(x: n[4], y: n[5])
        }
        CGPDFOperatorTableSetCallback(table, "h") { _, info in
            let s = scanState(info); if let c = s.current, let st = s.start, c != st { s.add(c, st) }; s.current = s.start
        }
        CGPDFOperatorTableSetCallback(table, "re") { scanner, info in
            guard let n = scanNumbers(scanner, 4) else { return }
            let s = scanState(info)
            let p = [CGPoint(x: n[0], y: n[1]), CGPoint(x: n[0] + n[2], y: n[1]), CGPoint(x: n[0] + n[2], y: n[1] + n[3]), CGPoint(x: n[0], y: n[1] + n[3])]
            for i in 0..<4 { s.add(p[i], p[(i + 1) % 4]) }
            s.current = p[0]; s.start = p[0]
        }
        let state = ScanState()
        let stream = CGPDFContentStreamCreateWithPage(page)
        let scanner = CGPDFScannerCreate(stream, table, Unmanaged.passUnretained(state).toOpaque())
        CGPDFScannerScan(scanner)
        CGPDFScannerRelease(scanner); CGPDFContentStreamRelease(stream); CGPDFOperatorTableRelease(table)
        return state.segments
    }

    // Points per millimetre of the building at 1:denominator on paper.
    static func pointsPerMM(scale denominator: Double) -> Double { 72.0 / 25.4 / denominator }
}

private final class ScanState {
    var ctm = CGAffineTransform.identity
    var stack: [CGAffineTransform] = []
    var current: CGPoint?
    var start: CGPoint?
    var segments: [PDFVectorScan.Segment] = []
    func add(_ a: CGPoint, _ b: CGPoint) { segments.append(PDFVectorScan.Segment(a: a.applying(ctm), b: b.applying(ctm))) }
}

private func scanNumbers(_ scanner: CGPDFScannerRef, _ count: Int) -> [CGFloat]? {
    var values: [CGFloat] = []
    for _ in 0..<count {
        var value: CGPDFReal = 0
        guard CGPDFScannerPopNumber(scanner, &value) else { return nil }
        values.insert(value, at: 0)
    }
    return values
}
private func scanState(_ info: UnsafeMutableRawPointer?) -> ScanState { Unmanaged<ScanState>.fromOpaque(info!).takeUnretainedValue() }
