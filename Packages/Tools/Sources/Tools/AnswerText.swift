import DesignSystem
import SwiftUI

/// The parts of an answer that look different.
enum AnswerBlock: Equatable {
    case text(String), item(mark: String, text: String, depth: Int), code(String)

    static func read(_ answer: String) -> [AnswerBlock] {
        var blocks: [AnswerBlock] = [], paragraph: [String] = [], code: [String]?
        func close() {
            if !paragraph.isEmpty { blocks.append(.text(paragraph.joined(separator: "\n"))) }
            paragraph = []
        }
        for line in answer.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) {
            let bare = line.trimmingCharacters(in: .whitespaces)
            if bare.hasPrefix("```") {
                if let lines = code { blocks.append(.code(lines.joined(separator: "\n"))) } else { close() }
                code = code == nil ? [] : nil
            } else if code != nil { code?.append(line) } else if bare.isEmpty { close() } else if let item = bare.wholeMatch(of: /([-*•]|\d{1,3}[.)])\s+(.+)/) {
                close()
                let mark = String(item.1)
                blocks.append(.item(mark: mark.first?.isNumber == true ? mark : "•", text: String(item.2), depth: min(line.prefix { $0 == " " }.count / 2, 3)))
            } else if let heading = bare.wholeMatch(of: /#{1,6}\s+(.+)/) {
                close()
                blocks.append(.text("**\(heading.1.replacing("**", with: ""))**"))
            } else { paragraph.append(bare) }
        }
        // The end of a code block may still be on its way.
        if let code { blocks.append(.code(code.joined(separator: "\n"))) }
        close()
        return blocks
    }

    /// Bold, italic, code and links inside a line. Anything that cannot be read stays as it is.
    static func styled(_ text: String) -> AttributedString {
        var styled = (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace, failurePolicy: .returnPartiallyParsedIfPossible))) ?? AttributedString(text)
        for run in styled.runs where run.link != nil {
            // An answer can hold what a web page wrote. Only web addresses may be opened from it.
            if let link = run.link, ["http", "https"].contains(link.scheme?.lowercased()) { styled[run.range].foregroundColor = Tone.blue.color } else { styled[run.range].link = nil }
        }
        return styled
    }
}

struct AnswerText: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(AnswerBlock.read(text).enumerated()), id: \.offset) { _, block in
                switch block {
                case .text(let text): Text(AnswerBlock.styled(text))
                case .item(let mark, let text, let depth):
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(mark).ink(0.6).monospacedDigit()
                        Text(AnswerBlock.styled(text))
                    }
                    .padding(.leading, CGFloat(depth) * 12)
                case .code(let code):
                    Text(code).font(.system(size: 11.5, design: .monospaced))
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Palette.text.color.opacity(0.08), in: .rect(cornerRadius: 9, style: .continuous))
                }
            }
        }
        .font(.system(size: 13))
        .lineSpacing(2)
        .fixedSize(horizontal: false, vertical: true)
        .textSelection(.enabled)
    }
}
