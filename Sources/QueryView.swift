import SwiftUI

/// 一条聊天消息：用户说的话，或系统的查询结果
struct ChatMessage: Identifiable {
    let id = UUID()
    let isUser: Bool
    let text: String
    let result: QueryResult?
}

/// 查询页（微信式）：
/// - 上面是对话，问题在右、结果在左，自动滚到最新一条
/// - 底部一条输入栏：左边切键盘/麦克风，中间「按住 说话」或打字框
/// - 分货记录收在输入栏上方一条，点开才看清单
struct QueryView: View {
    @EnvironmentObject var store: SortingStore
    @StateObject private var speech = SpeechManager()
    /// 观察设置：换了底色/强调色当场生效
    @ObservedObject private var settings = AppSettings.shared

    @State private var date = Date()
    @State private var didInitDate = false
    @State private var messages: [ChatMessage] = []
    @State private var keyboardMode = false
    @State private var draft = ""
    @State private var holdActive = false
    /// 手指上滑到取消区：松手就丢弃这次录音（微信式）
    @State private var cancelZone = false
    /// 本次收尾是取消掉的，别查询
    @State private var discardNext = false
    @State private var cancelToast = false
    @State private var showPicks = false
    @State private var showHelp = false
    @State private var consumedTranscript = ""
    /// 上一句问的是哪样菜：接着问「3斤呢」「还有5斤的呢」时自动补上菜名
    @State private var contextItem = ""

    private var day: String { SortingStore.dayKey(of: date) }

    /// 识别词表：当天真在用的菜名 / 档口排前面，让离线识别优先认这些词
    private var vocab: [String] {
        let todayItems = Set(store.cells(on: day).map { $0.item })
        let todayStalls = Set(store.cells(on: day).map { $0.stall })
        let hot = store.allItems.filter { todayItems.contains($0) }
            + store.allStalls.filter { todayStalls.contains($0) }
        var out: [String] = []
        var seen = Set<String>()
        for w in hot + store.allItems + store.allStalls where !w.isEmpty && !seen.contains(w) {
            seen.insert(w)
            out.append(w)
        }
        return out
    }

    private let examples = [
        "土豆三斤五斤三十斤",
        "3斤的土豆哪个档口",
        "货都到齐了吗",
        "举3到齐了",
        "今天合计"
    ]

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                ZStack {
                    VStack(spacing: 0) {
                        dateBar
                        Divider()
                        chatList
                    }
                    // 播报中：这块面板上碰一下就让声音闭嘴（不用去找按钮）
                    if speech.isSpeaking {
                        Color.clear
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .contentShape(Rectangle())
                            .onTapGesture { speech.stopSpeaking() }
                    }
                }
                if let err = speech.errorMessage {
                    Text(err)
                        .font(.caption)
                        .foregroundColor(Theme.ruby)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                        .background(Theme.ruby.opacity(0.06))
                }
                picksBar
                inputBar
            }
            .navigationTitle("查询")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                if !didInitDate {
                    didInitDate = true
                    date = store.date(forDay: store.defaultDay)
                }
                warmUpVocab()
            }
            .onChange(of: day) { _ in
                // 换日期就重开一段对话，免得把前一天的答复混进来
                messages.removeAll()
                warmUpVocab()
            }
            .onChange(of: speech.isListening) { listening in
                if !listening {
                    // 上滑取消：这次说的话直接扔掉
                    if discardNext || speech.sessionCancelled {
                        discardNext = false
                        speech.sessionCancelled = false
                        consumedTranscript = speech.transcript
                        return
                    }
                    let t = speech.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !t.isEmpty && t != consumedTranscript {
                        consumedTranscript = t
                        SoundPlayer.shared.done()
                        send(t)
                    } else if t.isEmpty {
                        // 一个字都没听清：给个明确反馈，别让人以为卡死了
                        messages.append(ChatMessage(isUser: false, text: "没听清，按住再说一次", result: nil))
                    }
                }
            }
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button { showHelp = true } label: {
                        Image(systemName: "questionmark.circle")
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        Button {
                            settings.sfx.toggle()
                        } label: {
                            Label(settings.sfx ? "关闭提示音" : "开启提示音",
                                  systemImage: settings.sfx ? "speaker.slash" : "speaker.wave.2")
                        }
                        Divider()
                        Button { date = Date() } label: { Label("今天", systemImage: "calendar") }
                        if !store.activeDays.isEmpty {
                            Divider()
                            ForEach(store.activeDays.reversed(), id: \.self) { d in
                                Button {
                                    date = store.date(forDay: d)
                                } label: {
                                    Text(String(d.dropFirst(5)) + "（" + String(store.cells(on: d).count) + " 条）")
                                }
                            }
                        }
                    } label: {
                        Label("选择日期", systemImage: "calendar")
                    }
                }
            }
            .sheet(isPresented: $showPicks) {
                picksSheet.environmentObject(store)
            }
            .sheet(isPresented: $showHelp) {
                helpSheet
            }
        }
        .navigationViewStyle(.stack)
    }

    // MARK: - 顶部日期条

    private var dateBar: some View {
        HStack(spacing: 8) {
            DatePicker("查询日期", selection: $date, displayedComponents: .date)
                .datePickerStyle(.compact)
            let n = store.cells(on: day).count
            Text(n > 0 ? "\(n) 条" : "无数据")
                .font(Theme.num(12, weight: .semibold)).monospacedDigit()
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background((n > 0 ? Theme.amber : Color.secondary).opacity(0.13))
                .foregroundColor(n > 0 ? Theme.amberDeep : .secondary)
                .clipShape(Capsule())
            Spacer()
            if day != SortingStore.dayKey(of: Date()) {
                Button("今天") { date = Date() }
                    .font(.subheadline)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial)
    }

    // MARK: - 对话区

    private var chatList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 12) {
                    if messages.isEmpty {
                        overviewCard
                        emptyHint
                    }
                    ForEach(messages) { m in
                        messageRow(m)
                    }
                    Color.clear.frame(height: 1).id("BOTTOM")
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 12)
            }
            .onChange(of: messages.count) { _ in
                withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("BOTTOM", anchor: .bottom) }
            }
            .onChange(of: keyboardMode) { _ in
                withAnimation { proxy.scrollTo("BOTTOM", anchor: .bottom) }
            }
            .onChange(of: speech.isListening) { listening in
                if listening { withAnimation { proxy.scrollTo("BOTTOM", anchor: .bottom) } }
            }
        }
    }

    /// 进来第一眼先看到今天的情况：合计多少斤、几家到齐、还差几家。
    /// 以前这一页只有一句「按住说话」，空得很，也没告诉人现在什么情况。
    private var overviewCard: some View {
        let info = store.arrivalReport(day: day)
        let cells = store.cells(on: day)
        let total = store.dayTotal(day)
        let expected = info.expectedStalls.count
        let arrived = max(expected - info.unmarked.count, 0)
        let allIn = expected > 0 && arrived >= expected
        let isToday = day == SortingStore.dayKey(of: Date())
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(isToday ? "今天" : String(day.suffix(5)))
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(Theme.amberDeep)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Theme.amber.opacity(0.13))
                        .clipShape(Capsule())
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text(fmtQty(total))
                            .font(Theme.num(30, weight: .bold)).monospacedDigit()
                            .foregroundColor(Theme.ink)
                        Text("斤")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.secondary)
                    }
                    Text("\(cells.count) 条记录 · \(expected) 个档口 · \(store.allItems.count) 样菜")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
                Spacer(minLength: 6)
                ZStack {
                    Circle()
                        .stroke(Theme.jade.opacity(0.16), lineWidth: 7)
                    Circle()
                        .trim(from: 0, to: CGFloat(expected == 0 ? 0.001
                                                    : min(Double(arrived) / Double(expected), 1)))
                        .stroke(allIn ? Theme.jade : Theme.amber,
                                style: StrokeStyle(lineWidth: 7, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    VStack(spacing: 0) {
                        Text("\(arrived)/\(expected)")
                            .font(Theme.num(13, weight: .bold)).monospacedDigit()
                            .foregroundColor(Theme.ink)
                        Text("到齐")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundColor(.secondary)
                    }
                }
                .frame(width: 66, height: 66)
            }

            if settings.showStats {
                HStack(spacing: 6) {
                    chip(allIn ? "货都齐了" : "还差 \(max(expected - arrived, 0)) 家",
                         allIn ? Theme.jade : Theme.amberDeep)
                    if info.noData.count > 0 {
                        chip("\(info.noData.count) 家整条没录", Theme.ruby)
                    }
                    if info.notedOnly.count > 0 {
                        chip("\(info.notedOnly.count) 条只有备注", Theme.amberDeep)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
        .shadow(color: Color.black.opacity(0.05), radius: 12, x: 0, y: 5)
    }

    private func chip(_ text: String, _ color: Color) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(color.opacity(0.13))
            .foregroundColor(color)
            .clipShape(Capsule())
    }

    private var emptyHint: some View {
        VStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(Theme.amberGradient)
                    .frame(width: 56, height: 56)
                    .shadow(color: Theme.amberDeep.opacity(0.26), radius: 12, x: 0, y: 6)
                Image(systemName: "waveform")
                    .font(.system(size: 23, weight: .semibold))
                    .foregroundColor(.white)
            }
            .padding(.top, 4)

            VStack(spacing: 4) {
                Text("按住下面说话，我来查")
                    .font(.headline)
                Text("也可以点左下角键盘打字，问法随便说")
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }

            Button {
                showHelp = true
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "questionmark.circle")
                        .font(.system(size: 10, weight: .semibold))
                    Text("不知道怎么问？看左上角的问号")
                        .font(.system(size: 11, weight: .regular))
                }
                .foregroundColor(Theme.amberDeep.opacity(0.95))
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(Theme.amber.opacity(0.10))
                .clipShape(Capsule())
            }
            .buttonStyle(.plain)
            .padding(.top, 2)
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 2)
    }

    @ViewBuilder
    private func messageRow(_ m: ChatMessage) -> some View {
        HStack(alignment: .top, spacing: 8) {
            if m.isUser {
                // 自己说的话：靠右，右边带一个「我」的说话图标（微信式）
                // 卡片质感照旧（圆角、描边、阴影都留着），只是站到右边去
                Spacer(minLength: 40)
                VStack(alignment: .trailing, spacing: 6) {
                    Text(m.text)
                        .font(.body)
                        .foregroundColor(.primary)
                        .multilineTextAlignment(.trailing)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(13)
                .background(Theme.amber.opacity(0.10))
                .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                        .stroke(Theme.amber.opacity(0.28), lineWidth: 1)
                )
                .shadow(color: Color.black.opacity(0.06), radius: 10, x: 0, y: 4)
                avatarBottle()
            } else {
                avatar("waveform", tint: Theme.ink, solid: false)
                VStack(alignment: .leading, spacing: 6) {
                    if let r = m.result {
                        resultBody(r)
                        botFooter
                    } else if !m.text.isEmpty {
                        Text(m.text)
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                    }
                }
                .padding(13)
                .background(Color(.systemBackground))
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(Color.primary.opacity(0.06), lineWidth: 1)
                )
                // 左侧一条强调色竖条：一眼分得清「它说的」和「我说的」
                .overlay(alignment: .leading) {
                    Capsule()
                        .fill(Theme.amberGradient)
                        .frame(width: 3)
                        .padding(.vertical, 12)
                        .padding(.leading, 1)
                }
                .shadow(color: Color.black.opacity(0.06), radius: 10, x: 0, y: 4)
                Spacer(minLength: 24)
            }
        }
    }

    /// 说话图标：不给底块，直接浮在页面背景上，跟背景融在一起
    private func avatar(_ symbol: String, tint: Color, solid: Bool) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 19, weight: .medium))
            .foregroundColor(tint)
            .frame(width: 34, height: 34)
    }

    /// 「我说的」那一侧的小图标：真实啤酒瓶照片（已抠掉白底，透明贴在页面背景上）
    /// 斜着放；高度定死、宽度按原图比例自动算，等比例缩放，绝不压扁
    private func avatarBottle() -> some View {
        ZStack {
            // 脚下一层软散的影子：跟着倾斜往右下挪一点，看着像立在桌面上
            Ellipse()
                .fill(Color.black.opacity(0.18))
                .frame(width: 12, height: 2.6)
                .blur(radius: 1.8)
                .offset(x: 5.2, y: 15.2)

            if let img = BottleArt.image {
                Image(uiImage: img)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(height: 32)
                    .rotationEffect(.degrees(-22))
                    .shadow(color: Color.black.opacity(0.20), radius: 1.4, x: 0.8, y: 1.6)
            } else {
                avatarBottleDrawing()
            }
        }
        .frame(width: 34, height: 34)
    }

    /// 自绘版瓶子（留作备用，当前界面用的是照片版）
    /// —— 金黄皇冠盖、长细颈、圆肩瓶身、中间一圈米白标签，左侧高光右侧暗边，脚下一层散影
    /// 全自绘：不用 SF Symbol（没有酒瓶符号），也不铺底块，直接立在页面背景上
    private func avatarBottleDrawing() -> some View {
        let bodyW: CGFloat = 14
        let bodyH: CGFloat = 27
        // 绿色玻璃瓶的横向受光：左亮 → 右暗 → 最右一道反光
        let glass = LinearGradient(
            gradient: Gradient(stops: [
                .init(color: Color(red: 0.34, green: 0.74, blue: 0.45), location: 0.00),
                .init(color: Color(red: 0.15, green: 0.53, blue: 0.30), location: 0.34),
                .init(color: Color(red: 0.05, green: 0.26, blue: 0.14), location: 0.74),
                .init(color: Color(red: 0.17, green: 0.57, blue: 0.33), location: 1.00)
            ]),
            startPoint: .leading, endPoint: .trailing
        )
        return ZStack {
            // 脚下一层软散的影子：瓶子斜着放，影子就落在瓶底正下方（跟着倾斜往右挪一点）
            Ellipse()
                .fill(Color.black.opacity(0.20))
                .frame(width: 11, height: 2.4)
                .blur(radius: 1.6)
                .offset(x: 5.6, y: 14.6)

            VStack(spacing: 0) {
                // 皇冠盖：金属金，上亮下暗，腰上一道压痕
                RoundedRectangle(cornerRadius: 1.2, style: .continuous)
                    .fill(LinearGradient(
                        gradient: Gradient(stops: [
                            .init(color: Color(red: 1.00, green: 0.89, blue: 0.62), location: 0.00),
                            .init(color: Color(red: 0.91, green: 0.72, blue: 0.31), location: 0.55),
                            .init(color: Color(red: 0.64, green: 0.44, blue: 0.11), location: 1.00)
                        ]),
                        startPoint: .top, endPoint: .bottom))
                    .frame(width: 7.6, height: 3.6)
                    .overlay(alignment: .bottom) {
                        Rectangle()
                            .fill(Color.black.opacity(0.18))
                            .frame(height: 0.8)
                    }

                // 瓶身
                BeerBottleShape()
                    .fill(glass)
                    // 标签：米白，压在下半截瓶身上，本身也按瓶身弧度做一点点明暗
                    .overlay(alignment: .bottom) {
                        VStack(spacing: 1.1) {
                            RoundedRectangle(cornerRadius: 0.5)
                                .fill(Color(red: 0.55, green: 0.30, blue: 0.10).opacity(0.55))
                                .frame(width: 8, height: 0.9)
                            RoundedRectangle(cornerRadius: 0.5)
                                .fill(Color(red: 0.55, green: 0.30, blue: 0.10).opacity(0.35))
                                .frame(width: 6, height: 0.9)
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 7.4)
                        .background(
                            LinearGradient(
                                gradient: Gradient(stops: [
                                    .init(color: Color(red: 0.99, green: 0.96, blue: 0.88), location: 0.00),
                                    .init(color: Color(red: 0.94, green: 0.90, blue: 0.80), location: 0.62),
                                    .init(color: Color(red: 0.80, green: 0.74, blue: 0.62), location: 1.00)
                                ]),
                                startPoint: .leading, endPoint: .trailing)
                        )
                        .padding(.bottom, 5.2)
                    }
                    // 玻璃表面的竖高光：压在标签上，才像反光而不是贴纸
                    .overlay {
                        GeometryReader { g in
                            Capsule()
                                .fill(LinearGradient(
                                    colors: [Color.white.opacity(0.62),
                                             Color.white.opacity(0.06)],
                                    startPoint: .top, endPoint: .bottom))
                                .frame(width: 1.8, height: g.size.height * 0.58)
                                .offset(x: g.size.width * 0.21, y: g.size.height * 0.26)
                                .blur(radius: 0.35)
                        }
                    }
                    .clipShape(BeerBottleShape())
                    .frame(width: bodyW, height: bodyH)
                    // 整瓶一层贴身投影，立体感的最后一笔
                    .shadow(color: Color.black.opacity(0.28), radius: 1.1, x: 0.7, y: 1.3)
            }
            // 斜着放：瓶口朝右上，像随手搁在桌上
            .rotationEffect(.degrees(-24))
        }
        .frame(width: 34, height: 34)
    }

    private var botFooter: some View {
        HStack(spacing: 14) {
            if speech.isSpeaking {
                // 不再给「停止播报」按钮：碰一下屏幕就停，这里只做个提示
                Label("正在播报 · 碰一下屏幕就停", systemImage: "speaker.wave.2.fill")
                    .font(.caption)
                    .foregroundColor(Theme.amberDeep)
            } else {
                Button { speech.replay() } label: {
                    Label("再听一遍", systemImage: "speaker.waveform")
                        .font(.caption)
                }
                .buttonStyle(.plain)
                .foregroundColor(Theme.amberDeep)
            }
            Spacer()
        }
    }

    // MARK: - 结果气泡内容

    @ViewBuilder
    private func resultBody(_ r: QueryResult) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            resultHeader(r)
            resultMain(r)
            if !r.nearby.isEmpty {
                nearbyRow(r)
            }
        }
    }

    private func resultHeader(_ r: QueryResult) -> some View {
        HStack {
            Text(r.title.isEmpty ? "查询结果" : r.title)
                .font(.headline)
                .foregroundColor(r.didMark ? Theme.jade : .primary)
            Spacer()
            Text(kindLabel(r.kind))
                .font(.caption2)
                .foregroundColor(.secondary)
        }
    }

    @ViewBuilder
    private func resultMain(_ r: QueryResult) -> some View {
        if r.kind == .batch {
            batchBody(r)
        } else if r.kind == .arrival {
            if let info = r.arrival {
                arrivalBody(info)
            }
        } else if r.kind == .none {
            VStack(alignment: .leading, spacing: 6) {
                Text(r.title.isEmpty ? "没有找到相关菜品或档口" : r.title)
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                if !r.tip.isEmpty {
                    Text(r.tip)
                        .font(.footnote)
                        .foregroundColor(Theme.amberDeep)
                }
            }
        } else {
            hintLine(r)
            rowsBlock(r)
        }
    }

    @ViewBuilder
    private func hintLine(_ r: QueryResult) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if r.kind == .weight {
                let msg: String = r.approximate
                    ? "没有正好「\(r.title)」的，下面是实际分配（最接近的排前）"
                    : "\(r.rows.count) 家档口拿到这个数"
                Text(msg)
                    .font(.subheadline)
                    .foregroundColor(r.approximate ? Theme.amberDeep : .secondary)
            } else {
                Text("合计：\(fmtQty(r.total)) 斤")
                    .font(.subheadline.bold())
                    .foregroundColor(Theme.amberDeep)
            }
            if !r.tip.isEmpty {
                Text(r.tip)
                    .font(.footnote)
                    .foregroundColor(Theme.amberDeep)
            }
        }
    }

    @ViewBuilder
    private func rowsBlock(_ r: QueryResult) -> some View {
        if r.rows.isEmpty {
            Text("没有匹配的记录")
                .font(.subheadline)
                .foregroundColor(.secondary)
        } else {
            Divider()
            ForEach(r.rows) { row in
                rowLine(r, row)
            }
        }
    }

    /// 一行查询结果：右边带勾，点一下就是「这行已到」（跟今日已到货同一份数据）
    @ViewBuilder
    private func rowLine(_ r: QueryResult, _ row: QueryRow) -> some View {
        let names = pickNames(r, row)
        let done = store.isPickDone(item: names.item, stall: names.stall,
                                   qty: row.qty, unit: row.unit, day: day)
        let canMark = names.stall != ""
        Button {
            guard canMark else { return }
            store.togglePickDone(item: names.item, stall: names.stall,
                                 qty: row.qty, unit: row.unit, day: day)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if canMark {
                    Image(systemName: done ? "checkmark.square.fill" : "square")
                        .font(.system(size: 17))
                        .foregroundColor(done ? Theme.jade : Color(.tertiaryLabel))
                }
                Text(row.name)
                    .font(.body)
                    .strikethrough(done)
                    .foregroundColor(done ? .secondary : .primary)
                if !row.note.isEmpty {
                    // 备注跟数量同字号、带括号，现场一眼能看到第二笔
                    Text(row.noteText)
                        .font(.body)
                        .foregroundColor(Theme.amberDeep)
                }
                Spacer()
                Text(row.text)
                    .font(.body.bold())
                    .foregroundColor(done ? .secondary : .primary)
                if done {
                    Text("已到")
                        .font(.caption2)
                        .foregroundColor(Theme.jade)
                }
            }
        }
        .buttonStyle(.plain)
    }

    /// 这行对应「哪样菜 + 哪个档口」：按档口查时，行里写的是菜品名
    private func pickNames(_ r: QueryResult, _ row: QueryRow) -> (item: String, stall: String) {
        switch r.kind {
        case .stall:
            return (row.name, r.title)
        case .item, .weight:
            return (r.item.isEmpty ? r.title : r.item, row.name)
        default:
            return ("", "")
        }
    }

    private func nearbyRow(_ r: QueryResult) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Divider()
            Text("名字相近的菜品")
                .font(.caption2)
                .foregroundColor(.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(r.nearby, id: \.self) { name in
                        Button {
                            send(name)
                        } label: {
                            Text(name)
                                .font(.subheadline)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Theme.amber.opacity(0.12))
                                .foregroundColor(Theme.amberDeep)
                                .clipShape(Capsule())
                        }
                    }
                }
            }
        }
    }

    // MARK: - 一次分一批货

    @ViewBuilder
    private func batchBody(_ r: QueryResult) -> some View {
        let dayItemTotal = store.itemTotal(r.title, day: day)
        let exactCount = r.lines.filter { $0.exact }.count
        VStack(alignment: .leading, spacing: 8) {
            Text("\(exactCount) 份 · 合计 \(fmtQty(r.total)) 斤")
                .font(.caption)
                .foregroundColor(.secondary)
            ForEach(r.lines.indices, id: \.self) { i in
                let line = r.lines[i]
                if line.exact {
                    pickRow(item: r.title, line: line)
                } else {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Text(line.text)
                                .font(.subheadline.bold())
                                .foregroundColor(Theme.amberDeep)
                                .frame(minWidth: 56, alignment: .leading)
                            Text("没有档口要这个规格")
                                .font(.caption)
                                .foregroundColor(Theme.ruby)
                            Spacer()
                        }
                        if !line.nearest.isEmpty {
                            Text("最近的是：" + line.nearest.map { $0.name + " " + $0.text }.joined(separator: "、"))
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                    .padding(.vertical, 1)
                }
            }
            if r.total > 0 && abs(dayItemTotal - r.total) > 0.01 {
                Divider()
                Text("当日\(r.title)合计 \(fmtQty(dayItemTotal)) 斤，这一单 \(fmtQty(r.total)) 斤，"
                     + (dayItemTotal > r.total ? "还差 " : "多了 ") + fmtQty(abs(dayItemTotal - r.total)) + " 斤")
                    .font(.caption)
                    .foregroundColor(dayItemTotal > r.total ? Theme.amberDeep : .secondary)
            }
        }
    }

    /// 一行 = 一「份」货分给一家档口，点一下就是已分好
    @ViewBuilder
    private func pickRow(item: String, line: BatchLine) -> some View {
        let p = store.pickList(on: day).first {
            $0.item == item && $0.stall == line.stall
                && $0.unit == line.unit && abs($0.qty - line.qty) < 0.01 && $0.seq == line.seq
        }
        Button {
            if let p = p { store.togglePick(p.id, day: day) }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: (p?.done ?? false) ? "checkmark.square.fill" : "square")
                    .font(.body)
                    .foregroundColor((p?.done ?? false) ? Theme.jade : .secondary)
                Text(line.text)
                    .font(.subheadline.bold())
                    .foregroundColor(Theme.amberDeep)
                    .frame(minWidth: 52, alignment: .leading)
                Text(line.stallText)
                    .font(.body.bold())
                    .strikethrough(p?.done ?? false)
                if !line.note.isEmpty {
                    // 括号里的备注跟档口名同样大，不缩成小字
                    Text("（备注：\(line.note)）")
                        .font(.body)
                        .foregroundColor(Theme.amberDeep)
                }
                Spacer()
                if p?.done ?? false {
                    Text("已到")
                        .font(.caption2)
                        .foregroundColor(Theme.jade)
                }
            }
            .padding(.vertical, 2)
        }
        .buttonStyle(.plain)
    }

    // MARK: - 已到货记录（收在输入栏上方）

    @ViewBuilder
    private var picksBar: some View {
        let s = store.pickSummary(day: day)
        if s.count > 0 {
            Button { showPicks = true } label: {
                HStack(spacing: 8) {
                    Image(systemName: "checklist")
                        .foregroundColor(Theme.amberDeep)
                    Text("今日已到货")
                        .font(.subheadline.bold())
                    Text("已到 \(s.done)/\(s.count) 笔 · 合计 \(fmtQty(s.total)) 斤")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(Color(.secondarySystemBackground))
            }
            .buttonStyle(.plain)
        }
    }

    private var picksSheet: some View {
        let list = store.pickList(on: day)
        let s = store.pickSummary(day: day)
        return NavigationView {
            List {
                Section {
                    HStack {
                        Text("已到 \(s.done)/\(s.count) 笔")
                        Spacer()
                        Text("合计 \(fmtQty(s.total)) 斤")
                            .foregroundColor(Theme.amberDeep)
                    }
                    .font(.subheadline)
                    if s.done < s.count {
                        Button("全部标为已到") { store.markAllPicksDone(day: day) }
                            .font(.subheadline)
                    }
                }
                Section {
                    ForEach(list) { p in
                        Button { store.togglePick(p.id, day: day) } label: {
                            HStack(spacing: 10) {
                                Image(systemName: p.done ? "checkmark.square.fill" : "square")
                                    .foregroundColor(p.done ? Theme.jade : .secondary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(p.item + " " + p.text)
                                        .strikethrough(p.done)
                                        .foregroundColor(p.done ? .secondary : .primary)
                                    Text("→ " + p.stallText + "   " + p.time)
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }
                                Spacer()
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("今日已到货记录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { showPicks = false }
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    // MARK: - 底部输入栏（微信式）

    private var inputBar: some View {
        HStack(spacing: 8) {
            Button { keyboardMode.toggle() } label: {
                Image(systemName: keyboardMode ? "mic.fill" : "keyboard")
                    .font(.system(size: 21))
                    .foregroundColor(.secondary)
                    .frame(width: 36, height: 40)
            }
            .buttonStyle(.plain)

            if keyboardMode {
                TextField("打字查询：土豆三斤五斤三十斤", text: $draft)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 9)
                    .background(Color(.secondarySystemBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .submitLabel(.send)
                    .onSubmit { commitDraft() }
                Button("发送") { commitDraft() }
                    .font(.subheadline.bold())
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                ? Color.secondary.opacity(0.25) : Theme.amber)
                    .foregroundColor(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            } else {
                talkButton
            }
        }
        .padding(.horizontal, 10)
        .padding(.top, 8)
        .padding(.bottom, 8)
        .background(.ultraThinMaterial)
        .overlay(
            Rectangle()
                .fill(Color.primary.opacity(0.06))
                .frame(height: 0.5),
            alignment: .top
        )
    }

    /// 按住说话：松开发送；手指往上滑出按钮（微信式）就变成「松开取消」
    private var talkButton: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(speech.isListening
                      ? (cancelZone ? Theme.ruby : Theme.jade).opacity(0.14)
                      : Color(.secondarySystemBackground))
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(speech.isListening
                        ? (cancelZone ? Theme.ruby : Theme.jade).opacity(0.45)
                        : Color.primary.opacity(0.06),
                        lineWidth: 1)
            if speech.isListening {
                if cancelZone {
                    HStack(spacing: 7) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 15, weight: .semibold))
                        Text("松开手指，取消发送")
                            .font(.subheadline.bold())
                    }
                    .foregroundColor(Theme.ruby)
                } else {
                    HStack(spacing: 10) {
                        LevelBars(meter: speech.meter)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("松开发送")
                                .font(.subheadline.bold())
                                .foregroundColor(Theme.ink)
                            Text("上滑取消")
                                .font(.system(size: 10))
                                .foregroundColor(.secondary)
                        }
                    }
                }
            } else {
                HStack(spacing: 6) {
                    Image(systemName: "mic.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(Theme.amber)
                    Text("按住 说话")
                        .font(.subheadline.bold())
                        .foregroundColor(Theme.ink)
                }
            }
        }
        .frame(height: 46)
        .contentShape(Rectangle())
        .overlay(alignment: .top) {
            if cancelToast {
                Text("已取消")
                    .font(.caption.bold())
                    .foregroundColor(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Theme.ink.opacity(0.86))
                    .clipShape(Capsule())
                    .offset(y: -34)
                    .transition(.opacity)
            }
        }
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { v in
                    if !holdActive {
                        holdActive = true
                        cancelZone = false
                        SoundPlayer.shared.start()
                        speech.startListening(contextual: vocab)
                    }
                    // 只有往上滑才取消（手指往下拖不动音量条那套，别误触）
                    let up = -v.translation.height
                    let inZone = up > 52
                    if inZone != cancelZone {
                        cancelZone = inZone
                        UIImpactFeedbackGenerator(style: inZone ? .medium : .light).impactOccurred()
                    }
                }
                .onEnded { v in
                    holdActive = false
                    let up = -v.translation.height
                    if cancelZone || up > 52 {
                        cancelZone = false
                        discardNext = true
                        speech.cancelListening()
                        showCancelled()
                    } else {
                        cancelZone = false
                        speech.stopListening()
                    }
                }
        )
    }

    private func showCancelled() {
        SoundPlayer.shared.cancel()
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
        withAnimation(.easeOut(duration: 0.15)) { cancelToast = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
            withAnimation(.easeIn(duration: 0.2)) { cancelToast = false }
        }
    }

    /// 微信式音量条在 LevelBars 里，只让那一小块跟着刷新

    private func commitDraft() {
        let t = draft
        draft = ""
        send(t)
    }

    /// 后台把识别词表 / 纠错索引先算好，第一次说话就不用等（词表本身在主线程取，很快）
    private func warmUpVocab() {
        let v = vocab
        Task.detached(priority: .utility) {
            TextCorrector.prepare(v)
        }
    }

    // MARK: - 到货核对

    @ViewBuilder
    private func arrivalBody(_ info: ArrivalInfo) -> some View {
        let marked = info.expectedStalls.filter { info.arrivedMarked.contains($0) }.count
        VStack(alignment: .leading, spacing: 8) {
            if let stall = info.stall {
                Text("\(stall)：\(info.filled) 样有数量，共 \(info.totalCells) 条记录")
                    .font(.subheadline)
                Text(store.isArrived(stall, day: info.day) ? "已标记「货已到齐」" : "还没标记「货已到齐」")
                    .font(.subheadline)
                    .foregroundColor(store.isArrived(stall, day: info.day) ? Theme.jade : Theme.amberDeep)
            } else {
                Text("应有档口 \(info.expectedStalls.count) 个，已标到齐 \(marked) 个")
                    .font(.subheadline)
                ProgressView(value: Double(marked),
                             total: Double(max(info.expectedStalls.count, 1)))
                    .tint(Theme.jade)
                if !info.noData.isEmpty {
                    Text("整条还没录（\(info.noData.count) 个）：" + info.noData.prefix(8).joined(separator: "、"))
                        .font(.subheadline)
                        .foregroundColor(Theme.ruby)
                }
            }

            if !info.notedOnly.isEmpty || !info.missing.isEmpty {
                DisclosureGroup {
                    ForEach(info.notedOnly.indices, id: \.self) { i in
                        let row = info.notedOnly[i]
                        Text("· " + row.name.replacingOccurrences(of: "·", with: " ") + row.noteText)
                            .font(.subheadline)
                    }
                    ForEach(info.missing.indices, id: \.self) { i in
                        let row = info.missing[i]
                        Text("· " + row.name + "（上次 " + fmtQty(row.qty) + " 斤）")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                } label: {
                    Text(detailLabel(info))
                        .font(.caption)
                        .foregroundColor(Theme.amberDeep)
                }
            }
            if info.stall == nil && !info.unmarked.isEmpty {
                Text("还没标到齐的档口（\(info.unmarked.count)）")
                    .font(.caption)
                Text(info.unmarked.prefix(12).joined(separator: "、"))
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            if info.stall == nil && info.noData.isEmpty && info.notedOnly.isEmpty
                && info.missing.isEmpty && info.unmarked.isEmpty {
                Label("都齐了", systemImage: "checkmark.seal.fill")
                    .font(.subheadline)
                    .foregroundColor(Theme.jade)            }
        }
    }

    private func detailLabel(_ info: ArrivalInfo) -> String {
        var parts: [String] = []
        if !info.notedOnly.isEmpty {
            parts.append(String(info.notedOnly.count) + " 条只写备注没斤数")
        }
        if !info.missing.isEmpty {
            parts.append("比上一日少 " + String(info.missing.count) + " 样")
        }
        return "查看明细：" + parts.joined(separator: "，")
    }

    private var helpSheet: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("试一句").font(.headline)
                    Text("点一下就直接问，不用自己组织语言")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    VStack(spacing: 8) {
                        ForEach(examples, id: \.self) { ex in
                            Button {
                                showHelp = false
                                send(ex)
                            } label: {
                                HStack(spacing: 9) {
                                    Image(systemName: "quote.bubble.fill")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundColor(Theme.amber)
                                    Text(ex)
                                        .font(.subheadline)
                                        .foregroundColor(.primary)
                                    Spacer(minLength: 4)
                                    Image(systemName: "arrow.up.right")
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundColor(.secondary)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .background(Color(.secondarySystemGroupedBackground))
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .stroke(Color.primary.opacity(0.06), lineWidth: 1)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    Text("能问什么").font(.headline).padding(.top, 4)
                    Text("· 说菜名（白菜）→ 各档口分别要多少\n"
                         + "· 说档口（冰2）→ 这个档口当日所有菜\n"
                         + "· 说「1斤的土豆哪个档口」→ 直接答是谁家要的\n"
                         + "· 送货来了说「土豆三斤五斤三十斤」→ 每个规格各答一家，点一下就是已到\n"
                         + "· 说「举3到齐了」→ 直接把该档口标成已到齐；说「货都到齐了吗」→ 查还差哪几个\n"
                         + "· 说「今天合计」→ 当日总斤数")
                        .font(.subheadline)
                    Text("用法").font(.headline)
                    Text("· 底部「按住 说话」松开即查询，说话时能看到音量条；点左下角键盘图标可以打字\n"
                         + "· 每条答复下面有「再听一遍」；播报的时候碰一下屏幕就立刻停\n"
                         + "· 输入栏上方「今日已到货」点开能看到当天每一笔记录，勾一下就标已到\n"
                         + "· 档口名下面的圆圈勾满，就是整家货都到齐了，目录里同步显示")
                        .font(.subheadline)
                    Text("权限").font(.headline)
                    Text("首次使用请允许麦克风和语音识别。识别走联网（更准更快），没网时自动改用本机识别，不用手选。录入、查询、统计都在本机，不需要网。")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
                .padding()
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle("查询用法")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { showHelp = false }
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    private func kindLabel(_ kind: QueryResult.Kind) -> String {
        switch kind {
        case .item: return "菜品→档口"
        case .stall: return "档口→菜品"
        case .dayTotal: return "当日总量"
        case .weight: return "谁家要的"
        case .batch: return "一次分货"
        case .arrival: return "到货核对"
        case .none: return ""
        }
    }

    // MARK: - 执行查询

    private func send(_ raw: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return }

        // 现场吵，一次没听清：说「再念一遍」就直接重播，不用重新问一遍
        let plain = TextCorrector.stripPunctuation(text)
            .replacingOccurrences(of: " ", with: "")
        let replayWords = ["再念一遍", "再说一遍", "再读一遍", "再播一遍", "重复一遍", "再说一次"]
        if replayWords.contains(where: { plain.contains($0) }) {
            messages.append(ChatMessage(isUser: true, text: text, result: nil))
            if speech.lastSpokenText.isEmpty {
                messages.append(ChatMessage(isUser: false, text: "还没有可以重播的内容，先问一句吧。",
                                            result: nil))
            } else {
                messages.append(ChatMessage(isUser: false, text: "", result: nil))
                speech.replay()
            }
            return
        }

        // 先用词表纠正同音/近形错字，再查询（气泡里也用纠正后的文字）
        let fixed = TextCorrector.corrected(text, vocab: vocab)
        let r = store.search(fixed, day: day, context: contextItem.isEmpty ? nil : contextItem)
        // 记住这次问的菜，下一句省略菜名时接着用
        if !r.item.isEmpty { contextItem = r.item }
        messages.append(ChatMessage(isUser: true, text: fixed, result: nil))
        messages.append(ChatMessage(isUser: false, text: "", result: r))
        speech.speak(settings.concise ? shortSpeak(r) : speakText(r))
    }

    /// 「只播结论」时的短句：一句说完，细节留在屏幕上自己看
    private func shortSpeak(_ r: QueryResult) -> String {
        switch r.kind {
        case .none:
            return r.title.isEmpty ? "没找到" : r.title
        case .dayTotal:
            return "今天合计 " + fmtQty(r.total) + " 斤"
        case .arrival:
            guard let info = r.arrival else { return "没有核对数据" }
            if let s = info.stall {
                return s + (store.isArrived(s, day: info.day) ? "，已到齐" : "，还没到齐")
            }
            if info.unmarked.isEmpty {
                return "货都齐了，" + String(info.expectedStalls.count) + " 个档口全到"
            }
            return "还差 " + String(info.unmarked.count) + " 个档口："
                + info.unmarked.prefix(2).joined(separator: "，")
        case .weight:
            if r.rows.isEmpty { return "没找到「" + r.title + "」要货的档口" }
            return r.title + "，是 " + r.rows.prefix(2).map { $0.name }.joined(separator: "、")
                + (r.rows.count > 2 ? " 等 " + String(r.rows.count) + " 家" : "")
        case .item:
            return r.title + "，" + fmtQty(r.total) + " 斤，" + String(r.rows.count) + " 家要"
        case .stall:
            return r.title + "，" + String(r.rows.count) + " 样，" + fmtQty(r.total) + " 斤"
        case .batch:
            return r.title + "，" + String(r.lines.filter { $0.exact }.count) + " 份，都报完了"
        }
    }

    /// 播报文案：档口名后统一加逗号，避免「举3」和「5斤」连读成「举35斤」
    private func speakText(_ r: QueryResult) -> String {
        switch r.kind {
        case .none:
            if r.title.isEmpty { return "没有找到相关菜品或档口" }
            return r.title + (r.tip.isEmpty ? "" : "。" + r.tip)
        case .dayTotal:
            return "当日合计，\(fmtQty(r.total))斤"
        case .item:
            if r.rows.isEmpty {
                return "\(r.title)，今天没有分配"
            }
            let head = "\(r.title)，合计\(fmtQty(r.total))斤。"
            let parts = r.rows.prefix(6).map { "\($0.name)，\($0.text)" }
            let tail = r.rows.count > 6 ? "，等\(r.rows.count)个档口" : ""
            var s = head + parts.joined(separator: "；") + tail
            if !r.tip.isEmpty { s += "。" + r.tip }
            return s
        case .stall:
            if r.rows.isEmpty { return "\(r.title)，今天没有要货" }
            let head = "\(r.title)，共\(r.rows.count)样，合计\(fmtQty(r.total))斤。"
            let parts = r.rows.prefix(6).map { "\($0.name)，\($0.text)" }
            let tail = r.rows.count > 6 ? "，等\(r.rows.count)样菜" : ""
            return head + parts.joined(separator: "；") + tail
        case .weight:
            if r.rows.isEmpty {
                return "没有找到\(r.title)要货的档口"
            }
            let names = r.rows.map { $0.name }.joined(separator: "，")
            if r.approximate {
                return "没有正好\(r.title)的，最接近的是\(names)，分别是\(r.rows.map { fmtQty($0.qty) + $0.unit }.joined(separator: "，"))"
            }
            return "\(r.title)，是\(names)要的，共\(r.rows.count)家"
        case .batch:
            var parts: [String] = ["\(r.title)，\(r.lines.filter { $0.exact }.count) 份"]
            for line in r.lines where line.exact {
                parts.append("\(line.text)，\(line.stallText)")
            }
            for line in r.lines where !line.exact {
                parts.append("\(line.text) 没有档口要")
            }
            let dayItemTotal = store.itemTotal(r.title, day: day)
            if r.total > 0 && dayItemTotal > r.total + 0.01 {
                parts.append("当日合计还差 \(fmtQty(dayItemTotal - r.total)) 斤")
            }
            return parts.joined(separator: "。")
        case .arrival:
            guard let info = r.arrival else { return "没有核对数据" }
            var parts: [String] = []
            if r.didMark {
                parts.append(r.markedStall + (store.isArrived(r.markedStall, day: info.day) ? " 已标到齐" : " 已取消到齐"))
                if info.unmarked.isEmpty {
                    parts.append("所有档口都标完了")
                } else {
                    parts.append("还差 " + String(info.unmarked.count) + " 个档口")
                }
            } else if let stall = info.stall {
                parts.append("\(stall)，" + String(info.filled) + " 样有数量")
                parts.append(store.isArrived(stall, day: info.day) ? "已标到齐" : "还没标到齐")
            } else if info.unmarked.isEmpty {
                parts.append(String(info.expectedStalls.count) + " 个档口都标到齐了")
            } else {
                // 结论先行：现场只想听还差哪几个
                parts.append("还差 " + String(info.unmarked.count) + " 个档口："
                             + info.unmarked.prefix(4).joined(separator: "，"))
            }
            if !info.noData.isEmpty {
                parts.append("其中 " + String(info.noData.count) + " 个整条还没录："
                             + info.noData.prefix(3).joined(separator: "，"))
            }
            if !info.notedOnly.isEmpty {
                parts.append("有 " + String(info.notedOnly.count) + " 条只写了备注没斤数")
            }
            return parts.joined(separator: "。")
        }
    }
}

/// 啤酒瓶的轮廓：长细颈 + 圆肩 + 直身 + 微收的瓶底
/// 单独抽成 Shape，是为了让填充、高光、标签三层共用同一条边，边线才不会毛
struct BeerBottleShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let w = rect.width
        let h = rect.height
        let cx = rect.midX
        let neckW = w * 0.34
        let shoulderY = h * 0.30
        let shoulderR = w * 0.45
        let corner: CGFloat = 2.2

        // 左颈口 → 右颈口 → 右肩 → 右身 → 右底 → 左底 → 左身 → 左肩 → 回颈口
        p.move(to: CGPoint(x: cx - neckW / 2, y: rect.minY))
        p.addLine(to: CGPoint(x: cx + neckW / 2, y: rect.minY))
        p.addLine(to: CGPoint(x: cx + neckW / 2, y: shoulderY - 1.0))
        p.addCurve(to: CGPoint(x: rect.maxX, y: shoulderY + shoulderR * 0.85),
                   control1: CGPoint(x: cx + neckW / 2 + 0.5, y: shoulderY + 0.7),
                   control2: CGPoint(x: rect.maxX - 0.8, y: shoulderY + 0.1))
        p.addLine(to: CGPoint(x: rect.maxX, y: h - corner))
        p.addQuadCurve(to: CGPoint(x: rect.maxX - corner, y: h),
                       control: CGPoint(x: rect.maxX, y: h))
        p.addLine(to: CGPoint(x: rect.minX + corner, y: h))
        p.addQuadCurve(to: CGPoint(x: rect.minX, y: h - corner),
                       control: CGPoint(x: rect.minX, y: h))
        p.addLine(to: CGPoint(x: rect.minX, y: shoulderY + shoulderR * 0.85))
        p.addCurve(to: CGPoint(x: cx - neckW / 2, y: shoulderY - 1.0),
                   control1: CGPoint(x: rect.minX + 0.8, y: shoulderY + 0.1),
                   control2: CGPoint(x: cx - neckW / 2 - 0.5, y: shoulderY + 0.7))
        p.closeSubpath()
        return p
    }
}

/// 微信式音量条：说话越大声，条越高，确认麦克风真的在收。
/// 独立成 View、只观察 LevelMeter —— 音量每帧都在变，不能让它带着整页消息一起重绘
struct LevelBars: View {
    @ObservedObject var meter: LevelMeter

    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<7) { i in
                let mid = 3.0 - abs(Double(i) - 3.0)
                Capsule()
                    .fill(Theme.ruby.opacity(0.8))
                    .frame(width: 3,
                           height: CGFloat(5 + mid * 3) * CGFloat(0.35 + Double(meter.value) * 1.2))
            }
        }
        .frame(height: 26)
        .animation(.easeOut(duration: 0.12), value: meter.value)
    }
}
