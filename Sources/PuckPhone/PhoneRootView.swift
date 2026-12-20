import SwiftUI
import UIKit

enum PhoneBrand {
    static let purple = Color(red: 0x85 / 255, green: 0x59 / 255, blue: 0xA5 / 255)
    static let teal = Color(red: 0x59 / 255, green: 0xA5 / 255, blue: 0x9A / 255)

    static var gradient: LinearGradient {
        LinearGradient(
            stops: [
                .init(color: purple, location: 0.10),
                .init(color: teal, location: 0.90)
            ],
            startPoint: .leading,
            endPoint: .trailing
        )
    }
}

struct PhoneRootView: View {
    @EnvironmentObject private var model: PhoneModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var showAdd = false
    @State private var showAbout = false
    @State private var editing: Computer?

    var body: some View {
        TabView {
            NavigationStack {
                computers
                    .toolbar(.hidden, for: .navigationBar)
                    .safeAreaInset(edge: .top, spacing: 0) {
                        brandBar
                    }
            }
            .tabItem { Label("Computers", systemImage: "square.grid.2x2") }

            NavigationStack {
                PhoneSettings()
                    .navigationTitle("Settings")
            }
            .tabItem { Label("Settings", systemImage: "gearshape") }
        }
        .sheet(isPresented: $showAdd) {
            ComputerSheet(existing: nil)
        }
        .sheet(item: $editing) { computer in
            ComputerSheet(existing: computer)
        }
        .sheet(isPresented: $showAbout) {
            AboutGuide()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                model.refreshSystemAppearance()
            } else {
                model.releaseHeld()
            }
        }
    }

    private var brandBar: some View {
        HStack(spacing: 7) {
            Button {
                showAbout = true
            } label: {
                HStack(spacing: 7) {
                    PuckMark()
                        .frame(width: 22, height: 22)
                    Text("Puck")
                        .font(.system(size: 16, weight: .semibold))
                        .italic()
                }
                .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Puck")
            .accessibilityHint("About and how to use Puck")
            Spacer(minLength: 12)
            Button { showAdd = true } label: {
                Image(systemName: "plus")
                    .font(.system(size: 18, weight: .semibold))
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Add Computer")
        }
        .foregroundStyle(.white)
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
        .background {
            ZStack {
                PhoneBrand.gradient
                TopGradientFill()
            }
        }
        .background(PhoneStatusBarStyle())
    }

    @ViewBuilder
    private var computers: some View {
        if model.computers.isEmpty {
            empty
        } else {
            List {
                ForEach(model.computers) { computer in
                    NavigationLink {
                        RemoteScreen(computerID: computer.id)
                    } label: {
                        HStack(spacing: 12) {
                            PuckIcon()
                            VStack(alignment: .leading, spacing: 2) {
                                Text(computer.name)
                                Text(computer.host)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .contextMenu { computerMenu(computer) }
                }
            }
        }
    }

    private var empty: some View {
        VStack(spacing: 14) {
            PuckMark()
                .frame(width: 44, height: 44)
            Text("Puck")
                .font(.title2)
            PhoneBrand.gradient
                .frame(width: 72, height: 2)
            Text("A trackpad for a computer you can reach. The pairing code is saved on this iPhone.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)
            Button("Add Computer") { showAdd = true }
                .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func computerMenu(_ computer: Computer) -> some View {
        let index = model.computers.firstIndex(where: { $0.id == computer.id }) ?? 0
        Button("Edit") { editing = computer }
        Button("Move Up") { model.move(computer, by: -1) }
            .disabled(index == 0)
        Button("Move Down") { model.move(computer, by: 1) }
            .disabled(index == model.computers.count - 1)
        Button("Remove", role: .destructive) { model.remove(computer) }
    }
}

private struct RemoteScreen: View {
    @EnvironmentObject private var model: PhoneModel
    @Environment(\.scenePhase) private var scenePhase
    var computerID: UUID
    @Environment(\.colorScheme) private var colorScheme
    @State private var keyboard = false
    @State private var keysPage = 0

    private var computer: Computer? {
        model.computers.first { $0.id == computerID }
    }

    var body: some View {
        Group {
            if let computer {
                remote(computer)
            } else {
                Color.clear
            }
        }
        .navigationTitle(computer?.name ?? "Puck")
        .navigationBarTitleDisplayMode(.inline)
        .background(PopGestureLock())
        .onAppear {
            if let computer { model.connect(computer) }
        }
        .onDisappear {
            keyboard = false
            model.disconnect()
        }
        .onChange(of: computer) { _, updated in
            if let updated { model.connect(updated) }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { model.releaseHeld() }
        }
        .onChange(of: keysPage) { _, _ in
            model.releaseHeld()
        }
    }

    private func remote(_ computer: Computer) -> some View {
        VStack(spacing: 10) {
            Text(model.statusText)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)

            ZStack {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(PhoneBrand.gradient.opacity(0.16))
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(PhoneBrand.gradient.opacity(0.55), lineWidth: 1)
                PuckMark()
                    .frame(width: 34, height: 34)
                    .foregroundStyle(.secondary.opacity(0.35))
                    .allowsHitTesting(false)
                PadRepresentable(
                    onMove: { dx, dy in model.nudge(dx: dx, dy: dy) },
                    onScroll: { dx, dy in model.scroll(dx: dx, dy: dy) },
                    onTap: { model.click("left") },
                    onRightTap: { model.click("right") }
                )
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .frame(minHeight: 140)

            keyPager
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
        .background {
            KeyCatcher(active: keyboard, onText: { model.type($0) }, onBackspace: { model.keyTap("backspace") }, onReturn: { model.keyTap("return") })
                .frame(width: 1, height: 1)
                .opacity(0)
                .accessibilityHidden(true)
        }
    }

    private var keyPager: some View {
        VStack(spacing: 10) {
            pageDots
            KeyPager(page: $keysPage, first: controlKeys, second: moreKeys)
                .frame(height: 148)
        }
    }

    private var pageDots: some View {
        HStack(spacing: 8) {
            pageDot(0, "Keys")
            pageDot(1, "More keys")
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
    }

    private func pageDot(_ index: Int, _ label: String) -> some View {
        Button {
            withAnimation(.easeOut(duration: 0.2)) { keysPage = index }
        } label: {
            Circle()
                .fill((colorScheme == .dark ? Color.white : Color.primary).opacity(keysPage == index ? 1 : 0.28))
                .frame(width: 7, height: 7)
                .animation(.easeOut(duration: 0.2), value: keysPage)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(keysPage == index ? .isSelected : [])
    }

    private var controlKeys: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                HoldControl(symbol: "cursorarrow.click", title: "Left", hint: "Left click") {
                    model.buttonDown("left")
                } onUp: {
                    model.buttonUp("left")
                }
                HoldControl(symbol: "cursorarrow.click.2", title: "Right", hint: "Right click") {
                    model.buttonDown("right")
                } onUp: {
                    model.buttonUp("right")
                }
                TapControl(symbol: "keyboard", hint: keyboard ? "Hide keyboard" : "Keyboard", lit: keyboard) {
                    keyboard.toggle()
                }
                HoldControl(symbol: "return", hint: "Enter") { model.keyDown("return") } onUp: { model.keyUp("return") }
            }
            HStack(spacing: 8) {
                HoldControl(symbol: "arrow.left", hint: "Left arrow") { model.keyDown("left") } onUp: { model.keyUp("left") }
                HoldControl(symbol: "arrow.up", hint: "Up arrow") { model.keyDown("up") } onUp: { model.keyUp("up") }
                HoldControl(symbol: "arrow.down", hint: "Down arrow") { model.keyDown("down") } onUp: { model.keyUp("down") }
                HoldControl(symbol: "arrow.right", hint: "Right arrow") { model.keyDown("right") } onUp: { model.keyUp("right") }
            }
            HStack(spacing: 8) {
                TapControl(symbol: "playpause.fill", hint: "Play or pause") { model.keyTap("pause") }
                TapControl(symbol: "speaker.minus.fill", title: "Down", hint: "Volume down") { model.keyTap("volumedown") }
                TapControl(symbol: "speaker.plus.fill", title: "Up", hint: "Volume up") { model.keyTap("volumeup") }
                TapControl(symbol: "arrow.up.left.and.arrow.down.right", title: "Full", hint: "Full screen") { model.keyTap("fullscreen") }
            }
        }
    }

    private var moreKeys: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                HoldControl(symbol: "control", title: "Ctrl", hint: "Control") { model.keyDown("ctrl") } onUp: { model.keyUp("ctrl") }
                HoldControl(symbol: "option", title: "Alt", hint: "Alt") { model.keyDown("alt") } onUp: { model.keyUp("alt") }
                HoldControl(symbol: "shift", title: "Shift", hint: "Shift") { model.keyDown("shift") } onUp: { model.keyUp("shift") }
                HoldControl(symbol: "command", title: "Cmd", hint: "Command") { model.keyDown("super") } onUp: { model.keyUp("super") }
            }
            HStack(spacing: 8) {
                HoldControl(symbol: "delete.left", hint: "Backspace") { model.keyDown("backspace") } onUp: { model.keyUp("backspace") }
                HoldControl(title: "esc", hint: "Escape") { model.keyDown("escape") } onUp: { model.keyUp("escape") }
                HoldControl(title: "space", hint: "Space") { model.keyDown("space") } onUp: { model.keyUp("space") }
                HoldControl(title: "tab", hint: "Tab") { model.keyDown("tab") } onUp: { model.keyUp("tab") }
            }
            HStack(spacing: 8) {
                TapControl(symbol: "speaker.slash.fill", title: "Mute", hint: "Mute") { model.keyTap("mute") }
                HoldControl(symbol: "delete.right", title: "Del", hint: "Forward delete") { model.keyDown("delete") } onUp: { model.keyUp("delete") }
            }
        }
    }
}

private struct KeyFace: View {
    var symbol: String?
    var title: String?
    var pressed: Bool
    var lit: Bool = false

    var body: some View {
        VStack(spacing: 2) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: title == nil ? 17 : 15, weight: .semibold))
            }
            if let title {
                Text(title)
                    .font(.system(size: symbol == nil ? 16 : 11, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 44)
        .background {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(pressed || lit ? AnyShapeStyle(PhoneBrand.gradient.opacity(0.28)) : AnyShapeStyle(Color.primary.opacity(0.06)))
        }
    }
}

private struct HoldControl: View {
    var symbol: String?
    var title: String?
    var hint: String
    var onDown: () -> Void
    var onUp: () -> Void
    @State private var held = false

    var body: some View {
        KeyFace(symbol: symbol, title: title, pressed: held)
            .overlay {
                PressCatcher(hold: true) {
                    held = true
                    onDown()
                } onUp: {
                    guard held else { return }
                    held = false
                    onUp()
                } onTap: {}
            }
            .onDisappear {
                if held {
                    held = false
                    onUp()
                }
            }
            .accessibilityLabel(hint)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(.default) {
                onDown()
                onUp()
            }
    }
}

private struct TapControl: View {
    var symbol: String?
    var title: String?
    var hint: String
    var lit: Bool = false
    var action: () -> Void
    @State private var pressed = false

    var body: some View {
        KeyFace(symbol: symbol, title: title, pressed: pressed, lit: lit && !pressed)
            .overlay {
                PressCatcher(hold: false) {
                    pressed = true
                } onUp: {
                    pressed = false
                } onTap: {
                    action()
                }
            }
            .accessibilityLabel(hint)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(.default, action)
    }
}

private struct PressCatcher: UIViewRepresentable {
    var hold: Bool
    var onDown: () -> Void
    var onUp: () -> Void
    var onTap: () -> Void

    func makeUIView(context: Context) -> PressKeyView {
        let view = PressKeyView()
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ view: PressKeyView, context: Context) {
        view.hold = hold
        view.onDown = onDown
        view.onUp = onUp
        view.onTap = onTap
    }
}

private final class PressKeyView: UIView {
    var hold = false
    var onDown: () -> Void = {}
    var onUp: () -> Void = {}
    var onTap: () -> Void = {}
    private var down = false

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard !down else { return }
        down = true
        onDown()
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        let wasDown = down
        down = false
        onUp()
        if wasDown && !hold { onTap() }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        down = false
        onUp()
    }
}

private struct KeyPager<First: View, Second: View>: UIViewRepresentable {
    @Binding var page: Int
    var first: First
    var second: Second

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> PagingStrip {
        let strip = PagingStrip()
        strip.delegate = context.coordinator
        context.coordinator.strip = strip
        return strip
    }

    func updateUIView(_ strip: PagingStrip, context: Context) {
        strip.render = { width in
            AnyView(
                HStack(spacing: 0) {
                    first.frame(width: width).accessibilityHidden(page != 0)
                    second.frame(width: width).accessibilityHidden(page != 1)
                }
            )
        }
        strip.pageChanged = { next in
            if page != next { page = next }
        }
        strip.wantedPage = page
        strip.refresh()
        strip.revealWantedPage()
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        weak var strip: PagingStrip?

        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            if !decelerate { strip?.reportPage() }
        }

        func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
            strip?.reportPage()
        }
    }
}

private final class PagingStrip: UIScrollView {
    var render: ((CGFloat) -> AnyView)?
    var pageChanged: ((Int) -> Void)?
    var wantedPage = 0
    private var contentWidth: CGFloat = 0
    private var needsContent = true
    private let host = UIHostingController(rootView: AnyView(EmptyView()))

    override init(frame: CGRect) {
        super.init(frame: frame)
        isPagingEnabled = true
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = false
        bounces = true
        alwaysBounceVertical = false
        isDirectionalLockEnabled = true
        delaysContentTouches = false
        canCancelContentTouches = true
        contentInsetAdjustmentBehavior = .never
        backgroundColor = .clear
        host.view.backgroundColor = .clear
        host.safeAreaRegions = []
        addSubview(host.view)
    }

    required init?(coder: NSCoder) { nil }

    func refresh() {
        needsContent = true
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = bounds.width
        let height = bounds.height
        guard width > 1, height > 1 else { return }
        let size = CGSize(width: width * 2, height: height)
        if host.view.frame.size != size {
            host.view.frame = CGRect(origin: .zero, size: size)
        }
        if contentSize != size { contentSize = size }
        if needsContent || contentWidth != width, let render {
            needsContent = false
            contentWidth = width
            host.rootView = render(width)
        }
    }

    func revealWantedPage() {
        let width = bounds.width
        guard width > 1, !isDragging else { return }
        let x = CGFloat(wantedPage) * width
        if abs(contentOffset.x - x) > 1 {
            setContentOffset(CGPoint(x: x, y: 0), animated: true)
        }
    }

    func reportPage() {
        let width = bounds.width
        guard width > 1 else { return }
        let next = min(1, max(0, Int(round(contentOffset.x / width))))
        pageChanged?(next)
    }
}

private struct PadRepresentable: UIViewRepresentable {
    var onMove: (CGFloat, CGFloat) -> Void
    var onScroll: (CGFloat, CGFloat) -> Void
    var onTap: () -> Void
    var onRightTap: () -> Void

    func makeUIView(context: Context) -> PadView {
        let view = PadView()
        view.onMove = onMove
        view.onScroll = onScroll
        view.onTap = onTap
        view.onRightTap = onRightTap
        return view
    }

    func updateUIView(_ view: PadView, context: Context) {
        view.onMove = onMove
        view.onScroll = onScroll
        view.onTap = onTap
        view.onRightTap = onRightTap
    }
}

final class PadView: UIView {
    var onMove: ((CGFloat, CGFloat) -> Void)?
    var onScroll: ((CGFloat, CGFloat) -> Void)?
    var onTap: (() -> Void)?
    var onRightTap: (() -> Void)?

    private var origin: [ObjectIdentifier: CGPoint] = [:]
    private var last: [ObjectIdentifier: CGPoint] = [:]
    private var moved: CGFloat = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        backgroundColor = .clear
    }

    required init?(coder: NSCoder) { nil }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        if last.isEmpty { moved = 0 }
        for touch in touches {
            let point = touch.location(in: self)
            let id = ObjectIdentifier(touch)
            origin[id] = point
            last[id] = point
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        let active = event?.allTouches?.filter { $0.phase != .ended && $0.phase != .cancelled } ?? Array(touches)
        if active.count >= 2 {
            var dx: CGFloat = 0
            var dy: CGFloat = 0
            var count: CGFloat = 0
            for touch in active {
                let point = touch.location(in: self)
                let id = ObjectIdentifier(touch)
                if let previous = last[id] {
                    dx += point.x - previous.x
                    dy += point.y - previous.y
                    count += 1
                }
                last[id] = point
                if let start = origin[id] {
                    moved = max(moved, hypot(point.x - start.x, point.y - start.y))
                }
            }
            if count > 0 { onScroll?(dx / count, dy / count) }
        } else if let touch = active.first {
            let point = touch.location(in: self)
            let id = ObjectIdentifier(touch)
            if let previous = last[id] {
                onMove?(point.x - previous.x, point.y - previous.y)
            }
            last[id] = point
            if let start = origin[id] {
                moved = max(moved, hypot(point.x - start.x, point.y - start.y))
            }
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            let id = ObjectIdentifier(touch)
            origin[id] = nil
            last[id] = nil
        }
        let remaining = event?.allTouches?.filter { $0.phase != .ended && $0.phase != .cancelled } ?? []
        guard remaining.isEmpty else { return }
        if moved < 12 {
            let count = event?.allTouches?.count ?? touches.count
            if count >= 2 {
                onRightTap?()
            } else {
                onTap?()
            }
        }
        moved = 0
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        origin.removeAll()
        last.removeAll()
        moved = 0
    }
}

private struct KeyCatcher: UIViewRepresentable {
    var active: Bool
    var onText: (String) -> Void
    var onBackspace: () -> Void
    var onReturn: () -> Void

    func makeUIView(context: Context) -> UITextField {
        let field = UITextField()
        field.autocorrectionType = .no
        field.autocapitalizationType = .none
        field.spellCheckingType = .no
        field.smartDashesType = .no
        field.smartQuotesType = .no
        field.smartInsertDeleteType = .no
        field.tintColor = .clear
        field.textColor = .clear
        field.text = " "
        field.delegate = context.coordinator
        return field
    }

    func updateUIView(_ field: UITextField, context: Context) {
        context.coordinator.onText = onText
        context.coordinator.onBackspace = onBackspace
        context.coordinator.onReturn = onReturn
        context.coordinator.focus(field, active: active)
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var onText: (String) -> Void = { _ in }
        var onBackspace: () -> Void = {}
        var onReturn: () -> Void = {}
        private var applied = false

        func focus(_ field: UITextField, active: Bool) {
            guard applied != active else { return }
            applied = active
            DispatchQueue.main.async {
                self.apply(field, active: active, attempt: 0)
            }
        }

        private func apply(_ field: UITextField, active: Bool, attempt: Int) {
            guard applied == active else { return }
            if active {
                if field.window == nil, attempt < 6 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                        self.apply(field, active: true, attempt: attempt + 1)
                    }
                    return
                }
                field.becomeFirstResponder()
            } else {
                field.resignFirstResponder()
            }
        }

        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            onReturn()
            return false
        }

        func textField(_ textField: UITextField, shouldChangeCharactersIn range: NSRange, replacementString string: String) -> Bool {
            if string.isEmpty {
                onBackspace()
                return false
            }
            let parts = string.components(separatedBy: "\n")
            for (index, part) in parts.enumerated() {
                if !part.isEmpty { onText(part) }
                if index < parts.count - 1 { onReturn() }
            }
            return false
        }
    }
}

private struct ComputerSheet: View {
    @EnvironmentObject private var model: PhoneModel
    @Environment(\.dismiss) private var dismiss
    var existing: Computer?
    @State private var name = ""
    @State private var host = ""
    @State private var port = "4777"
    @State private var code = ""
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name)
                    labeled("Host", help: "The computer's address. At home this is the local address, such as 192.168.0.105. Away from home, use its Tailscale address. Tailscale has to be connected on both.") {
                        TextField("192.168.0.105", text: $host)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                            .multilineTextAlignment(.trailing)
                    }
                    labeled("Port", help: "Puck listens on 4777 unless that was changed on the computer.") {
                        TextField("4777", text: $port)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                    }
                    labeled("Code", help: "The pairing code from that computer. It is saved on this iPhone and sent only when Puck connects.") {
                        TextField("Pairing code", text: $code)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .multilineTextAlignment(.trailing)
                    }
                }
                if let error {
                    Section {
                        Text(error)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle(existing == nil ? "Add Computer" : "Edit Computer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(existing == nil ? "Add" : "Save") { save() }
                }
            }
        }
        .onAppear {
            if let existing {
                name = existing.name
                host = existing.host
                port = String(existing.port)
                code = existing.code
            }
        }
    }

    private func labeled<Control: View>(_ title: String, help: String, @ViewBuilder control: () -> Control) -> some View {
        HStack(spacing: 8) {
            Text(title)
            HelpMark(text: help)
            Spacer(minLength: 12)
            control()
        }
    }

    private func save() {
        let id = existing?.id ?? UUID()
        switch ComputerDraft.make(name: name, host: host, port: port, code: code, id: id) {
        case .success(let computer):
            if existing == nil {
                model.add(computer)
            } else {
                model.update(computer)
            }
            dismiss()
        case .failure(let problem):
            error = problem.message
        }
    }
}

private struct PhoneSettings: View {
    @EnvironmentObject private var model: PhoneModel

    var body: some View {
        Form {
            Section {
                HStack {
                    Text("Appearance")
                    HelpMark(text: "Follows the iPhone, or stays light or dark.")
                    Spacer()
                }
                Picker("Appearance", selection: appearance) {
                    ForEach(AppAppearance.allCases) { item in
                        Text(item.title).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            } header: {
                Text("App")
            }
            Section {
                HStack {
                    Text("Pointer speed")
                    HelpMark(text: "How far the pointer moves for a finger drag. Further right is faster, up to four times the previous top. Scroll stays the same.")
                    Spacer()
                    Text(speedLabel)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Slider(value: speed, in: 0...1)
            } header: {
                Text("Pointer")
            }
            Section {
                Text("Use the computer's address on your network, or its Tailscale address. The pairing code is saved on this iPhone.")
                Text("Updates come from Shrimpweb Repo in AltStore or SideStore.")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    private var appearance: Binding<AppAppearance> {
        Binding(get: { model.settings.appearance }, set: { model.setAppearance($0) })
    }

    private var speed: Binding<Double> {
        Binding(
            get: { PointerSpeed.position(for: model.settings.pointerSpeed) },
            set: { model.setPointerSpeed(PointerSpeed.value(for: $0)) }
        )
    }

    private var speedLabel: String {
        String(format: "%.1f", model.settings.pointerSpeed)
    }
}

private struct HelpMark: View {
    var text: String
    @State private var shown = false

    var body: some View {
        Button {
            shown = true
        } label: {
            Image(systemName: "questionmark.circle")
                .font(.system(size: 15))
                .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .popover(isPresented: $shown, arrowEdge: .top) {
            Text(text)
                .font(.callout)
                .foregroundStyle(.primary)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: 260, alignment: .leading)
                .padding(12)
                .fixedSize(horizontal: false, vertical: true)
                .presentationCompactAdaptation(.popover)
        }
        .accessibilityLabel("Help")
        .accessibilityHint(text)
    }
}

struct PuckMark: View {
    var body: some View {
        Canvas { context, size in
            var path = Path()
            path.move(to: CGPoint(x: size.width * 0.22, y: size.height * 0.12))
            path.addLine(to: CGPoint(x: size.width * 0.22, y: size.height * 0.82))
            path.addLine(to: CGPoint(x: size.width * 0.42, y: size.height * 0.64))
            path.addLine(to: CGPoint(x: size.width * 0.56, y: size.height * 0.88))
            path.addLine(to: CGPoint(x: size.width * 0.70, y: size.height * 0.80))
            path.addLine(to: CGPoint(x: size.width * 0.54, y: size.height * 0.56))
            path.addLine(to: CGPoint(x: size.width * 0.78, y: size.height * 0.56))
            path.closeSubpath()
            context.fill(path, with: .foreground)
        }
    }
}

private struct PuckIcon: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(PhoneBrand.gradient.opacity(0.18))
            PuckMark()
                .foregroundStyle(PhoneBrand.gradient)
                .padding(7)
        }
        .frame(width: 32, height: 32)
    }
}

private struct TopGradientFill: UIViewRepresentable {
    func makeUIView(context: Context) -> Fill { Fill() }
    func updateUIView(_ uiView: Fill, context: Context) {}

    final class Fill: UIView {
        private let gradient = CAGradientLayer()

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            backgroundColor = .clear
            gradient.colors = [
                UIColor(red: 0x85 / 255, green: 0x59 / 255, blue: 0xA5 / 255, alpha: 1).cgColor,
                UIColor(red: 0x59 / 255, green: 0xA5 / 255, blue: 0x9A / 255, alpha: 1).cgColor
            ]
            gradient.locations = [0.10, 0.90]
            gradient.startPoint = CGPoint(x: 0, y: 0.5)
            gradient.endPoint = CGPoint(x: 1, y: 0.5)
            layer.addSublayer(gradient)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            setNeedsLayout()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            var ancestor = superview
            var steps = 0
            while let view = ancestor, steps < 6 {
                view.clipsToBounds = false
                ancestor = view.superview
                steps += 1
            }
            let top = window?.safeAreaInsets.top ?? 0
            gradient.frame = CGRect(x: 0, y: -top, width: bounds.width, height: bounds.height + top)
        }
    }
}

/// Swipes on the pad stay on the pad. Back is the button at the top left.
private struct PopGestureLock: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) {}

    final class Controller: UIViewController {
        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            setPopEnabled(false)
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            setPopEnabled(false)
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            setPopEnabled(true)
        }

        private func setPopEnabled(_ enabled: Bool) {
            guard let navigation = enclosingNavigationController() else { return }
            navigation.interactivePopGestureRecognizer?.isEnabled = enabled
            if #available(iOS 26.0, *) {
                navigation.interactiveContentPopGestureRecognizer?.isEnabled = enabled
            }
        }

        private func enclosingNavigationController() -> UINavigationController? {
            var current: UIViewController? = self
            while let controller = current {
                if let navigation = controller as? UINavigationController {
                    return navigation
                }
                if let navigation = controller.navigationController {
                    return navigation
                }
                current = controller.parent
            }
            return nil
        }
    }
}

private struct PhoneStatusBarStyle: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) {}

    final class Controller: UIViewController {
        override func viewDidLoad() {
            super.viewDidLoad()
            view.isUserInteractionEnabled = false
            view.backgroundColor = .clear
        }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            navigationController?.navigationBar.barStyle = .black
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            navigationController?.navigationBar.barStyle = .default
        }
    }
}
