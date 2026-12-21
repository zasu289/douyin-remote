import SwiftUI
import UIKit
import AVKit
import AVFoundation
import UserNotifications

struct OptionItem: Codable, Identifiable, Hashable {
    var id: String { "\(label)_\(value)" }
    let label: String
    let value: String
}

struct ServerOptions: Codable {
    let voices: [OptionItem]
    let fonts: [OptionItem]
}

struct JobItem: Codable, Identifiable {
    var id: String { "\(name)_\(time)" }
    let name: String
    let url: String
    let status: String
    let progress: Int?
    let step: String?
    let has_preview: Bool?
    let time: String
}

final class NotificationHelper: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationHelper()

    func requestPermission() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    func notify(title: String, body: String, isSuccess: Bool) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default

        let req = UNNotificationRequest(
            identifier: UUID().uuidString,
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(req)

        DispatchQueue.main.async {
            let generator = UINotificationFeedbackGenerator()
            generator.notificationOccurred(isSuccess ? .success : .error)
        }
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound, .list])
    }
}

final class VoicePreviewPlayer: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published var isLoading = false
    @Published var isPlaying = false
    @Published var errorText = ""

    private var player: AVAudioPlayer?

    func togglePreview(baseURL: String, voice: String) {
        if isPlaying {
            stop()
            return
        }

        let encoded = voice.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        guard let url = URL(string: "\(baseURL)/api/voice-preview?voice=\(encoded)") else {
            errorText = "URL nghe thử không hợp lệ."
            return
        }

        isLoading = true
        errorText = ""

        Task {
            var req = URLRequest(url: url)
            req.timeoutInterval = 45
            do {
                let (data, resp) = try await URLSession.shared.data(for: req)
                guard let http = resp as? HTTPURLResponse, http.statusCode == 200 else {
                    await MainActor.run {
                        self.isLoading = false
                        self.errorText = "Không tải được mẫu giọng."
                    }
                    return
                }
                try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
                try? AVAudioSession.sharedInstance().setActive(true)

                let audioPlayer = try AVAudioPlayer(data: data)
                audioPlayer.delegate = self
                audioPlayer.prepareToPlay()
                audioPlayer.play()

                await MainActor.run {
                    self.player = audioPlayer
                    self.isLoading = false
                    self.isPlaying = true
                }
            } catch {
                await MainActor.run {
                    self.isLoading = false
                    self.errorText = "Lỗi nghe thử: \(error.localizedDescription)"
                }
            }
        }
    }

    func stop() {
        player?.stop()
        player = nil
        isPlaying = false
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        DispatchQueue.main.async {
            self.isPlaying = false
        }
    }
}

struct PreviewVideoSheet: View {
    let projectName: String
    let videoURL: URL
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer?

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                if let player {
                    VideoPlayer(player: player)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                        .padding(.horizontal)
                } else {
                    ProgressView("Đang tải video...")
                }

                ShareLink(item: videoURL) {
                    Label("Lưu hoặc Chia sẻ Video", systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .padding(.horizontal)
            }
            .padding(.vertical)
            .navigationTitle(projectName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Đóng") {
                        player?.pause()
                        dismiss()
                    }
                }
            }
            .onAppear {
                let avPlayer = AVPlayer(url: videoURL)
                self.player = avPlayer
                avPlayer.play()
            }
            .onDisappear {
                player?.pause()
            }
        }
    }
}

struct ContentView: View {
    @AppStorage("laptopIP") private var laptopIP: String = "192.168.1.9"
    @AppStorage("laptopPort") private var laptopPort: String = "8765"
    @AppStorage("selectedVoice") private var selectedVoice: String = ""
    @AppStorage("selectedFont") private var selectedFont: String = "PTSans"
    @AppStorage("fontSize") private var fontSize: Double = 9.0

    @StateObject private var voicePlayer = VoicePreviewPlayer()

    @State private var douyinLink: String = ""
    @State private var projectName: String = ""
    @State private var voices: [OptionItem] = [OptionItem(label: "Mặc định hệ thống", value: "")]
    @State private var fonts: [OptionItem] = [OptionItem(label: "PTSans (Chuẩn kênh)", value: "PTSans")]
    @State private var jobs: [JobItem] = []
    @State private var feedbackMessage: String = ""
    @State private var isSending: Bool = false
    @State private var isConnected: Bool = false
    @State private var previewProject: String? = nil
    @State private var notifiedJobIDs: Set<String> = []
    @State private var hasSeededInitialJobs: Bool = false

    private var baseURL: String {
        let ip = laptopIP.trimmingCharacters(in: .whitespacesAndNewlines)
        let port = laptopPort.trimmingCharacters(in: .whitespacesAndNewlines)
        return "http://\(ip):\(port)"
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Kết nối Laptop (Wi-Fi LAN)") {
                    HStack {
                        Text("IP Laptop")
                        Spacer()
                        TextField("192.168.1.x", text: $laptopIP)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("Cổng (Port)")
                        Spacer()
                        TextField("8765", text: $laptopPort)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        Circle()
                            .fill(isConnected ? Color.green : Color.red)
                            .frame(width: 10, height: 10)
                        Text(isConnected ? "Đã kết nối server.py" : "Chưa thấy server trên laptop")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Kiểm tra & Tải cấu hình") {
                            Task {
                                await fetchOptions()
                                await fetchJobs()
                            }
                        }
                        .font(.footnote)
                    }
                }

                Section("Tùy chỉnh Giọng đọc & Phụ đề") {
                    Picker("Giọng đọc VieNeu-TTS", selection: $selectedVoice) {
                        ForEach(voices) { item in
                            Text(item.label).tag(item.value)
                        }
                    }

                    HStack {
                        Button {
                            voicePlayer.togglePreview(baseURL: baseURL, voice: selectedVoice)
                        } label: {
                            HStack(spacing: 6) {
                                if voicePlayer.isLoading {
                                    ProgressView()
                                } else {
                                    Image(systemName: voicePlayer.isPlaying ? "stop.circle.fill" : "waveform")
                                }
                                Text(
                                    voicePlayer.isLoading ? "Đang tạo mẫu..." :
                                    (voicePlayer.isPlaying ? "Dừng nghe thử" : "Nghe thử giọng này")
                                )
                            }
                        }
                        .buttonStyle(.bordered)
                        .disabled(!isConnected || voicePlayer.isLoading)

                        Spacer()
                    }

                    if !voicePlayer.errorText.isEmpty {
                        Text(voicePlayer.errorText)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }

                    Picker("Font chữ CapCut", selection: $selectedFont) {
                        ForEach(fonts) { item in
                            Text(item.label).tag(item.value)
                        }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Cỡ chữ phụ đề")
                            Spacer()
                            Text("\(Int(fontSize))")
                                .fontWeight(.semibold)
                                .foregroundStyle(.blue)
                        }
                        Slider(value: $fontSize, in: 5...16, step: 1)
                    }
                }

                Section("Gửi video Douyin sang CapCut") {
                    TextField("Dán link hoặc nội dung chia sẻ Douyin...", text: $douyinLink, axis: .vertical)
                        .lineLimit(3...5)

                    HStack {
                        Button {
                            if let clip = UIPasteboard.general.string {
                                douyinLink = clip
                            }
                        } label: {
                            Label("Dán từ bộ nhớ tạm", systemImage: "doc.on.clipboard")
                        }
                        .buttonStyle(.bordered)

                        if !douyinLink.isEmpty {
                            Button("Xóa") {
                                douyinLink = ""
                            }
                            .buttonStyle(.bordered)
                            .tint(.red)
                        }
                    }

                    TextField("Tên dự án CapCut (không dấu, tùy chọn)", text: $projectName)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    Button {
                        Task { await sendJob() }
                    } label: {
                        HStack {
                            Spacer()
                            if isSending {
                                ProgressView().padding(.trailing, 6)
                            }
                            Text(isSending ? "Đang gửi..." : "Gửi sang Laptop làm video")
                                .fontWeight(.semibold)
                            Spacer()
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(douyinLink.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSending)

                    if !feedbackMessage.isEmpty {
                        Text(feedbackMessage)
                            .font(.footnote)
                            .foregroundStyle(.blue)
                    }
                }

                Section("Tiến độ & Kết quả trên Laptop") {
                    if jobs.isEmpty {
                        Text("Chưa có video nào được gửi.")
                            .foregroundStyle(.secondary)
                            .font(.subheadline)
                    } else {
                        ForEach(jobs.reversed()) { job in
                            let pct = min(100, max(0, job.progress ?? (job.status == "Hoàn tất" ? 100 : 0)))
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text(job.name)
                                        .font(.headline)
                                    Spacer()
                                    Text("\(pct)%")
                                        .font(.caption)
                                        .fontWeight(.bold)
                                        .foregroundStyle(statusColor(job.status))
                                    Text(job.status == "Hoàn tất" ? "Hoàn tất" : (job.status.hasPrefix("Lỗi") ? "Lỗi" : "Đang chạy"))
                                        .font(.caption)
                                        .fontWeight(.semibold)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(statusColor(job.status).opacity(0.2))
                                        .foregroundStyle(statusColor(job.status))
                                        .clipShape(Capsule())
                                }

                                ProgressView(value: Double(pct), total: 100)
                                    .tint(statusColor(job.status))

                                Text(job.step ?? job.status)
                                    .font(.caption)
                                    .foregroundStyle(job.status.hasPrefix("Lỗi") ? .red : .secondary)
                                    .lineLimit(2)

                                HStack {
                                    Text("Gửi lúc: \(job.time)")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    if job.status == "Hoàn tất" {
                                        Button {
                                            previewProject = job.name
                                        } label: {
                                            Label("Xem video", systemImage: "play.circle.fill")
                                                .font(.caption)
                                        }
                                        .buttonStyle(.borderedProminent)
                                        .controlSize(.small)
                                    }
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
            }
            .navigationTitle("Douyin → CapCut")
            .sheet(item: Binding(
                get: { previewProject.map { OptionItem(label: $0, value: $0) } },
                set: { previewProject = $0?.value }
            )) { item in
                if let url = URL(string: "\(baseURL)/api/preview/\(item.value)") {
                    PreviewVideoSheet(projectName: item.value, videoURL: url)
                }
            }
            .onAppear {
                NotificationHelper.shared.requestPermission()
            }
            .task {
                await fetchOptions()
                while !Task.isCancelled {
                    await fetchJobs()
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                }
            }
            .onDisappear {
                voicePlayer.stop()
            }
        }
    }

    private func statusColor(_ status: String) -> Color {
        if status == "Hoàn tất" { return .green }
        if status.hasPrefix("Lỗi") { return .red }
        if status.hasPrefix("Đang xử") { return .orange }
        return .blue
    }

    private func fetchOptions() async {
        guard let endpoint = URL(string: "\(baseURL)/api/options") else { return }
        var req = URLRequest(url: endpoint)
        req.timeoutInterval = 5
        if let (data, resp) = try? await URLSession.shared.data(for: req),
           let http = resp as? HTTPURLResponse, http.statusCode == 200,
           let decoded = try? JSONDecoder().decode(ServerOptions.self, from: data) {
            if !decoded.voices.isEmpty { voices = decoded.voices }
            if !decoded.fonts.isEmpty { fonts = decoded.fonts }
        }
    }

    private func sendJob() async {
        guard let endpoint = URL(string: "\(baseURL)/api/add") else {
            feedbackMessage = "Địa chỉ IP không hợp lệ."
            return
        }
        isSending = true
        defer { isSending = false }

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 8

        let payload: [String: Any] = [
            "url": douyinLink.trimmingCharacters(in: .whitespacesAndNewlines),
            "name": projectName.trimmingCharacters(in: .whitespacesAndNewlines),
            "voice": selectedVoice,
            "font": selectedFont,
            "font_size": fontSize
        ]

        do {
            request.httpBody = try JSONSerialization.data(withJSONObject: payload)
            let (_, response) = try await URLSession.shared.data(for: request)
            if let httpRes = response as? HTTPURLResponse, httpRes.statusCode == 200 {
                feedbackMessage = "Đã đẩy vào hàng đợi trên laptop!"
                douyinLink = ""
                projectName = ""
                await fetchJobs()
            } else {
                feedbackMessage = "Laptop từ chối yêu cầu. Kiểm tra lại server.py."
            }
        } catch {
            feedbackMessage = "Không kết nối được laptop (\(error.localizedDescription))."
        }
    }

    private func fetchJobs() async {
        guard let endpoint = URL(string: "\(baseURL)/api/jobs") else {
            isConnected = false
            return
        }
        var request = URLRequest(url: endpoint)
        request.timeoutInterval = 4

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            if let httpRes = response as? HTTPURLResponse, httpRes.statusCode == 200 {
                let decoded = try JSONDecoder().decode([JobItem].self, from: data)
                jobs = decoded
                isConnected = true
                handleNotifications(for: decoded)
            } else {
                isConnected = false
            }
        } catch {
            isConnected = false
        }
    }

    private func handleNotifications(for list: [JobItem]) {
        if !hasSeededInitialJobs {
            for item in list where item.status == "Hoàn tất" || item.status.hasPrefix("Lỗi") {
                notifiedJobIDs.insert(item.id)
            }
            hasSeededInitialJobs = true
            return
        }

        for item in list where !notifiedJobIDs.contains(item.id) {
            if item.status == "Hoàn tất" {
                notifiedJobIDs.insert(item.id)
                NotificationHelper.shared.notify(
                    title: "Hoàn tất video: \(item.name)",
                    body: "Dự án CapCut 60fps và video 1080p đã sẵn sàng để xem!",
                    isSuccess: true
                )
            } else if item.status.hasPrefix("Lỗi") {
                notifiedJobIDs.insert(item.id)
                NotificationHelper.shared.notify(
                    title: "Lỗi xử lý: \(item.name)",
                    body: item.status,
                    isSuccess: false
                )
            }
        }
    }
}
