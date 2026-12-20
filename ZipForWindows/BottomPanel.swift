import SwiftUI

/// 아래 패널: 대기 · 작업 중 · 완료 · 오류 · 취소. 높이는 ContentView 의 가운데 나눔선으로 조절한다.
struct BottomPanel: View {
    @ObservedObject var zip: ZipViewModel
    @ObservedObject var target: TargetListModel
    @Binding var collapsed: Bool

    var body: some View {
        VStack(spacing: 0) {
            header
            if !collapsed {
                Divider()
                Group {
                    switch zip.state {
                    case .idle: IdlePanel(zip: zip)
                    case .working(let p): WorkingPanel(zip: zip, progress: p)
                    case .finished(let r): FinishedPanel(zip: zip, report: r)
                    case .failed(let f): FailedPanel(zip: zip, target: target, failure: f)
                    case .cancelled: CancelledPanel(zip: zip)
                    }
                }
                // 상태마다 뷰가 정확히 하나만 그려진다(전환 애니메이션 없이 바로 바뀜 — 옛 상태의 진행 요소가 남지 않게)
                .id(zip.phase)
                .transaction { $0.animation = nil }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(12)
                .clipped()
            }
        }
        .background(Theme.panel)
        .clipped()
    }

    private var statusText: String {
        switch zip.state {
        case .idle: return "대기"
        case .working: return "압축 중"
        case .finished: return "완료"
        case .failed: return "오류"
        case .cancelled: return "취소함"
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text("진행·결과").font(.caption.weight(.semibold)).foregroundStyle(Theme.concrete.opacity(0.8))
            Text(statusText).font(.caption).foregroundStyle(Theme.concrete.opacity(0.5))
            Spacer()
            Button { collapsed.toggle() } label: {
                Image(systemName: collapsed ? "chevron.up" : "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .frame(width: 22, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.concrete.opacity(0.7))
            .help(collapsed ? "패널 펼치기" : "패널 접기")
            .accessibilityLabel(collapsed ? "아래 패널 펼치기" : "아래 패널 접기")
        }
        .padding(.horizontal, 12)
        .frame(height: 26)
    }
}

private struct IdlePanel: View {
    @ObservedObject var zip: ZipViewModel

    var body: some View {
        // 요약 한 줄
        HStack(spacing: 8) {
            if let r = zip.lastReport {
                Image(systemName: "checkmark.circle").foregroundStyle(Theme.orange)
                Text("바로 전: \(r.zipURL.lastPathComponent) · 파일 \(r.fileCount)개 · zip \(Format.size(r.zipFileSize))")
                    .font(.callout)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(Theme.concrete.opacity(0.8))
                Button("Finder 에서 보기") { zip.reveal(r.zipURL) }
                    .buttonStyle(.plain)
                    .font(.callout)
                    .foregroundStyle(Theme.orangeLight)
            } else {
                Text("압축 대상을 고르고 압축을 누르세요")
                    .foregroundStyle(Theme.concrete.opacity(0.8))
            }
            Spacer(minLength: 0)
        }
        .frame(maxHeight: .infinity, alignment: .center)
    }
}

private struct WorkingPanel: View {
    @ObservedObject var zip: ZipViewModel
    let progress: ZipProgress

    private var remainingText: String {
        let elapsed = Date().timeIntervalSince(zip.startedAt)
        let f = progress.fraction
        // 처음 1초, 진행이 거의 없을 때, 읽은 양이 전체에 이른 뒤(파일이 커져 합계가 틀어졌을 때)는 추정하지 않는다
        guard elapsed >= 1, f > 0.02, progress.bytesDone < progress.bytesTotal || progress.bytesTotal == 0 else {
            return "남은 시간 계산 중…"
        }
        let secs = Int((elapsed * (1 - f) / f).rounded())
        if secs < 1 { return "곧 끝납니다" }
        if secs < 60 { return "남은 시간 약 \(secs)초" }
        return "남은 시간 약 \(secs / 60)분 \(secs % 60)초"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(progress.current.isEmpty ? "마무리하는 중…" : progress.current)
                    .font(.callout)
                    .foregroundStyle(Theme.concrete.opacity(0.85))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(progress.current)
                Spacer(minLength: 12)
                Text("\(Int(progress.fraction * 100))%")
                    .font(.callout.monospacedDigit().weight(.semibold))
                    .foregroundStyle(Theme.concrete)
            }
            ProgressView(value: progress.fraction)
                .tint(Theme.orange)
                .accessibilityLabel("압축 진행")
                .accessibilityValue("\(Int(progress.fraction * 100))퍼센트")
            HStack {
                Text(remainingText)
                    .font(.caption)
                    .foregroundStyle(Theme.concrete.opacity(0.65))
                Text(progress.bytesTotal > 0
                     ? "\(Format.size(progress.bytesDone)) / \(Format.size(progress.bytesTotal))"
                     : "\(progress.done) / \(progress.total)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(Theme.concrete.opacity(0.5))
                Spacer()
                if let notice = zip.busyNotice {
                    Text(notice).font(.caption).foregroundStyle(Theme.orangeLight)
                }
                Button("취소") { zip.cancel() }
                    .buttonStyle(OutlineButtonStyle())
                    .keyboardShortcut(".", modifiers: .command)
                    .accessibilityLabel("압축 취소")
            }
            Spacer(minLength: 0)
        }
    }
}

private struct FinishedPanel: View {
    @ObservedObject var zip: ZipViewModel
    let report: ZipReport

    private var savedText: String {
        guard report.originalSize > 0 else { return "압축률 --" }
        let saved = 1 - Double(report.zipFileSize) / Double(report.originalSize)
        return saved >= 0 ? "압축률 \(Int((saved * 100).rounded()))% 줄어듦" : "압축률 --(원본보다 큼)"
    }

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle")
                        .font(.system(size: 24))
                        .foregroundStyle(Theme.orange)
                        .accessibilityHidden(true)
                    Text("\(report.zipURL.lastPathComponent) 을 만들었습니다")
                        .font(.headline)
                        .foregroundStyle(Theme.concrete)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Text(report.zipURL.deletingLastPathComponent().path)
                    .font(.caption)
                    .foregroundStyle(Theme.concrete.opacity(0.6))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(report.zipURL.path)
                HStack(spacing: 8) {
                    Button("Finder 에서 보기") { zip.reveal(report.zipURL) }
                        .buttonStyle(FilledButtonStyle())
                        .keyboardShortcut("r", modifiers: .command)   // Return 은 목록의 열기와 겹치지 않게 쓰지 않는다
                        .help("Finder 에서 보기 (⌘R)")
                        .accessibilityLabel("Finder 에서 만든 zip 보기")
                    Button("zip 열어 보기") { zip.quickLook(report.zipURL) }
                        .buttonStyle(OutlineButtonStyle())
                        .accessibilityLabel("Quick Look 으로 zip 내용 보기")
                }
                Spacer(minLength: 0)
            }
            .frame(width: 250, alignment: .leading)

            VStack(spacing: 8) {
                Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                    GridRow {
                        StatCard(value: "\(report.fileCount)", label: "파일", sub: nil, compact: true)
                        StatCard(value: "\(report.folderCount)", label: "폴더", sub: nil, compact: true)
                    }
                    GridRow {
                        StatCard(value: Format.size(report.originalSize), label: "원래 크기", sub: nil, compact: true)
                        StatCard(value: Format.size(report.zipFileSize), label: "zip 크기", sub: nil, compact: true)
                    }
                }
                Text(savedText)
                    .font(.caption)
                    .foregroundStyle(Theme.concrete.opacity(0.65))
                Spacer(minLength: 0)
            }
            .frame(width: 210)

            ResultLists(report: report)
                .frame(maxWidth: .infinity)
        }
    }
}

private struct FailedPanel: View {
    @ObservedObject var zip: ZipViewModel
    @ObservedObject var target: TargetListModel
    let failure: ZipViewModel.ZipFailure
    /// 문구의 실제 높이(스크롤 영역이 이보다 커지지 않게 한다).
    @State private var messageHeight: CGFloat = 0

    private var messageText: some View {
        Text(failure.message)
            .foregroundStyle(Theme.concrete)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var buttons: some View {
        HStack(spacing: 8) {
            if failure.saveFolder != nil {
                Button("저장 위치 바꾸기") {
                    // 고르면 오류 화면을 닫는다(자동으로 다시 압축하지 않는다). 취소하면 오류 화면 유지.
                    if target.chooseCustomDirectory() { zip.reset() }
                }
                .buttonStyle(FilledButtonStyle())
                .accessibilityLabel("저장 위치 바꾸기")
                Button("확인") { zip.reset() }
                    .buttonStyle(OutlineButtonStyle())
                    .accessibilityLabel("오류 닫기")
            } else {
                Button("확인") { zip.reset() }
                    .buttonStyle(OutlineButtonStyle())
                    .accessibilityLabel("오류 닫기")
            }
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 22))
                .foregroundStyle(Theme.live)
                .accessibilityLabel("오류")
            // 문구는 제 높이만큼만 차지하고 버튼이 바로 아래에 온다. 패널이 낮아 안 들어갈 때만 문구가 스크롤되고 버튼은 남는다.
            VStack(alignment: .leading, spacing: 10) {
                ScrollView {
                    messageText
                        .fixedSize(horizontal: false, vertical: true)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { messageHeight = $0 }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: messageHeight)
                buttons
            }
        }
    }
}

private struct CancelledPanel: View {
    @ObservedObject var zip: ZipViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("취소했습니다.").foregroundStyle(Theme.steel)
            Button("확인") { zip.reset() }
                .buttonStyle(OutlineButtonStyle())
                .accessibilityLabel("취소 안내 닫기")
            Spacer(minLength: 0)
        }
    }
}
