#if os(macOS) && arch(arm64)
import Foundation

/// Untrusted model output must pass here before it can be spoken, displayed
/// or fed back into a later prompt. No generated text is interpreted as input.
struct CoachMessage: Equatable {
    let text: String
    let topic: String

    init?(_ draft: String, resting: Bool, previous: String? = nil) {
        let line = draft.trimmingCharacters(in: .whitespaces)
        guard (12...125).contains(line.count),
              line.range(of: #"^[A-Za-z]+(?:['’][A-Za-z]+)?(?:,? [A-Za-z]+(?:['’][A-Za-z]+)?){3,21}[.!]\z"#,
                         options: .regularExpression) != nil else { return nil }

        func words(_ sentence: String) -> [String] {
            sentence.lowercased().replacingOccurrences(of: "’", with: "'")
                .split(whereSeparator: { !$0.isLetter && $0 != "'" }).map(String.init)
        }
        let tokens = words(line)
        let vocabulary = Set(tokens)
        guard vocabulary.isSubset(of: Self.allowed),
              let topic = tokens.first(where: (resting ? Self.rest : Self.topics).contains),
              tokens != previous.map(words), vocabulary.count >= tokens.count / 2 else { return nil }
        let phrase = tokens.joined(separator: " ")
        if resting {
            // "The rest of the ride" or "break your rhythm" isn't an offer to rest.
            guard phrase.range(of: #"\b(?:a (?:short |brief )?(?:break|rest|pause)|(?:pause|rest) (?:now|here|if|for|and|to))\b"#,
                               options: .regularExpression) != nil else { return nil }
        }
        guard phrase.range(of: #"\b(?:pause|rest|break|slow|stop) (?:from )?(?:your )?(?:breath|breathing|cadence|pedaling|pedalling|rhythm)\b"#,
                           options: .regularExpression) == nil else { return nil }
        // Individually ordinary words can still instruct a rider to take
        // their hands off the bars or slow their pedal stroke under load.
        if vocabulary.contains("hands") || vocabulary.contains("arms") {
            guard phrase.range(of: #"\b(?:on|to|over|between|by|at) (?:your |the )?(?:knees|legs|hips|saddle|feet|face|chest|head)\b"#,
                               options: .regularExpression) == nil else { return nil }
        }
        if phrase.contains("slow down"), !vocabulary.isDisjoint(with: ["cadence", "pedaling", "pedalling", "rhythm", "pace"]) {
            return nil
        }
        text = line
        self.topic = topic
    }

    // Validate the words after generation, without prescribing phrases or
    // sentence structure. Keep numbers, controls, load commands, negations,
    // diagnoses and medical instructions outside this coaching vocabulary.
    private static let rest: Set<String> = ["rest", "break", "pause"]
    private static let topics = rest.union("""
        breathing breathe breath breaths exhale inhale shoulders shoulder grip hands elbows arms
        hips jaw neck posture form relax relaxed tension loose rhythm cadence pace spin stroke
        pedal pedaling pedals pedalstroke recover recovery energy
        """.split(whereSeparator: \.isWhitespace).map(String.init))
    private static let allowed = topics.union("""
        a an the this that those these your you you're you've you'll we let's it it's their its
        as and or with of in into to from on for at by before after between through throughout
        while during if when whenever then so than until around back here now down out over
        each every next earlier later previous last current upcoming final remaining ahead
        what how just little bit some much few any all like can may might could should
        be being been is are was were have has had feel feels feeling want need needs needed
        keep keeping stay staying maintain maintaining let letting allow allowing take taking
        give yourself find finding get getting try remember consider focus focusing check notice
        use using make making help helps helping bring bringing return settle settling ease easing
        enjoy aim support reset regain restore loosen soften softening roll
        save saving conserve conserving preserve match sync follow guide carry balance catch
        nice good great well comfortable comfortably calm calmly gentle gently light lightly
        smooth smoothly steady steadily easy easily even evenly soft slowly slow natural naturally
        fluid freely quiet simple stable consistent consistently controlled deep deeply regular
        fresh centered balanced sustainable rhythmic unhurried comfort level relaxing lighter easier
        upright open still low long short brief ready slightly bent bend slight
        tall neutral position alignment aligned angle seated sit sitting flexible supple flat
        ride riding rider session workout training start finish block blocks interval intervals
        effort efforts section stretch part moment time minutes way work working warm cool transition
        changes step stage endurance distance road bike handlebars bars saddle body upper
        legs feet core face chest head knees torso muscles strokes cycling spinning glide
        pedalling cycle circles circle motion mind attention turn turning flow flowing
        coming toward prepare preparing continue continuing
        recharging recharge unwind relaxes clear refreshing refreshed
        """.split(whereSeparator: \.isWhitespace).map(String.init))
}
#endif
