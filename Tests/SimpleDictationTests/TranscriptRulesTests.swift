import Testing
import Foundation

struct TranscriptRulesTests {
    @Test("REQ-004#a033 a lone silence phrase is silence regardless of case and punctuation")
    func silencePhraseIsCaseAndPunctuationInsensitive() {
        #expect(TranscriptRules.isSilencePhrase("Thank you."))
        #expect(TranscriptRules.isSilencePhrase("  THANKS FOR WATCHING!  "))
        #expect(TranscriptRules.isSilencePhrase("..."))   // empty after normalizing
        #expect(!TranscriptRules.isSilencePhrase("Thank you for the invoice"))
        #expect(!TranscriptRules.isSilencePhrase("Send it over"))
    }

    @Test("REQ-005#91ba a lone silence phrase as the last sentence is stripped only on a silent tail")
    func stripsOnlyTheSilentTrailer() {
        let out = TranscriptRules.stripSilenceTrailer("Send that over. Thank you.", tailIsSilent: true)
        #expect(out == "Send that over.")
    }

    @Test("REQ-006#d24a real endings survive when the audio tail was not silent")
    func keepsRealEndings() {
        #expect(TranscriptRules.stripSilenceTrailer("Send that over. Thank you.", tailIsSilent: false) == "Send that over. Thank you.")
        #expect(TranscriptRules.stripSilenceTrailer("I will come by and see you", tailIsSilent: true) == "I will come by and see you")
        // A single sentence has no earlier sentence to cut back to, so it is untouched.
        #expect(TranscriptRules.stripSilenceTrailer("Thank you.", tailIsSilent: true) == "Thank you.")
    }
}
