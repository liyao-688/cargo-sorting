import SwiftUI

/// 语音查询：说菜名 → 播报各档口分配；说档口名 → 播报当日菜品；全程离线
struct QueryView: View {
    @EnvironmentObject var store: SortingStore
    @StateObject private var speech = SpeechManager()

    @State private var date = Date()
    @State private var result: QueryResult? = nil
    @State private var textQuery = ""
    @State private var holdActive = false

    private var day: String { SortingStore.dayKey(of: date) }

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 16) {
                    DatePicker("查询日期", selection: $date, in: ...Date(), displayedComponents: .date)
                        .datePickerStyle(.compact)
                        .padding(.horizontal)

                    VStack(spacing: 10) {
                        Image(systemName: speech.isListening ? "waveform.circle.fill" : "mic.circle.fill")
                            .font(.system(size: 84))
                            .foregroundColor(speech.isListening ? .red : .orange)
                            .scaleEffect(speech.isListening ? 1.12 : 1.0)
                            .animation(.easeInOut(duration: 0.15), value: speech.isListening)
                        Text(speech.isListening ? "正在聆听… 松开结束" : "按住说话，松开查询")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                    }
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { _ in
                                if !holdActive {
                                    holdActive = true
                                    result = nil
                                    speech.startListening(contextual: store.allItems + store.allStalls)
                                }
                            }
                            .onEnded { _ in
                                holdActive = false
                                speech.stopListening()
                            }
                    )
                    .padding(.top, 4)

                    if !speech.transcript.isEmpty {
                        Text("听到：\(speech.transcript)")
                            .font(.headline)
                            .padding(.horizontal)
                    }

                    if let err = speech.errorMessage {
                        Text(err)
                            .font(.footnote)
                            .foregroundColor(.red)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal)
                    }

                    HStack {
                        TextField("也可以打字：白菜 / 冰2", text: $textQuery)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit { run(textQuery) }
                        Button("查询") { run(textQuery) }
                            .buttonStyle(.borderedProminent)
                    }
                    .padding(.horizontal)

                    if let r = result {
                        resultCard(r)
                        HStack(spacing: 12) {
                            if speech.isSpeaking {
                                Button { speech.stopSpeaking() } label: {
                                    Label("停止播报", systemImage: "stop.circle.fill")
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(.red)
                            }
                            if !speech.lastSpokenText.isEmpty {
                                Button { speech.replay() } label: {
                                    Label("再听一遍", systemImage: "speaker.waveform.fill")
                                }
                                .buttonStyle(.bordered)
                            }
                        }
                    }

                    Text("按住麦克风说话、松开即查询（微信式）；播报中可随时点「停止播报」。\n语音识别与播报全程在手机本地完成，不联网。\n说菜名（如“白菜”）查各档口分配；说档口名（如“冰2”）查当日菜品；说“今天合计”查总量。\n首次使用请允许麦克风和语音识别权限；若提示不支持离线识别，请到 设置→通用→键盘 开启“听写”。")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                        .padding()
                }
                .padding(.bottom, 24)
            }
            .navigationTitle("语音查询")
            .navigationBarTitleDisplayMode(.inline)
            .onChange(of: speech.isListening) { listening in
                if !listening && !speech.transcript.isEmpty {
                    run(speech.transcript)
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    @ViewBuilder
    private func resultCard(_ r: QueryResult) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(r.title.isEmpty ? "查询结果" : r.title)
                    .font(.title2.bold())
                Spacer()
                Text(kindLabel(r.kind))
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            if r.kind == .none {
                Text("没有找到相关菜品或档口")
                    .foregroundColor(.secondary)
            } else {
                Text("合计：\(fmtQty(r.total)) 斤")
                    .font(.title3.bold())
                    .foregroundColor(.orange)
                if !r.rows.isEmpty {
                    Divider()
                    ForEach(r.rows) { row in
                        HStack {
                            Text(row.name)
                                .font(.body)
                            if !row.note.isEmpty {
                                Text(row.note)
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                            Spacer()
                            Text(fmtQty(row.qty) + "斤")
                                .font(.body.bold())
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Color(.secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .padding(.horizontal)
    }

    private func kindLabel(_ kind: QueryResult.Kind) -> String {
        switch kind {
        case .item: return "菜品 → 档口"
        case .stall: return "档口 → 菜品"
        case .dayTotal: return "当日总量"
        case .none: return ""
        }
    }

    private func run(_ raw: String) {
        let r = store.search(raw, day: day)
        result = r
        speech.speak(speakText(r))
    }

    private func speakText(_ r: QueryResult) -> String {
        switch r.kind {
        case .none:
            return "没有找到相关菜品或档口"
        case .dayTotal:
            return "当日合计\(fmtQty(r.total))斤"
        case .item:
            if r.rows.isEmpty { return "\(r.title)今天没有分配" }
            let head = "\(r.title)，合计\(fmtQty(r.total))斤。"
            let parts = r.rows.prefix(6).map { "\($0.name)\(fmtQty($0.qty))斤" }
            let tail = r.rows.count > 6 ? "，等\(r.rows.count)个档口" : ""
            return head + parts.joined(separator: "，") + tail
        case .stall:
            if r.rows.isEmpty { return "\(r.title)今天没有要货" }
            let head = "\(r.title)，共\(r.rows.count)样，合计\(fmtQty(r.total))斤。"
            let parts = r.rows.prefix(6).map { "\($0.name)\(fmtQty($0.qty))斤" }
            let tail = r.rows.count > 6 ? "，等\(r.rows.count)样菜" : ""
            return head + parts.joined(separator: "，") + tail
        }
    }
}