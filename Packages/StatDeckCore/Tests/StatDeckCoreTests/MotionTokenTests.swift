import Testing
@testable import StatDeckCore

@Suite("Motion tokens")
struct MotionTokenTests {
    @Test("Nothing in StatDeck is thrown, so no token overshoots")
    func noBounce() {
        for token in MotionToken.allCases {
            if case .spring(let bounce) = token.spec.curve {
                #expect(bounce == 0, "\(token) should be critically damped")
            }
        }
    }

    @Test("Durations stay in Apple's responsive range")
    func durations() {
        for token in MotionToken.allCases {
            #expect(token.spec.duration > 0.05 && token.spec.duration <= 0.5, "\(token)")
        }
        #expect(MotionToken.hover.spec.duration < MotionToken.reveal.spec.duration)
        #expect(MotionSpec.reducedCrossfade.duration <= 0.15)
    }

    @Test("Hover is a fade, never a spring")
    func hoverIsFade() {
        #expect(MotionToken.hover.spec.curve == .easeOut)
    }

    @Test("Full motion uses each token's own value")
    func fullMotion() {
        for token in MotionToken.allCases {
            #expect(token.spec(reduceMotion: false) == token.spec)
            #expect(token.allowsTravel(reduceMotion: false))
        }
    }

    @Test("Reduce Motion substitutes or stops each token", arguments: [
        (MotionToken.hover, ReducedMotion.same),
        (.reveal, .crossfade),
        (.gauge, .instant),
        (.page, .crossfade),
        (.scroll, .instant),
    ])
    func reduceMotion(token: MotionToken, expected: ReducedMotion) {
        #expect(token.reduced == expected)
        let reduced = token.spec(reduceMotion: true)
        switch expected {
        case .same: #expect(reduced == token.spec)
        case .crossfade: #expect(reduced == .reducedCrossfade)
        case .instant: #expect(reduced == nil)
        }
    }

    @Test("Reduce Motion never travels and never bounces")
    func reducedNeverTravels() {
        for token in MotionToken.allCases {
            if token.reduced != .same { #expect(!token.allowsTravel(reduceMotion: true), "\(token)") }
            if let spec = token.spec(reduceMotion: true), case .spring(let bounce) = spec.curve {
                #expect(bounce == 0)
            }
        }
        // The calendar slides with full motion and crossfades without it.
        #expect(MotionToken.page.allowsTravel(reduceMotion: false))
        #expect(!MotionToken.page.allowsTravel(reduceMotion: true))
    }

    @Test("Every token is covered by the Reduce Motion policy")
    func everyTokenTested() {
        #expect(MotionToken.allCases.count == 5)
    }
}
