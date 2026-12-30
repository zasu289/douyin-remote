import SwiftUI
import AVFoundation

struct VoiceListResponse: Codable {
    let male: [String]
    let female: [String]
    let current: CurrentVoiceConfig?
}

struct CurrentVoiceConfig: Codable {
    let speaker_count: Int?
    let voice_mode: String?
    let male_voice: String?
    let female_voice: String?
}

struct LiveProgressResponse: Codable {
    let project_name: String?
    let pct: Int?
    let msg: String?
    let state: String?
}

struct ContentView: View {
    @AppStorage("serverURL") private var serverURL: String = "http://192.168.1.9:8765"
    @AppStorage("speakerCount") private var speakerCount: Int = 1 // 1 = 1 người (Nam), 2 = 2 người (Cặp đôi)
    @AppStorage("selectedMaleVoice") private var selectedMaleVoice: String = "Tự động (Nam chuẩn)"
    @AppStorage("selectedFemaleVoice") private var selectedFemaleVoice: String = "Tự động (Nữ chuẩn)"

    @State private var douyinInput: String = ""
    @State private var projectName: String = ""
    @State private var maleVoices: [String] = ["Tự động (Nam chuẩn)"]
    @State private var femaleVoices: [String] = ["Tự động (Nữ chuẩn)"]

    @State private var isConnected: Bool = false
    @State private var isSubmitting: Bool = false
    @State private var isPreviewingVoice: Bool = false
    @State private var progressPct: Double = 0
    @State private var statusText: String = "Sẵn sàng nhận link Douyin"
    @State private var audioPlayer: AVAudioPlayer?

    let timer = Timer.publish(every: 1.5, on: .main, in: .common).autoconnect()

    var body: some View {
        NavigationView {
            Form {
                // 1. Kết nối Laptop
                Section(header: Text("Kết nối Server Laptop")) {
                    HStack {
                        Circle()
                            .fill(isConnected ? Color.green : Color.red)
                            .frame(width: 10, height: 10)
                        TextField("http://192.168.1.9:8765", text: $serverURL)
                            .keyboardType(.URL)
                            .autocapitalization(.none)
                            .disableAutocorrection(true)
                        Button("Tải giọng") {
                            fetchVoicesFromLaptop()
                        }
                        .buttonStyle(.bordered)
                    }
                }

                // 2. Nhập link Douyin
                Section(header: Text("Link hoặc nội dung chia sẻ Douyin")) {
                    TextEditor(text: $douyinInput)
                        .frame(minHeight: 75)

                    HStack {
                        Button(action: {
                            if let clip = UIPasteboard.general.string {
                                douyinInput = clip
                            }
                        }) {
                            Label("Dán từ Clipboard", systemImage: "doc.on.clipboard")
                        }
                        .buttonStyle(.bordered)

                        Spacer()

                        if !douyinInput.isEmpty {
                            Button("Xóa", role: .destructive) {
                                douyinInput = ""
                            }
                        }
                    }

                    TextField("Tên dự án (tùy chọn, không dấu)", text: $projectName)
                        .autocapitalization(.none)
                }

                // 3. Chọn số người nói (1 người vs 2 người cặp đôi)
                Section(
                    header: Text("Loại video & Phân vai giọng nói"),
                    footer: Text(
                        speakerCount == 1
                        ? "Video 1 người nói (review, chia sẻ): mặc định đọc 100% bằng giọng Nam."
                        : "Video cặp đôi 2 người: tự động tách từng câu của Con trai và Con gái để đọc luân phiên 2 giọng."
                    )
                ) {
                    Picker("Số người trong video", selection: $speakerCount) {
                        Text("1 người (Nam)").tag(1)
                        Text("2 người (Cặp đôi)").tag(2)
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: speakerCount) { _ in
                        syncVoicePrefsToLaptop()
                    }
                }

                // 4. Chọn giọng tương ứng với lựa chọn 1 người hoặc 2 người
                Section(header: Text(speakerCount == 1 ? "Chọn giọng đọc Nam" : "Chọn giọng đọc Cặp đôi (Nam & Nữ)")) {
                    Picker("Giọng Con Trai (Nam)", selection: $selectedMaleVoice) {
                        ForEach(maleVoices, id: \.self) { v in
                            Text(v).tag(v)
                        }
                    }
                    .onChange(of: selectedMaleVoice) { _ in
                        syncVoicePrefsToLaptop()
                    }

                    if speakerCount == 2 {
                        Picker("Giọng Con Gái (Nữ)", selection: $selectedFemaleVoice) {
                            ForEach(femaleVoices, id: \.self) { v in
                                Text(v).tag(v)
                            }
                        }
                        .onChange(of: selectedFemaleVoice) { _ in
                            syncVoicePrefsToLaptop()
                        }
                    }

                    Button(action: previewSelectedVoices) {
                        HStack {
                            Spacer()
                            if isPreviewingVoice {
                                ProgressView()
                                    .padding(.trailing, 6)
                                Text("Đang tạo giọng mẫu...")
                            } else {
                                Image(systemName: "speaker.wave.2.fill")
                                Text(speakerCount == 1 ? "Nghe thử giọng Nam" : "Nghe thử cả 2 giọng Nam & Nữ")
                            }
                            Spacer()
                        }
                    }
                    .disabled(isPreviewingVoice)
                }

                // 5. Nút chạy & Theo dõi tiến trình
                Section(header: Text("Xử lý tự động")) {
                    Button(action: submitDouyinJob) {
                        HStack {
                            Spacer()
                            Image(systemName: "play.fill")
                            Text(isSubmitting ? "Đang gửi lệnh..." : "Tự động dịch & dựng CapCut")
                                .fontWeight(.bold)
                            Spacer()
                        }
                        .padding(.vertical, 6)
                    }
                    .disabled(isSubmitting || douyinInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(statusText)
                                .font(.footnote)
                                .foregroundColor(.secondary)
                            Spacer()
                            Text("\(Int(progressPct))%")
                                .font(.footnote)
                                .fontWeight(.bold)
                        }
                        ProgressView(value: progressPct, total: 100)
                    }
                }
            }
            .navigationTitle("Douyin → CapCut")
            .onAppear {
                fetchVoicesFromLaptop()
            }
            .onReceive(timer) { _ in
                pollLaptopProgress()
            }
        }
    }

    private func cleanBaseURL() -> String {
        var base = serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        if !base.hasPrefix("http://") && !base.hasPrefix("https://") {
            base = "http://" + base
        }
        return base
    }

    private func fetchVoicesFromLaptop() {
        guard let url = URL(string: "\(cleanBaseURL())/voices") else { return }
        URLSession.shared.dataTask(with: url) { data, response, _ in
            let ok = (response as? HTTPURLResponse)?.statusCode == 200
            DispatchQueue.main.async {
                self.isConnected = ok
            }
            guard ok, let data = data,
                  let decoded = try? JSONDecoder().decode(VoiceListResponse.self, from: data) else { return }
            DispatchQueue.main.async {
                if !decoded.male.isEmpty {
                    self.maleVoices = decoded.male
                    if !decoded.male.contains(self.selectedMaleVoice) {
                        self.selectedMaleVoice = decoded.male[0]
                    }
                }
                if !decoded.female.isEmpty {
                    self.femaleVoices = decoded.female
                    if !decoded.female.contains(self.selectedFemaleVoice) {
                        self.selectedFemaleVoice = decoded.female[0]
                    }
                }
            }
        }.resume()
    }

    private func syncVoicePrefsToLaptop() {
        guard let url = URL(string: "\(cleanBaseURL())/preview-voice") else { return }
        // Cập nhật ngầm sang app_config.json bằng cách gọi endpoint nhẹ hoặc kèm khi submit
        let _ = url
    }

    private func previewSelectedVoices() {
        guard let url = URL(string: "\(cleanBaseURL())/preview-voice") else { return }
        isPreviewingVoice = true
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "speaker_count": speakerCount,
            "voice_mode": speakerCount == 2 ? "couple" : "male_only",
            "male_voice": selectedMaleVoice,
            "female_voice": selectedFemaleVoice
        ]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)

        URLSession.shared.dataTask(with: req) { data, _, err in
            DispatchQueue.main.async {
                self.isPreviewingVoice = false
                if let err = err {
                    self.statusText = "Lỗi nghe thử: \(err.localizedDescription)"
                    return
                }
                guard let data = data, !data.isEmpty else { return }
                do {
                    try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
                    try AVAudioSession.sharedInstance().setActive(true)
                    self.audioPlayer = try AVAudioPlayer(data: data)
                    self.audioPlayer?.play()
                    self.statusText = self.speakerCount == 1
                        ? "Đang phát thử giọng Nam..."
                        : "Đang phát thử giọng Nam & Nữ..."
                } catch {
                    self.statusText = "Không phát được âm thanh trên iPhone."
                }
            }
        }.resume()
    }

    private func submitDouyinJob() {
        let raw = douyinInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }
        isSubmitting = true
        statusText = "Đang gửi video lên Laptop..."

        let payload: [String: Any] = [
            "url": raw,
            "share_text": raw,
            "text": raw,
            "project_name": projectName.trimmingCharacters(in: .whitespacesAndNewlines),
            "speaker_count": speakerCount,
            "voice_mode": speakerCount == 2 ? "couple" : "male_only",
            "male_voice": selectedMaleVoice,
            "female_voice": selectedFemaleVoice
        ]

        sendToEndpoint(path: "/run", payload: payload) { success in
            if !success {
                sendToEndpoint(path: "/process", payload: payload) { _ in }
            }
        }
    }

    private func sendToEndpoint(path: String, payload: [String: Any], completion: @escaping (Bool) -> Void) {
        guard let url = URL(string: "\(cleanBaseURL())\(path)") else {
            isSubmitting = false
            completion(false)
            return
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: payload)

        URLSession.shared.dataTask(with: req) { _, response, err in
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            DispatchQueue.main.async {
                if err == nil && (200...299).contains(code) {
                    self.isSubmitting = false
                    self.isConnected = true
                    self.statusText = "Laptop đã nhận lệnh, đang xử lý..."
                    completion(true)
                } else {
                    if path == "/process" {
                        self.isSubmitting = false
                        self.statusText = "Không gửi được tới server (\(code))."
                    }
                    completion(false)
                }
            }
        }.resume()
    }

    private func pollLaptopProgress() {
        guard let url = URL(string: "\(cleanBaseURL())/live-progress") else { return }
        URLSession.shared.dataTask(with: url) { data, response, _ in
            let ok = (response as? HTTPURLResponse)?.statusCode == 200
            DispatchQueue.main.async {
                self.isConnected = ok
            }
            guard ok, let data = data,
                  let prog = try? JSONDecoder().decode(LiveProgressResponse.self, from: data) else { return }
            DispatchQueue.main.async {
                if let p = prog.pct {
                    self.progressPct = Double(p)
                }
                if let m = prog.msg, !m.isEmpty {
                    let prefix = (prog.project_name?.isEmpty == false) ? "[\(prog.project_name!)] " : ""
                    self.statusText = prefix + m
                }
            }
        }.resume()
    }
}
