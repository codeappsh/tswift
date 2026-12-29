/// What long inferences came to, so that the same question does not take the same long walk again.
///
/// Libraries with large unions, such as Babel's types, ask the same few questions thousands of times. Each takes up
/// to 200,000 steps through both types to find a handful of candidates, and often none. The way through two types
/// depends only on them and on the parts of `question`. So it is enough to keep the inferences made on the way,
/// in order, and to make them again.
struct KnownInferences {
    /// Leads to the instantiations the walk counted, followed by its inferences with four slots each.
    private var answers: Map<TypeKey, Slice<UInt32>> = .none

    /// Shorter walks are about as fast as looking them up, and there are far more of them.
    static let shortestWalk = 8
    /// Answers with more inferences than this are not kept. VS Code asks one with 168 of them 378 times, and each time
    /// would be 141,625 steps, a tenth of the whole check.
    static let mostInferences = 1024

    /// A statement with 5 million instantiations is an error. A first walk counts up to some thousands more than a
    /// repeated one, so answers are only used while a statement is far from that.
    static let mostInstantiations: UInt32 = 1_000_000

    init() {}
    static let none = KnownInferences()

    func answer(to question: TypeKey) -> Slice<UInt32>? {
        let (answer, isKnown) = answers.lookup(question)
        return isKnown ? answer : nil
    }

    mutating func keep(_ inferences: Slice<UInt32>, instantiations: UInt32, for question: TypeKey) {
        if answers.isNone { answers = .make() }
        let answer = Slice<UInt32>(zeros: inferences.count + 1)
        answer[0] = instantiations
        for (index, slot) in inferences.enumerated() { answer[index + 1] = slot }
        answers[question] = answer
    }
}

extension Checker {
    /// Infers from one type to another, by what is known from an earlier time if possible.
    func inferFromOriginalTypes(_ n: InferenceState) {
        // While completing a call, some nodes are left out of inference.
        if n.originalTarget.flags.has(.typeVariable) || !couldContainTypeVariables(n.originalTarget)
            || isInferencePartiallyBlocked || !skipDirectInferenceNodes.isEmpty {
            return inferFromTypes(n, n.originalSource, n.originalTarget)
        }
        let question = question(n)
        if let answer = knownInferences.answer(to: question), instantiationCount &+ answer[0] < KnownInferences.mostInstantiations {
            return repeatInferences(n, answer)
        }
        let (instantiations, circularities) = (instantiationCount, circularityCount)
        n.isRecording = true
        inferFromTypes(n, n.originalSource, n.originalTarget)
        n.isRecording = false
        // What is found within a circularity can be different outside of it.
        if n.visited.count >= KnownInferences.shortestWalk && circularities == circularityCount
            && n.recorded.count <= KnownInferences.mostInferences * 4 && instantiationCount >= instantiations {
            knownInferences.keep(
                n.recorded.elements, instantiations: instantiationCount - instantiations, for: question)
        }
        n.recorded.removeAll()
    }

    /// Everything that decides the way through the two types.
    private func question(_ n: InferenceState) -> TypeKey {
        var key = TypeKey(n.originalSource, n.originalTarget, UInt64(n.priority.raw) << 1 | (n.contravariant ? 1 : 0))
        for inference in n.inferences {
            key.add(inference.typeParameter)
            key.add(UInt32(truncatingIfNeeded: inference.impliedArity &+ 1) << 1 | (inference.isFixed ? 1 : 0))
        }
        return key
    }

    private func repeatInferences(_ n: InferenceState, _ answer: Slice<UInt32>) {
        instantiationCount += answer[0]
        var index = 1
        while index < answer.count {
            let target = Type(raw: answer[index])
            n.propagationType = Type(raw: answer[index + 2])
            n.priority = InferencePriority(raw: answer[index + 3] >> 2)
            n.contravariant = answer[index + 3] & 2 != 0
            n.bivariant = answer[index + 3] & 1 != 0
            infer(n, getInferenceInfoForType(n, target), Type(raw: answer[index + 1]), target)
            index += 4
        }
    }

    /// Notes an inference on the way.
    @inline(__always)
    func record(_ n: InferenceState, _ source: Type, _ target: Type) {
        if !n.isRecording { return }
        n.recorded.append(target.raw)
        n.recorded.append(source.raw)
        n.recorded.append(n.propagationType.raw)
        n.recorded.append(n.priority.raw << 2 | (n.contravariant ? 2 : 0) | (n.bivariant ? 1 : 0))
        // One too many says that the answer is not worth keeping, and the rest does not matter.
        if n.recorded.count > KnownInferences.mostInferences * 4 { n.isRecording = false }
    }
}
