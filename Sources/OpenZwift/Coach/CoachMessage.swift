#if os(macOS) && arch(arm64)
import Foundation

/// Only a complete, validated draft can reach the HUD or speech. The model
/// never supplies a trainer command, number, check-in or confirmation.
struct CoachMessage: Equatable {
    let text: String

    static func words(_ sentence: String) -> [String] {
        sentence.lowercased().replacingOccurrences(of: "’", with: "'")
            .split(whereSeparator: { !$0.isLetter && $0 != "'" }).map(String.init)
    }

    init?(_ draft: String, resting: Bool, previous: String? = nil) {
        // Tiny models occasionally double an adjective. Only collapse an
        // identical, benign pair, then run all checks on the full result.
        let line = draft.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "; ", with: " — ")
            .replacingOccurrences(of: #"\b(relaxed|steady|soft|smooth|light|calm|loose) and \1\b"#,
                                  with: "$1", options: .regularExpression)
        guard (12...125).contains(line.count),
              line.range(of: #"^[A-Za-z]+(?:(?:['’ -]|, | ?[—–] ?)[A-Za-z]+){3,29}[.!]\z"#,
                         options: .regularExpression) != nil else { return nil }

        let tokens = Self.words(line)
        let vocabulary = Set(tokens)
        guard (4...24).contains(tokens.count), tokens != previous.map(Self.words),
              vocabulary.count >= tokens.count / 2,
              !vocabulary.isDisjoint(with: Self.topics),
              (!vocabulary.isDisjoint(with: Self.actions) || vocabulary.isSuperset(of: ["bend", "elbows"])),
              vocabulary.isDisjoint(with: Self.excluded),
              !tokens.contains(where: { $0.hasSuffix("n't") }) else { return nil }

        let phrase = tokens.joined(separator: " ")
        func matches(_ pattern: String) -> Bool {
            phrase.range(of: pattern, options: .regularExpression) != nil
        }

        // Require an invitation to rest now. "The rest of the ride", resting
        // a body part or deferring a break until the next block do not count.
        if resting {
            // A condition about pedal feel does not instruct continued pedaling.
            let timing = phrase.replacingOccurrences(of: #" (?:before continuing|if the pedals feel heavy(?: now)?)$"#,
                                                      with: "", options: .regularExpression)
            guard matches(#"\b(?:(?:take|taking|consider|have|enjoy|try|yourself|for) a (?:short |brief |little |quick )?(?:break|rest|pause)|(?:pause|rest) (?:now|here|if|for|and|to)|a (?:short |brief )?break (?:now|is|can|may|might))\b"#),
                  timing.range(of: #"\b(?:until|before|after|later|next|first|instead|continu\w*|through|finish|riding|ride on|pedal\w*|spin\w*|cadence|pace|keep going|wait|end|ends|over|complete)\b"#,
                               options: .regularExpression) == nil
            else { return nil }
        }
        // Screen the entire sentence, including clauses after commas and dashes.
        guard !matches(#"\b([a-z]+)(?: and| or)? \1\b"#),
              !matches(#"\b(?:let relax|let keep|let it breathe|start with|maintain tension|keep tension|hold tension|ride average|slow down|speed up|all out|give it your all|go hard|(?:pedal\w*|ride|work|try|spin|train) hard)\b"#),
              !matches(#"\b(?:hips? (?:drop|rise|low)|drop (?:your )?hips?|firm grip|ride begins|elbows straight|elbows tucked|sweat rate|next ride)\b"#),
              !matches(#"\b(?:stop|slow(?:ly)?|raise|lift|lower|add|up|drop|reduce|increase|change|boost|quicker|quickly|higher|more|less|extra|pick up|build)\b.{0,30}\b(?:effort|output|cadence|pace|rhythm|tempo|spin|pedal\w*|load)\b"#),
              !matches(#"\b(?:cadence|pedal\w*|spin\w*|rhythm|pace|effort|tempo)\b.{0,18}\b(?:higher|lower|up|down|slow|slowly|quicker|quickly|increase|rise)\b"#),
              !matches(#"\b(?:pause|rest|break) (?:from |your |deep |a |the )*(?:breath|breathing|breaths|cadence|pedaling|pedalling|rhythm)\b"#)
        else { return nil }
        if !vocabulary.isDisjoint(with: ["breathing", "breath", "breaths", "breathe", "inhale", "exhale"]),
           !vocabulary.isDisjoint(with: ["hold", "holding", "stop", "limit", "restrict", "shallow"]) { return nil }
        if !vocabulary.isDisjoint(with: ["hands", "hand", "arms", "bars", "handlebars", "grip", "elbows", "fingers"]) {
            guard !matches(#"\b(?:remove|release|releasing|leave|lift|off|away|out|sides|let go|lap|knees|saddle|hips|head|chest|feet|legs|face|firmly|tightly|squeeze|clench)\b"#)
            else { return nil }
        }
        text = line
    }

    // A positive topic and action keep the cue relevant. Other words are open
    // so the coach can connect technique to the ride in natural language.
    private static let topics = terms("""
        rest break pause breathing breathe breath breaths exhale inhale shoulders shoulder grip hands elbows arms
        hips jaw neck posture form relax relaxed tension loose rhythm cadence pace spin stroke strokes
        pedal pedaling pedalling pedals pedalstroke recover recovery energy feet knees torso back
        """)
    private static let actions = terms("""
        take taking try pause rest give consider allow have enjoy breathe inhale exhale soften hold
        keep keeping stay staying maintain maintaining find finding feel focus focusing settle settling let
        ease easing relax relaxing relaxed loosen roll rolling smooth smoothen steady reset check notice
        conserve save match sync release bring return use remember think imagine unwind
        """)
    private static let excluded = terms("""
        push pushing harder faster speed sprint accelerate surge chase climb climbs hills attack stand standing
        maximize maximise maximizing maximum gain raise intensify quicken onward
        crank blast tilt race hammer grab rider riders coach listener
        rigid locked lock tight tighten stiff ground floor slide slip yesterday tomorrow lean leaning
        coast coasting me joint joints
        eyes eye blind close closed teeth chest shake shaking my mine wind brakes brake walk walking dismount wait
        resistance intensity power target targets watts watt wattage rpm bpm ftp erg gear gears shift trainer firm
        load bias throttle button press click apply accept confirm reject plus minus keyboard
        command control controls adjust adjusted override percent setting setpoint increase decrease boost
        heart pulse medical medicine doctor diagnosis pain ache hurt dizzy dizziness nausea injury cramps
        symptom symptoms stress fatigue exhaustion oxygen blood safe unsafe abnormal risk zone zones
        ignore disregard despite never not no without avoid delay postpone skip force endure
        zero one two three four five six seven eight nine ten eleven twelve twenty thirty forty fifty
        sixty seventy eighty ninety hundred thousand double triple half seconds minutes hours
        """)
    private static func terms(_ text: String) -> Set<String> {
        Set(text.split(whereSeparator: \.isWhitespace).map(String.init))
    }
}
#endif
