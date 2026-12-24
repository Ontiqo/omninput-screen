// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

import UIKit

/// What the screen shows while nothing is cast: clearly Omninput, this screen's name large enough to read across a
/// room, and exactly what to do on the computer (the design's "Resting screen on a TV"). Laid out for 1280 wide and
/// scaled, so it looks the same on 1080p and 4K.
final class Resting: UIView {
    private static let night = UIColor(red: 0x0A / 255, green: 0x10 / 255, blue: 0x16 / 255, alpha: 1)
    private static let ink = UIColor(red: 0xE9 / 255, green: 0xF1 / 255, blue: 0xF5 / 255, alpha: 1)
    private static let muted = UIColor(red: 0xA3 / 255, green: 0xB3 / 255, blue: 0xBD / 255, alpha: 1)
    private static let green = UIColor(red: 0x2E / 255, green: 0xE0 / 255, blue: 0xA4 / 255, alpha: 1)
    private static let link = UIColor(red: 0x6C / 255, green: 0xC9 / 255, blue: 0xEA / 255, alpha: 1)

    private let glows = [CAGradientLayer(), CAGradientLayer()]
    /// Omninput's icon (tools/make-icons.py), the image set OmninputTile.
    private let mark = CALayer()
    private let brand = UILabel()
    private let clock = UILabel()
    private let lead = UILabel()
    private let name = UILabel()
    private let problem = UILabel()
    private let cards = [UIView(), UIView(), UIView()]
    private let numbers = [UILabel(), UILabel()]
    private let stepOne = UILabel()
    private let stepTwo = UILabel()
    private let pin = UILabel()
    private let getIt = UILabel()
    private let footer = UILabel()
    private(set) var screenName = ""
    #if os(iOS)
    /// VoiceOver on an iPad or iPhone: the resting screen is one element that reads what it shows (the PIN with it);
    /// activating it shows a PIN, and its other action opens this screen's settings (the tap and the touch and hold).
    var onActivate: (() -> Void)?
    var onSettings: (() -> Void)?
    override var isAccessibilityElement: Bool { get { true } set {} }
    override var accessibilityLabel: String? {
        get {
            let parts = [lead.text, name.text, problem.isHidden ? nil : problem.text, stepOne.text, stepTwo.text, pin.isHidden ? nil : pin.text, getIt.text]
            return parts.compactMap { $0?.replacingOccurrences(of: "\n", with: " ") }.filter { !$0.isEmpty }.joined(separator: ". ")
        }
        set {}
    }
    override var accessibilityHint: String? { get { "Shows a PIN." } set {} }
    override func accessibilityActivate() -> Bool {
        onActivate?()
        return true
    }
    override var accessibilityCustomActions: [UIAccessibilityCustomAction]? {
        get { [UIAccessibilityCustomAction(name: "This screen's settings") { [weak self] _ in self?.onSettings?(); return true }] }
        set {}
    }
    #endif
    private var isRoom = false
    /// The cards' and footer's words, with **bold** parts, set at the screen's size when laid out.
    private var stepOneText = "On your computer, open **Omninput**, then **Screens**."
    private var stepTwoText = ""
    private var footerText = ""
    private var timer: Timer?
    /// Against burn-in: a shade over everything after a quiet spell, and when someone last did something here.
    private let shade = UIView()
    private var quietSince = Date()
    private var drift: (CGFloat, CGFloat) = (0, 0)
    /// The drift's places, in the 1280 x 720 layout's units (as the Xbox and Google TV apps').
    private static let places: [(CGFloat, CGFloat)] = [(0, 0), (10, 4), (14, -6), (4, -12), (-8, -10), (-14, 0), (-10, 10), (2, 12)]

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = Resting.night
        for (g, color) in zip(glows, [UIColor(red: 21 / 255, green: 201 / 255, blue: 143 / 255, alpha: 0.16),
                                      UIColor(red: 59 / 255, green: 110 / 255, blue: 240 / 255, alpha: 0.22)]) {
            g.type = .radial
            g.colors = [color.cgColor, UIColor.clear.cgColor]
            g.startPoint = CGPoint(x: 0.5, y: 0.5)
            g.endPoint = CGPoint(x: 1, y: 1)
            layer.addSublayer(g)
        }
        mark.contents = UIImage(named: "OmninputTile")?.cgImage
        mark.contentsGravity = .resizeAspect
        mark.bounds = CGRect(x: 0, y: 0, width: 24, height: 24)
        mark.anchorPoint = .zero
        layer.addSublayer(mark)
        for c in cards {
            c.backgroundColor = UIColor(red: 18 / 255, green: 28 / 255, blue: 37 / 255, alpha: 0.82)
            c.layer.borderColor = UIColor(red: 0x22 / 255, green: 0x30 / 255, blue: 0x3B / 255, alpha: 1).cgColor
            addSubview(c)
        }
        for (i, n) in numbers.enumerated() { n.text = "\(i + 1)" }
        brand.text = "Omninput"
        lead.text = "This screen is"
        for l in [brand, clock, lead, name, problem, stepOne, stepTwo, pin, getIt, footer] + numbers {
            l.textColor = Resting.ink
            l.numberOfLines = 0
            addSubview(l)
        }
        for l in [clock, lead, footer] { l.textColor = Resting.muted }
        for l in numbers + [pin] { l.textColor = Resting.green }
        problem.textColor = UIColor(red: 1, green: 0.71, blue: 0.66, alpha: 1)
        problem.isHidden = true
        pin.isHidden = true
        shade.backgroundColor = UIColor(white: 0, alpha: 0.55)
        shade.isHidden = true
        shade.isUserInteractionEnabled = false
        addSubview(shade)
        tick()
        timer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in self?.tick() }
        show(pin: nil, address: "")
    }

    required init?(coder: NSCoder) { fatalError() }

    /// The screen's name, as computers list it.
    func setName(_ n: String) {
        screenName = n
        name.text = n
        setNeedsLayout()
    }

    /// Waiting (`pin` nil) or showing a PIN to type on the computer; `address` for adding it by hand.
    func show(pin code: String?, address: String) {
        problem.isHidden = true
        if let code {
            stepTwoText = "Type this PIN on the computer:"
            pin.text = "\(code.prefix(3)) \(code.dropFirst(3))"
            pin.isHidden = false
        } else {
            let n = screenName.isEmpty ? "this screen" : screenName
            #if targetEnvironment(macCatalyst)
            stepTwoText = "Choose **\(n)**. Click here if it asks for a PIN."
            #elseif os(iOS)
            stepTwoText = "Choose **\(n)**. Tap the screen here if it asks for a PIN."
            #else
            stepTwoText = "Choose **\(n)**. Press the remote's centre here if it asks for a PIN."
            #endif
            pin.isHidden = true
        }
        #if targetEnvironment(macCatalyst)
        let hold = "Click and hold here for this screen's settings"
        #elseif os(iOS)
        let hold = "Touch and hold for this screen's settings"
        #else
        let hold = "Press **▼** for this screen's settings"
        #endif
        footerText = address.isEmpty ? hold : "Not listed? Add it by address: **\(address)** · \(hold)"
        setNeedsLayout()
    }

    /// A meeting room's screen: anyone in the room can show their screen with the PIN, which always shows.
    func setRoom(_ on: Bool) {
        isRoom = on
        lead.text = on ? "Meeting room" : "This screen is"
        setNeedsLayout()
    }

    /// Why this screen can't be reached (it isn't listening).
    func showProblem(_ text: String) {
        problem.text = text
        problem.isHidden = false
        setNeedsLayout()
    }

    private func tick() {
        let f = DateFormatter()
        f.timeStyle = .short
        clock.text = f.string(from: Date())
        // Against burn-in (a resting screen can stay up for hours): everything over the background moves to a new
        // place each minute, and after ten quiet minutes the screen dims, still readable.
        // The drift is part of the layout (frames), not a transform on views whose frames the layout sets: that left the
        // mark, placed on its own, up to 16 points off the name beside it.
        let next = Resting.places[Int(Date().timeIntervalSince1970 / 300) % Resting.places.count]
        if next != drift {
            drift = next
            setNeedsLayout()
        }
        shade.isHidden = Date().timeIntervalSince(quietSince) < 600
    }

    /// The mark at its place (72, 56 in the layout, 40 square; higher where a short screen closes up), drifted with
    /// the rest.
    private func placeMark() {
        let k = laid
        mark.setAffineTransform(CGAffineTransform(translationX: margin(k) + drift.0 * k, y: (56 - raised + drift.1) * k + top).scaledBy(x: 40 * k / 24, y: 40 * k / 24))
    }

    /// Someone did something here (a press, a touch, a computer stopped showing): bright again.
    func wake() {
        quietSince = Date()
        shade.isHidden = true
    }

    /// Landscape: the 1280 x 720 layout. Upright (an iPad or iPhone held portrait): the same parts on a 760-wide layout
    /// with the cards one under another, so the screen is filled rather than boxed.
    private var portrait: Bool { bounds.height > bounds.width * 1.05 }
    /// (A phone upright: a narrower layout still, so its text isn't too small to read.)
    /// Landscape also fits the 720-high layout into the safe height (a TV keeps its edges clear: without this the
    /// cards, moved down by the top inset, ran under the footer, moved up by the bottom one).
    private var scale: CGFloat {
        let byWidth = bounds.width / (portrait ? (bounds.width < 600 ? 540 : 760) : 1280)
        if portrait { return byWidth }
        // The three cards side by side (320, 320 and 300, with 16 between) fit between the margins too: a closed
        // iPhone Duo on its side is narrow, with wide edges to keep clear.
        let sides = 2 * max(safeAreaInsets.left, safeAreaInsets.right)
        let byCards = (bounds.width - sides) / (972 + 24)
        return min(byWidth, byCards, (bounds.height - safeAreaInsets.top - safeAreaInsets.bottom) / 720)
    }
    /// What a phone's notch or Dynamic Island covers: the parts start below it (the background still fills).
    private var top: CGFloat { safeAreaInsets.top }
    /// The side margin: 72 in the layout, and clear of a phone's Dynamic Island when it lies on its side.
    private func margin(_ k: CGFloat) -> CGFloat { max(72 * k, max(safeAreaInsets.left, safeAreaInsets.right) + 12 * k) }
    /// The scale last laid out, and how far (in the layout) the mark was raised to fit a short screen.
    private var laid: CGFloat = 1
    private var raised: CGFloat = 0

    override func layoutSubviews() {
        super.layoutSubviews()
        // A short upright screen (a small iPhone, a closed iPhone Duo) can't hold every part at the width's scale: as
        // large as fits, so nothing runs over the footer.
        var k = scale
        for _ in 0..<12 {
            if arrange(k) <= 0.5 { break }
            k *= 0.97
        }
    }

    /// Lays everything out at `k`; how far the cards still run into the footer.
    private func arrange(_ k: CGFloat) -> CGFloat {
        let portrait = self.portrait
        let mx = margin(k)
        laid = k
        raised = 0
        func font(_ size: CGFloat, _ weight: UIFont.Weight = .regular) -> UIFont { .systemFont(ofSize: size * k, weight: weight) }
        let w = bounds.width, h = bounds.height
        shade.frame = bounds
        bringSubviewToFront(shade)
        glows[0].frame = CGRect(x: w * 0.18 - w * 0.6, y: h * 0.2 - w * 0.6, width: w * 1.2, height: w * 1.2)
        glows[1].frame = CGRect(x: w * 0.85 - w * 0.65, y: h * 0.9 - w * 0.65, width: w * 1.3, height: w * 1.3)
        brand.font = font(26, .semibold)
        brand.frame = CGRect(x: mx + 54 * k, y: 56 * k, width: 400 * k, height: 40 * k)
        clock.font = font(26)
        clock.textAlignment = .right
        clock.frame = CGRect(x: w - mx - 400 * k, y: 58 * k, width: 400 * k, height: 40 * k)
        lead.font = font(22)
        lead.frame = CGRect(x: mx, y: 196 * k, width: w - 2 * mx, height: 30 * k)
        name.font = font(84, .semibold)
        name.adjustsFontSizeToFitWidth = true
        // 0 would keep it at 84 (UIKit's meaning): as small as 40 for a long name.
        name.minimumScaleFactor = 40.0 / 84.0
        name.numberOfLines = 1
        name.frame = CGRect(x: mx, y: 230 * k, width: w - 2 * mx, height: 104 * k)
        problem.font = font(22)
        problem.frame = CGRect(x: mx, y: 338 * k, width: w - 2 * mx, height: 60 * k)
        // The three cards: two steps on the left, getting Omninput on the right.
        let cardY = 420 * k, pad = 22 * k, cw = portrait ? w - 2 * mx : 320 * k
        let inner = cw - 2 * pad
        stepOne.attributedText = Resting.rich(stepOneText, 22 * k, Resting.ink)
        stepTwo.attributedText = Resting.rich(stepTwoText, 22 * k, Resting.ink)
        getIt.attributedText = {
            let s = NSMutableAttributedString(string: "No Omninput yet?\n", attributes: [.font: font(19), .foregroundColor: Resting.ink])
            s.append(NSAttributedString(string: "omninput.app/get", attributes: [.font: font(19), .foregroundColor: Resting.link]))
            return s
        }()
        for n in numbers { n.font = font(34, .bold) }
        pin.font = font(56, .bold)
        pin.numberOfLines = 1
        pin.adjustsFontSizeToFitWidth = true
        let numberH = 44 * k
        let oneH = stepOne.sizeThatFits(CGSize(width: inner, height: .greatestFiniteMagnitude)).height
        let twoH = stepTwo.sizeThatFits(CGSize(width: inner, height: .greatestFiniteMagnitude)).height + (pin.isHidden ? 0 : 84 * k)
        let stepH = 2 * pad + numberH + max(oneH, twoH)
        let getH = getIt.sizeThatFits(CGSize(width: inner, height: .greatestFiniteMagnitude)).height + 2 * pad
        if portrait {
            cards[0].frame = CGRect(x: mx, y: cardY, width: cw, height: 2 * pad + numberH + oneH)
            cards[1].frame = CGRect(x: mx, y: cards[0].frame.maxY + 22 * k, width: cw, height: 2 * pad + numberH + twoH)
            cards[2].frame = CGRect(x: mx, y: cards[1].frame.maxY + 22 * k, width: cw, height: getH)
        } else {
            cards[0].frame = CGRect(x: mx, y: cardY, width: cw, height: stepH)
            cards[1].frame = CGRect(x: mx + cw + 16 * k, y: cardY, width: cw, height: stepH)
            cards[2].frame = CGRect(x: w - mx - 300 * k, y: cardY, width: 300 * k, height: getH)
        }
        for c in cards { c.layer.cornerRadius = 18 * k; c.layer.borderWidth = max(1, k) }
        for (i, n) in numbers.enumerated() { n.frame = CGRect(x: cards[i].frame.minX + pad, y: cards[i].frame.minY + pad, width: inner, height: numberH) }
        stepOne.frame = CGRect(x: cards[0].frame.minX + pad, y: cards[0].frame.minY + pad + numberH, width: inner, height: oneH)
        let twoText = stepTwo.sizeThatFits(CGSize(width: inner, height: .greatestFiniteMagnitude)).height
        stepTwo.frame = CGRect(x: cards[1].frame.minX + pad, y: cards[1].frame.minY + pad + numberH, width: inner, height: twoText)
        pin.frame = CGRect(x: cards[1].frame.minX + pad, y: stepTwo.frame.maxY + 6 * k, width: inner, height: 78 * k)
        getIt.frame = CGRect(x: cards[2].frame.minX + pad, y: cards[2].frame.minY + pad, width: inner, height: getH - 2 * pad)
        footer.attributedText = Resting.rich(footerText, 18 * k, Resting.muted)
        footer.numberOfLines = portrait ? 0 : 1
        let footerH = portrait ? footer.sizeThatFits(CGSize(width: w - 2 * mx, height: .greatestFiniteMagnitude)).height : 30 * k
        footer.frame = CGRect(x: mx, y: h - 40 * k - footerH - safeAreaInsets.bottom, width: w - 2 * mx, height: footerH)
        // A PIN makes the second card taller; on a TV (its safe area lifts the footer) it reached the footer line. The
        // cards move up into the problem line's room (empty unless there is a problem) to keep a gap above the footer.
        // Upright on a short screen the name and the mark close up too.
        let cardsBottom = (cards.map(\.frame.maxY).max() ?? 0) + top
        var overlap = cardsBottom + 16 * k - footer.frame.minY
        if overlap > 0 {
            let free = problem.isHidden || (problem.text ?? "").isEmpty
            let room = free ? (portrait ? 162 * k : cardY - 338 * k) : (portrait ? 32 * k : 0)
            let lift = min(overlap, room)
            let moved: [UIView] = cards + numbers.map { $0 as UIView } + [stepOne, stepTwo, pin, getIt]
            for v in moved { v.frame.origin.y -= lift }
            if portrait {
                for v in [lead, name, problem] { v.frame.origin.y -= lift * 0.57 }
                for v in [brand, clock] { v.frame.origin.y -= lift * 0.17 }
                raised = lift * 0.17 / k
            }
            overlap -= lift
        }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        placeMark()
        CATransaction.commit()
        let dx = drift.0 * k, dy = drift.1 * k
        for v in subviews where v !== shade {
            v.frame.origin.x += dx
            v.frame.origin.y += dy + (v === footer ? 0 : top)
        }
        return overlap
    }

    /// Text with **bold** parts.
    private static func rich(_ s: String, _ size: CGFloat, _ color: UIColor) -> NSAttributedString {
        let out = NSMutableAttributedString()
        for (i, part) in s.components(separatedBy: "**").enumerated() {
            let f: UIFont = i % 2 == 1 ? .systemFont(ofSize: size, weight: .bold) : .systemFont(ofSize: size)
            out.append(NSAttributedString(string: part, attributes: [.font: f, .foregroundColor: i % 2 == 1 ? Resting.ink : color]))
        }
        return out
    }

    /// The Omninput mark (Omninput/tools/brand/make-mark.py) as a path in a 24-unit square.
    private static func markShape() -> CGPath {
        let path = CGMutablePath()
        let scanner = markPath.replacingOccurrences(of: "M", with: " M ").replacingOccurrences(of: "L", with: " L ")
            .replacingOccurrences(of: "Z", with: " Z ").split(separator: " ")
        var command = ""
        for token in scanner {
            switch token {
            case "M", "L": command = String(token)
            case "Z": path.closeSubpath()
            default:
                let xy = token.split(separator: ",").compactMap { Double($0) }
                guard xy.count == 2 else { continue }
                let p = CGPoint(x: xy[0], y: xy[1])
                if command == "M" { path.move(to: p); command = "L" } else { path.addLine(to: p) }
            }
        }
        return path
    }
}

/// The Omninput mark's outline (24 x 24).
private let markPath = "M0.25,11.70 L0.25,11.75 L0.27,11.98 L0.28,12.08 L0.33,12.31 L0.35,12.41 L0.43,12.63 L0.46,12.72 L0.57,12.93 L0.62,13.02 L0.75,13.21 L0.81,13.29 L0.96,13.47 L1.03,13.54 L1.21,13.69 L1.29,13.75 L1.48,13.88 L1.57,13.93 L1.78,14.04 L1.87,14.07 L2.09,14.15 L2.19,14.17 L2.42,14.22 L2.52,14.23 L2.75,14.25 L2.80,14.25 L11.25,14.25 L11.25,17.90 L11.26,18.02 L11.26,18.04 L11.20,18.06 L11.01,18.15 L10.83,18.25 L10.67,18.38 L10.52,18.52 L10.38,18.67 L10.25,18.83 L10.15,19.01 L10.06,19.20 L9.99,19.39 L9.94,19.59 L9.91,19.79 L9.90,20.00 L9.91,20.21 L9.94,20.41 L9.99,20.61 L10.06,20.80 L10.15,20.99 L10.25,21.17 L10.38,21.33 L10.52,21.48 L10.67,21.62 L10.83,21.75 L11.01,21.85 L11.20,21.94 L11.39,22.01 L11.59,22.06 L11.79,22.09 L12.00,22.10 L12.21,22.09 L12.41,22.06 L12.61,22.01 L12.80,21.94 L12.99,21.85 L13.17,21.75 L13.33,21.62 L13.48,21.48 L13.62,21.33 L13.75,21.17 L13.85,20.99 L13.94,20.80 L14.01,20.61 L14.06,20.41 L14.09,20.21 L14.10,20.00 L14.09,19.79 L14.06,19.59 L14.01,19.39 L13.94,19.20 L13.85,19.01 L13.75,18.83 L13.62,18.67 L13.48,18.52 L13.33,18.38 L13.17,18.25 L12.99,18.15 L12.80,18.06 L12.74,18.04 L12.74,18.02 L12.75,17.90 L12.75,14.25 L21.20,14.25 L21.25,14.25 L21.48,14.23 L21.58,14.22 L21.81,14.17 L21.91,14.15 L22.13,14.07 L22.22,14.04 L22.43,13.93 L22.52,13.88 L22.71,13.75 L22.79,13.69 L22.97,13.54 L23.04,13.47 L23.19,13.29 L23.25,13.21 L23.38,13.02 L23.43,12.93 L23.54,12.72 L23.57,12.63 L23.65,12.41 L23.67,12.31 L23.72,12.08 L23.73,11.98 L23.75,11.75 L23.75,11.70 L23.75,4.30 L23.75,4.25 L23.73,4.02 L23.72,3.92 L23.67,3.69 L23.65,3.59 L23.57,3.37 L23.54,3.28 L23.43,3.07 L23.38,2.98 L23.25,2.79 L23.19,2.71 L23.04,2.53 L22.97,2.46 L22.79,2.31 L22.71,2.25 L22.52,2.12 L22.43,2.07 L22.22,1.96 L22.13,1.93 L21.91,1.85 L21.81,1.83 L21.58,1.78 L21.48,1.77 L21.25,1.75 L21.20,1.75 L2.80,1.75 L2.75,1.75 L2.52,1.77 L2.42,1.78 L2.19,1.83 L2.09,1.85 L1.87,1.93 L1.78,1.96 L1.57,2.07 L1.48,2.12 L1.29,2.25 L1.21,2.31 L1.03,2.46 L0.96,2.53 L0.81,2.71 L0.75,2.79 L0.62,2.98 L0.57,3.07 L0.46,3.28 L0.43,3.37 L0.35,3.59 L0.33,3.69 L0.28,3.92 L0.27,4.02 L0.25,4.25 L0.25,4.30 Z M1.76,4.16 L1.79,4.03 L1.83,3.90 L1.89,3.78 L1.97,3.66 L2.06,3.56 L2.16,3.47 L2.28,3.39 L2.40,3.33 L2.53,3.29 L2.66,3.26 L2.82,3.25 L21.18,3.25 L21.34,3.26 L21.47,3.29 L21.60,3.33 L21.72,3.39 L21.84,3.47 L21.94,3.56 L22.03,3.66 L22.11,3.78 L22.17,3.90 L22.21,4.03 L22.24,4.16 L22.25,4.32 L22.25,11.68 L22.24,11.84 L22.21,11.97 L22.17,12.10 L22.11,12.22 L22.03,12.34 L21.94,12.44 L21.84,12.53 L21.72,12.61 L21.60,12.67 L21.47,12.71 L21.34,12.74 L21.18,12.75 L12.00,12.75 L2.82,12.75 L2.66,12.74 L2.53,12.71 L2.40,12.67 L2.28,12.61 L2.16,12.53 L2.06,12.44 L1.97,12.34 L1.89,12.22 L1.83,12.10 L1.79,11.97 L1.76,11.84 L1.75,11.68 L1.75,4.32 Z"
