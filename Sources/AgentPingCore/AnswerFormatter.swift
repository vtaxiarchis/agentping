import Foundation
import NaturalLanguage

public enum AnswerStyle: String, CaseIterable {
    case firstLine = "First line"
    case summary = "Summary"
}

/// Formats an agent's answer text for the notification banner.
public enum AnswerFormatter {
    public static func format(_ text: String, style: AnswerStyle) -> String {
        switch style {
        case .firstLine: return TranscriptExtractor.firstLine(of: text)
        case .summary: return summarize(text)
        }
    }

    /// Extractive summary using Apple's on-device sentence embeddings.
    /// Falls back to the first sentences when the model isn't available.
    public static func summarize(_ text: String) -> String {
        let sentences = sentences(in: text)
        guard sentences.count > 1 else { return TranscriptExtractor.firstLine(of: text) }

        if let summary = extractive(sentences) { return summary }

        let preview = sentences.prefix(2).joined(separator: " ")
        return truncate(preview, max: 280)
    }

    private static func extractive(_ sentences: [String]) -> String? {
        guard let embedding = NLEmbedding.sentenceEmbedding(for: .english) else { return nil }

        let vectors = sentences.compactMap { embedding.vector(for: $0) }
        guard vectors.count == sentences.count, !vectors.isEmpty else { return nil }

        let dimension = vectors[0].count
        var centroid = [Double](repeating: 0, count: dimension)
        for vector in vectors {
            for i in 0..<dimension { centroid[i] += vector[i] }
        }
        for i in 0..<dimension { centroid[i] /= Double(vectors.count) }

        let ranked = vectors.enumerated()
            .map { (index: $0.offset, score: cosine($0.element, centroid)) }
            .sorted { $0.score > $1.score }

        let selected = Set(ranked.prefix(2).map { $0.index })
        let chosen = sentences.enumerated()
            .filter { selected.contains($0.offset) }
            .map { $0.element }
            .joined(separator: " ")

        let trimmed = chosen.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : truncate(trimmed, max: 280)
    }

    private static func sentences(in text: String) -> [String] {
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = text
        var result: [String] = []
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            let sentence = text[range].trimmingCharacters(in: .whitespacesAndNewlines)
            if !sentence.isEmpty { result.append(sentence) }
            return true
        }
        return result
    }

    private static func cosine(_ a: [Double], _ b: [Double]) -> Double {
        let count = min(a.count, b.count)
        guard count > 0 else { return 0 }
        var dot = 0.0
        var normA = 0.0
        var normB = 0.0
        for i in 0..<count {
            dot += a[i] * b[i]
            normA += a[i] * a[i]
            normB += b[i] * b[i]
        }
        let denominator = sqrt(normA) * sqrt(normB)
        return denominator == 0 ? 0 : dot / denominator
    }

    private static func truncate(_ text: String, max: Int) -> String {
        if text.count <= max { return text }
        return String(text.prefix(max)) + "…"
    }
}
