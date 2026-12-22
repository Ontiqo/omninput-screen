// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

import UIKit

/// This screen's settings, as every Omninput screen draws them (omninput-screen SCREENS.md, "The settings panel"): a
/// panel 560 wide (in the 1280 x 720 layout), centred over the resting screen darkened to 40%, with a title, a
/// sentence when the page has one, its lines (the chosen one outlined in green) and the keys' hint. Up and Down
/// choose, the centre button (or Return) does it, Menu (or Escape) goes back a page or closes; on an iPad, iPhone
/// or Mac a line is tapped or clicked, and a tap outside the panel closes it.
///
/// Over a computer's picture it sits at the top and leaves the picture as it is (`over`); Left and Right change the
/// chosen line (`change`), and it goes after 20 s without a press or a tap.
final class Panel: UIView, UITextFieldDelegate {
    struct Page {
        var title: String
        var text: String?
        var lines: [String]
        var chosen: Int
        var hint: String
    }

    private static let ink = UIColor(red: 0xE9 / 255, green: 0xF1 / 255, blue: 0xF5 / 255, alpha: 1)
    private static let muted = UIColor(red: 0xA3 / 255, green: 0xB3 / 255, blue: 0xBD / 255, alpha: 1)
    private static let green = UIColor(red: 0x2E / 255, green: 0xE0 / 255, blue: 0xA4 / 255, alpha: 1)

    private let box = UIView()
    private let title = UILabel()
    private let text = UILabel()
    private let hint = UILabel()
    private var rows: [UILabel] = []
    private var page = Page(title: "", text: nil, lines: [], chosen: 0, hint: "")
    private var chosen = 0
    private var choose: (Int) -> Void = { _ in }
    private var back: () -> Void = {}
    private var change: ((Int, Int) -> Void)?
    private var over = false
    private var gone: Timer?
    /// Left or Right held: the line goes on changing.
    private var again: Timer?
    private var keep: ((String) -> Void)?
    private let field = UITextField()

    var isOpen: Bool { !isHidden }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor(white: 0, alpha: 0.6)
        box.backgroundColor = UIColor(red: 0x12 / 255, green: 0x1C / 255, blue: 0x25 / 255, alpha: 1)
        box.layer.borderColor = UIColor(red: 0x22 / 255, green: 0x30 / 255, blue: 0x3B / 255, alpha: 1).cgColor
        box.layer.cornerCurve = .continuous
        addSubview(box)
        for l in [title, text, hint] { box.addSubview(l) }
        title.textColor = Panel.ink
        title.adjustsFontSizeToFitWidth = true
        title.minimumScaleFactor = 0.66
        text.textColor = Panel.muted
        text.numberOfLines = 0
        hint.textColor = Panel.muted
        hint.numberOfLines = 0
        field.textColor = Panel.ink
        field.delegate = self
        field.returnKeyType = .done
        field.autocapitalizationType = .words
        field.layer.borderColor = Panel.green.cgColor
        field.backgroundColor = Panel.green.withAlphaComponent(0.12)
        field.isHidden = true
        box.addSubview(field)
        isHidden = true
        #if os(iOS)
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
        addGestureRecognizer(tap)
        #endif
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Shows `page`; `choose` gets the line chosen, `back` is Menu's (or Escape's), `change` a line and -1 or 1.
    func show(_ page: Page, choose: @escaping (Int) -> Void, back: @escaping () -> Void, over: Bool = false, change: ((Int, Int) -> Void)? = nil) {
        self.over = over
        self.change = change
        backgroundColor = over ? .clear : UIColor(white: 0, alpha: 0.6)
        stay()
        self.page = page
        self.choose = choose
        self.back = back
        keep = nil
        field.resignFirstResponder()
        field.isHidden = true
        rows.forEach { $0.removeFromSuperview() }
        rows = page.lines.map { line in
            let l = UILabel()
            l.text = line
            l.textColor = Panel.ink
            l.lineBreakMode = .byTruncatingTail
            l.layer.cornerCurve = .continuous
            box.addSubview(l)
            return l
        }
        chosen = min(max(0, page.chosen), max(0, rows.count - 1))
        isHidden = false
        setNeedsLayout()
    }

    /// A page for typing a name: the system's keyboard opens on the field; Done keeps it, Menu leaves it.
    func ask(title: String, text: String, current: String, keep: @escaping (String) -> Void, back: @escaping () -> Void) {
        #if targetEnvironment(macCatalyst)
        let keys = "Return keeps the name · Esc leaves it"
        #elseif os(iOS)
        let keys = "Done keeps the name · tap outside to leave it"
        #else
        let keys = "Done keeps the name · Menu leaves it"
        #endif
        show(Page(title: title, text: text, lines: [], chosen: 0, hint: keys), choose: { _ in }, back: back)
        self.keep = keep
        field.text = current
        field.isHidden = false
        layoutIfNeeded()
        field.becomeFirstResponder()
    }

    /// Over a picture it goes by itself, 20 s after the last press or tap.
    private func stay() {
        gone?.invalidate()
        gone = over ? Timer.scheduledTimer(withTimeInterval: 20, repeats: false) { [weak self] _ in self?.close() } : nil
    }

    private func turn(_ way: Int) {
        guard let change, !rows.isEmpty else { return }
        change(chosen, way)
    }

    /// A press let go.
    func released() {
        again?.invalidate()
        again = nil
    }

    func close() {
        released()
        gone?.invalidate()
        field.resignFirstResponder()
        keep = nil
        isHidden = true
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        let typed = String((textField.text ?? "").prefix(64))
        let k = keep
        keep = nil
        textField.resignFirstResponder()
        k?(typed)
        return true
    }

    func textFieldDidEndEditing(_ textField: UITextField) {
        // The keyboard closed without Done (Menu on an Apple TV): the name stays, back to the list.
        if keep != nil {
            keep = nil
            back()
        }
    }

    /// Presses while open; true when the panel took them.
    func pressed(_ presses: Set<UIPress>) -> Bool {
        if keep != nil {
            // Escape on a Mac's keyboard leaves the name as it was.
            if presses.contains(where: { $0.key?.keyCode == .keyboardEscape }) {
                field.resignFirstResponder()
                return true
            }
            return false
        }
        stay()
        released()
        for p in presses {
            var type = p.type
            if let key = p.key {
                switch key.keyCode {
                case .keyboardUpArrow: type = .upArrow
                case .keyboardDownArrow: type = .downArrow
                case .keyboardLeftArrow: type = .leftArrow
                case .keyboardRightArrow: type = .rightArrow
                case .keyboardReturnOrEnter, .keypadEnter, .keyboardSpacebar: type = .select
                case .keyboardEscape: type = .menu
                default: break
                }
            }
            switch type {
            case .upArrow: if !rows.isEmpty { move(to: (chosen + rows.count - 1) % rows.count) }
            case .downArrow: if !rows.isEmpty { move(to: (chosen + 1) % rows.count) }
            case .leftArrow, .rightArrow:
                guard change != nil else { break }
                let way = type == .leftArrow ? -1 : 1
                turn(way)
                let first = Date().addingTimeInterval(0.5)
                let t = Timer(fire: first, interval: 0.1, repeats: true) { [weak self] _ in
                    self?.stay()
                    self?.turn(way)
                }
                RunLoop.main.add(t, forMode: .common)
                again = t
            case .select: if !rows.isEmpty { choose(chosen) }
            case .menu: back()
            case .playPause: close()
            default: continue
            }
            return true
        }
        return true
    }

    /// A swipe on the Apple TV remote's surface: up or down moves the line chosen, left or right changes it.
    func swiped(_ d: UISwipeGestureRecognizer.Direction) {
        guard !rows.isEmpty, keep == nil else { return }
        stay()
        switch d {
        case .up: move(to: (chosen + rows.count - 1) % rows.count)
        case .down: move(to: (chosen + 1) % rows.count)
        default: turn(d == .left ? -1 : 1)
        }
    }

    private func move(to i: Int) {
        chosen = i
        setNeedsLayout()
    }

    #if os(iOS)
    @objc private func tapped(_ g: UITapGestureRecognizer) {
        let p = g.location(in: box)
        if !box.bounds.contains(p) {
            close()
            return
        }
        // The gap between two lines belongs to the nearer one.
        let gap = rows.count > 1 ? (rows[1].frame.minY - rows[0].frame.maxY) / 2 : 0
        if let i = rows.firstIndex(where: { $0.frame.insetBy(dx: 0, dy: -gap).contains(p) }) {
            move(to: i)
            stay()
            // A line that changes: its left half is Left, its right half Right.
            if change != nil, page.lines[i].hasPrefix("◀") { turn(p.x < box.bounds.midX ? -1 : 1) } else { choose(i) }
        }
    }
    #endif

    override func layoutSubviews() {
        super.layoutSubviews()
        var k = min(bounds.width / 1280, bounds.height / 720)
        #if os(iOS)
        // Read and tapped in the hand: a phone's panel keeps lines a finger can hit (45 points) and 18-point words,
        // as wide as the phone allows, however far the rest of the layout shrinks.
        k = max(k, 0.75)
        #endif
        place(k)
        // A page with more lines than a short screen holds: as large as fits.
        let room = bounds.height - safeAreaInsets.top - safeAreaInsets.bottom - 16
        if box.frame.height > room, room > 0 { place(k * room / box.frame.height) }
    }

    private func place(_ k: CGFloat) {
        let pad = 28 * k
        let w = min(560 * k, bounds.width - safeAreaInsets.left - safeAreaInsets.right - 32)
        let inner = w - 2 * pad
        let big = page.lines.count <= 7
        let (size, step): (CGFloat, CGFloat) = big ? (24, 60) : (19, 42)
        // The title as large as fits, 30 at most.
        title.font = .boldSystemFont(ofSize: 30 * k)
        text.font = .systemFont(ofSize: 20 * k)
        hint.font = .systemFont(ofSize: 18 * k)
        title.text = page.title
        text.text = page.text
        hint.text = page.hint
        var y = pad
        title.frame = CGRect(x: pad, y: y, width: inner, height: 38 * k)
        y += 38 * k + 16 * k
        if page.text != nil {
            let h = text.sizeThatFits(CGSize(width: inner - 18 * k, height: .greatestFiniteMagnitude)).height
            text.frame = CGRect(x: pad + 18 * k, y: y, width: inner - 18 * k, height: h)
            text.isHidden = false
            y += h + 10 * k
        } else {
            text.isHidden = true
        }
        if !field.isHidden {
            field.font = .systemFont(ofSize: 24 * k)
            field.frame = CGRect(x: pad, y: y, width: inner, height: 52 * k)
            field.layer.cornerRadius = 12 * k
            field.layer.borderWidth = max(2, 2 * k)
            field.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 18 * k, height: 1))
            field.leftViewMode = .always
            y += 52 * k + 8 * k
        }
        // The lines a little smaller together when the longest doesn't fit (a narrow iPhone); past 0.8 it's cut short.
        let room = inner - 36 * k
        let longest = page.lines.map { ($0 as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: size * k)]).width }.max() ?? 0
        let rowSize = size * k * (longest > room ? max(0.8, room / longest * 0.99) : 1)
        for (i, row) in rows.enumerated() {
            row.font = .systemFont(ofSize: rowSize)
            row.frame = CGRect(x: pad, y: y, width: inner, height: (step - 8) * k)
            row.layer.cornerRadius = 12 * k
            let on = i == chosen
            row.layer.borderWidth = on ? max(2, 2 * k) : 0
            row.layer.borderColor = Panel.green.cgColor
            row.backgroundColor = on ? Panel.green.withAlphaComponent(0.12) : .clear
            // The words 18 in from the outline.
            row.text = page.lines[i]
            row.drawsIndent(18 * k)
            y += step * k
        }
        y += 6 * k
        let hh = hint.sizeThatFits(CGSize(width: inner, height: .greatestFiniteMagnitude)).height
        hint.frame = CGRect(x: pad, y: y, width: inner, height: hh)
        y += hh + pad
        box.layer.cornerRadius = 18 * k
        box.layer.borderWidth = max(1, k)
        var top = over ? safeAreaInsets.top + 16 * k : max(16 * k, (bounds.height - y) / 2)
        #if os(iOS) && !targetEnvironment(macCatalyst)
        // Typing a name: at the top, clear of the keyboard.
        if !field.isHidden { top = safeAreaInsets.top + 16 }
        #endif
        box.frame = CGRect(x: (bounds.width - w) / 2, y: top, width: w, height: y)
    }
}

private extension UILabel {
    /// A label's words indented from its left edge (its background and outline still fill it).
    func drawsIndent(_ inset: CGFloat) {
        let style = NSMutableParagraphStyle()
        style.firstLineHeadIndent = inset
        style.headIndent = inset
        style.tailIndent = -inset
        style.lineBreakMode = .byTruncatingTail
        attributedText = NSAttributedString(string: text ?? "", attributes: [.paragraphStyle: style, .font: font as Any, .foregroundColor: textColor as Any])
    }
}
