import SwiftUI

/// 숫자 카드(raised, 모서리 8). 같은 폭·같은 높이로 맞춰 데이터 양에 레이아웃이 튀지 않게 한다.
struct StatCard: View {
    let value: String
    let label: String
    let sub: String?
    /// 보조 줄 자리를 아예 두지 않는다(낮은 아래 패널용).
    var compact = false

    var body: some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.title3.weight(.semibold).monospacedDigit())
                .foregroundStyle(Theme.concrete)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label)
                .font(.caption)
                .foregroundStyle(Theme.concrete.opacity(0.65))
            if !compact {
                Text(sub ?? " ")
                    .font(.caption2)
                    .foregroundStyle(Theme.concrete.opacity(0.5))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 8).fill(Theme.raised))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label) \(value)\(sub.map { ", " + $0 } ?? "")")
    }
}

/// 개수 알약. 강조형은 오렌지 18 % 바탕에 밝은 오렌지 글자.
struct CountPill: View {
    let count: Int
    let highlight: Bool

    var body: some View {
        Text("\(count)")
            .font(.caption.weight(.semibold).monospacedDigit())
            .foregroundStyle(highlight ? Theme.orangeLight : Theme.concrete.opacity(0.8))
            .padding(.horizontal, 9)
            .padding(.vertical, 2)
            .background(Capsule().fill(highlight ? Theme.orange.opacity(0.18) : Theme.raised))
    }
}

struct RenameRow: View {
    let rename: ZipRename

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(rename.original)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "arrow.right")
                    .foregroundStyle(Theme.orange)
                    .accessibilityLabel("to")
                Text(rename.renamed)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(.callout)
            .foregroundStyle(Theme.concrete)
            Text(rename.reason)
                .font(.caption)
                .foregroundStyle(Theme.steel)
                .lineLimit(2)
        }
        .help("\(rename.original) → \(rename.renamed)\n\(rename.reason)")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(rename.original) renamed to \(rename.renamed). Reason: \(rename.reason)")
    }
}

struct DetailRow: View {
    let title: String
    let detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.callout)
                .foregroundStyle(Theme.concrete)
                .lineLimit(1)
                .truncationMode(.middle)
            if let detail {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(Theme.steel)
                    .lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(detail.map { "\(title)\n\($0)" } ?? title)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(detail.map { "\(title). \($0)" } ?? title)
    }
}

/// 완료 결과의 세 목록(바뀐 이름 | 건너뜀 | 경고). 항목이 0개인 칸도 눈에 띄지 않게 둔다.
struct ResultLists: View {
    let report: ZipReport
    @State private var tab = Tab.renamed

    enum Tab: String, CaseIterable, Identifiable {
        case renamed, skipped, warnings
        var id: String { rawValue }
    }

    private func title(_ t: Tab) -> String {
        switch t {
        case .renamed: return String(localized: "Renamed \(report.renamed.count)")
        case .skipped: return String(localized: "Skipped \(report.skipped.count)")
        case .warnings: return String(localized: "Warnings \(report.warnings.count)")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if report.nfcNormalizedCount > 0 {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "info.circle")
                        .foregroundStyle(Theme.orangeLight)
                        .accessibilityHidden(true)
                    Text("Normalized \(report.nfcNormalizedCount) name(s) to NFC for Windows (e.g. Korean)")
                        .font(.callout)
                        .foregroundStyle(Theme.concrete.opacity(0.85))
                }
                .accessibilityElement(children: .combine)
            }
            Picker("List", selection: $tab) {
                ForEach(Tab.allCases) { Text(title($0)).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityLabel("Choose result list")

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    switch tab {
                    case .renamed:
                        if report.renamed.isEmpty { emptyNote(String(localized: "No renamed items")) }
                        ForEach(Array(report.renamed.enumerated()), id: \.offset) { _, r in RenameRow(rename: r) }
                    case .skipped:
                        if report.skipped.isEmpty { emptyNote(String(localized: "No skipped items")) }
                        ForEach(Array(report.skipped.enumerated()), id: \.offset) { _, s in
                            DetailRow(title: s.path, detail: s.reason)
                        }
                    case .warnings:
                        if report.warnings.isEmpty { emptyNote(String(localized: "No warnings")) }
                        ForEach(Array(report.warnings.enumerated()), id: \.offset) { _, w in
                            DetailRow(title: w, detail: nil)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .onAppear {
            if report.renamed.isEmpty {
                tab = !report.skipped.isEmpty ? .skipped : (!report.warnings.isEmpty ? .warnings : .renamed)
            }
        }
    }

    private func emptyNote(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(Theme.concrete.opacity(0.5))
    }
}
