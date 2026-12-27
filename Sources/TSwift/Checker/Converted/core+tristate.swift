extension Tristate {
    var isTrue: Bool {
        return self == Tristate.true
    }

    var isTrueOrUnknown: Bool {
        return self == Tristate.true || self == Tristate.unknown
    }

    var isFalse: Bool {
        return self == Tristate.false
    }

    var isFalseOrUnknown: Bool {
        return self == Tristate.false || self == Tristate.unknown
    }

    var isUnknown: Bool {
        return self == Tristate.unknown
    }

    func defaultIfUnknown(_ value: Tristate) -> Tristate {
        if self == Tristate.unknown {
            return value
        }
        return self
    }
}

func boolToTristate(_ b: Bool) -> Tristate {
    if b {
        return .true
    }
    return .false
}
