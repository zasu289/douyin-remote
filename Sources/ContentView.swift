import SwiftUI
import UIKit

struct JobItem: Codable, Identifiable {
    var id: String { "\(name)_\(time)" }
    let name: String
    let url: String
    let status: String
    let time: String

    enum CodingKeys: String, CodingKey {
        case name, url, status, time
    }
}

struct ContentView: View {
    @AppStorage("laptopIP") private var laptopIP: String = "192.168.1.10"
    @AppStorage("laptopPort") private var laptopPort: String = "8765"

    @State private var douyinLink: String = ""
    @State private var projectName: String = ""
    @State private var jobs: [JobItem] = []
    @State private var feedbackMessage: String = ""
    @State private var isSending: Bool = false
    @State private var isConnected: Bool = false

    private var baseURL: String {
        let cleanIP = laptopIP.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanPort = laptopPort.trimmingCharacters(in: .whitespacesAndNewlines)
        return "http://\(cleanIP):\(cleanPort)"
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
                        Button("Kiểm tra") {
                            Task { await fetchJobs() }
                        }
                        .font(.footnote)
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
                                ProgressView()
                                    .padding(.trailing, 6)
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

                Section("Hàng đợi xử lý trên Laptop") {
                    if jobs.isEmpty {
                        Text("Chưa có video nào được gửi.")
                            .foregroundStyle(.secondary)
                            .font(.subheadline)
                    } else {
                        ForEach(jobs.reversed()) { job in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(job.name)
                                        .font(.headline)
                                    Spacer()
                                    Text(job.status)
                                        .font(.caption)
                                        .fontWeight(.semibold)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(statusColor(job.status).opacity(0.2))
                                        .foregroundStyle(statusColor(job.status))
                                        .clipShape(Capsule())
                                }
                                Text("Gửi lúc: \(job.time)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }
            }
            .navigationTitle("Douyin → CapCut")
            .task {
                while !Task.isCancelled {
                    await fetchJobs()
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                }
            }
        }
    }

    private func statusColor(_ status: String) -> Color {
        if status == "Hoàn tất" { return .green }
        if status.hasPrefix("Đang xử") { return .orange }
        if status.hasPrefix("Lỗi") { return .red }
        return .blue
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

        let payload: [String: String] = [
            "url": douyinLink.trimmingCharacters(in: .whitespacesAndNewlines),
            "name": projectName.trimmingCharacters(in: .whitespacesAndNewlines)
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
            } else {
                isConnected = false
            }
        } catch {
            isConnected = false
        }
    }
}
