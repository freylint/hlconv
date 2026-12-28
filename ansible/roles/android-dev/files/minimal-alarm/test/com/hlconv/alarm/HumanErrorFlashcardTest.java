package com.hlconv.alarm;

import java.util.Arrays;
import java.util.Collections;
import java.util.HashSet;
import java.util.List;
import java.util.Locale;
import java.util.Random;
import java.util.Set;

/** Pure Java unit tests for the 12-factor flashcard deck, progress, and session. */
public final class HumanErrorFlashcardTest {
    private static int passed = 0;

    public static void main(String[] args) {
        testDeckHasTwelveDistinctFactors();
        testDeckCluesDoNotLeakFactorNames();
        testFlashcardValidationAndModes();
        testProgressTransitionsAndSerialization();
        testSessionFlipNavigationAndJump();
        testSessionGradingInAllMode();
        testSessionGradingInMissedOnlyMode();
        testSessionShuffleAndRestoreState();
        System.out.println("PASS: " + passed + " of " + passed + " tests passed");
    }

    private static void assertTrue(boolean cond, String name) {
        if (!cond) {
            throw new AssertionError(name + ": expected true");
        }
        passed++;
    }

    private static void assertEquals(long expected, long actual, String name) {
        if (expected != actual) {
            throw new AssertionError(name + ": expected " + expected + ", got " + actual);
        }
        passed++;
    }

    private static void assertEquals(String expected, String actual, String name) {
        if (!expected.equals(actual)) {
            throw new AssertionError(name + ": expected '" + expected + "', got '" + actual + "'");
        }
        passed++;
    }

    private static void assertNull(Object actual, String name) {
        if (actual != null) {
            throw new AssertionError(name + ": expected null, got " + actual);
        }
        passed++;
    }

    private static void testDeckHasTwelveDistinctFactors() {
        List<Flashcard> cards = HumanErrorDeck.allCards();
        assertEquals(12, HumanErrorDeck.FACTOR_COUNT, "testDeck_constant");
        assertEquals(12, cards.size(), "testDeck_size");
        assertEquals(12, HumanErrorDeck.validIds().size(), "testDeck_validIdsSize");

        Set<String> names = new HashSet<>();
        for (int i = 0; i < cards.size(); i++) {
            Flashcard card = cards.get(i);
            assertEquals(i + 1, card.id, "testDeck_sequentialId_" + (i + 1));
            assertTrue(!card.factor.isEmpty(), "testDeck_factor_" + card.id);
            assertTrue(!card.meaning.isEmpty(), "testDeck_meaning_" + card.id);
            assertTrue(!card.example.isEmpty(), "testDeck_example_" + card.id);
            assertTrue(!card.countermeasure.isEmpty(), "testDeck_countermeasure_" + card.id);
            assertTrue(names.add(card.factor), "testDeck_uniqueFactor_" + card.id);
            assertTrue(HumanErrorDeck.findById(card.id) == card, "testDeck_findById_" + card.id);
        }
        assertNull(HumanErrorDeck.findById(0), "testDeck_findMissingZero");
        assertNull(HumanErrorDeck.findById(13), "testDeck_findMissingThirteen");
    }

    private static void testDeckCluesDoNotLeakFactorNames() {
        for (Flashcard card : HumanErrorDeck.allCards()) {
            String keyword = card.factor.replace("Lack of ", "").toLowerCase(Locale.US);
            String clue = (card.meaning + " " + card.example).toLowerCase(Locale.US);
            assertTrue(!clue.contains(keyword), "testDeck_noKeywordLeak_" + card.id);
        }
    }

    private static void testFlashcardValidationAndModes() {
        Flashcard card = HumanErrorDeck.findById(1);
        assertEquals("Lack of Communication", card.frontHeading(false), "testCard_termFrontHead");
        assertTrue(card.frontBody(false).contains("What does this factor mean"), "testCard_termFrontBody");
        assertEquals("Lack of Communication", card.backHeading(false), "testCard_termBackHead");
        assertTrue(card.backBody(false).contains("Safety net:\n" + card.countermeasure), "testCard_termBackBody");

        assertEquals("Which of the 12 factors is this?", card.frontHeading(true), "testCard_clueFrontHead");
        assertTrue(card.frontBody(true).contains(card.meaning), "testCard_clueFrontMeaning");
        assertTrue(card.frontBody(true).contains(card.example), "testCard_clueFrontExample");
        assertEquals("Lack of Communication", card.backHeading(true), "testCard_clueBackHead");
        assertTrue(card.backBody(true).contains("Safety net:\n" + card.countermeasure), "testCard_clueBackSafety");

        String[][] badInputs = {
                {"0", "Factor", "Meaning", "Example", "Safety"},
                {"1", " ", "Meaning", "Example", "Safety"},
                {"1", "Factor", "", "Example", "Safety"},
                {"1", "Factor", "Meaning", null, "Safety"},
                {"1", "Factor", "Meaning", "Example", "   "}
        };
        for (int i = 0; i < badInputs.length; i++) {
            boolean threw = false;
            try {
                new Flashcard(
                        Integer.parseInt(badInputs[i][0]),
                        badInputs[i][1],
                        badInputs[i][2],
                        badInputs[i][3],
                        badInputs[i][4]);
            } catch (IllegalArgumentException e) {
                threw = true;
            }
            assertTrue(threw, "testCard_invalidInput_" + i);
        }
    }

    private static void testProgressTransitionsAndSerialization() {
        Set<Integer> valid = HumanErrorDeck.validIds();
        FlashcardProgress p = FlashcardProgress.empty();
        assertEquals(0, p.knownCount(), "testProgress_initialKnown");
        assertEquals(0, p.accuracyPercent(), "testProgress_initialAccuracy");

        p = p.markKnown(2, valid);
        p = p.markKnown(1, valid);
        p = p.markMissed(99, valid);
        p = p.markMissed(2, valid);
        p = p.withReverseMode(true);

        assertEquals(1, p.knownCount(), "testProgress_knownCount");
        assertTrue(p.isKnown(1), "testProgress_oneKnown");
        assertTrue(!p.isKnown(2), "testProgress_twoMissed");
        assertEquals(4, p.totalReviews, "testProgress_totalReviews");
        assertEquals(2, p.totalCorrect, "testProgress_totalCorrect");
        assertEquals(50, p.accuracyPercent(), "testProgress_accuracy");
        assertTrue(p.reverseMode, "testProgress_reverse");

        String encoded = p.serialize();
        FlashcardProgress decoded = FlashcardProgress.deserialize(encoded, valid);
        assertEquals(1, decoded.knownCount(), "testProgress_roundTripKnown");
        assertTrue(decoded.isKnown(1), "testProgress_roundTripId");
        assertEquals(4, decoded.totalReviews, "testProgress_roundTripReviews");
        assertEquals(2, decoded.totalCorrect, "testProgress_roundTripCorrect");
        assertTrue(decoded.reverseMode, "testProgress_roundTripReverse");

        String corrupt = "v1\nknown=1,99,abc,12\nreviews=-5\ncorrect=10\nreverse=true\nbadline\n";
        FlashcardProgress cleaned = FlashcardProgress.deserialize(corrupt, valid);
        assertEquals(2, cleaned.knownCount(), "testProgress_corruptFiltersUnknown");
        assertTrue(cleaned.isKnown(1) && cleaned.isKnown(12), "testProgress_corruptValidIds");
        assertEquals(0, cleaned.totalReviews, "testProgress_corruptClampReviews");
        assertEquals(0, cleaned.totalCorrect, "testProgress_corruptClampCorrect");
        assertTrue(cleaned.reverseMode, "testProgress_corruptReverse");

        FlashcardProgress emptyNull = FlashcardProgress.deserialize(null, valid);
        assertEquals(0, emptyNull.knownCount(), "testProgress_nullRaw");

        FlashcardProgress reset = p.reset();
        assertEquals(0, reset.knownCount(), "testProgress_resetKnown");
        assertEquals(0, reset.totalReviews, "testProgress_resetReviews");
        assertTrue(reset.reverseMode, "testProgress_resetKeepsMode");
    }

    private static void testSessionFlipNavigationAndJump() {
        FlashcardSession session = new FlashcardSession(
                HumanErrorDeck.allCards(),
                FlashcardProgress.empty());

        assertEquals(1, session.currentCard().id, "testSession_startCard1");
        assertEquals(1, session.currentPosition(), "testSession_startPos");
        assertTrue(!session.isShowingBack(), "testSession_startFront");

        session.flip();
        assertTrue(session.isShowingBack(), "testSession_flipBack");
        session.next();
        assertEquals(2, session.currentCard().id, "testSession_nextCard2");
        assertTrue(!session.isShowingBack(), "testSession_nextResetsFront");

        session.previous();
        assertEquals(1, session.currentCard().id, "testSession_prevCard1");
        session.previous();
        assertEquals(12, session.currentCard().id, "testSession_prevWrapsTo12");
        session.next();
        assertEquals(1, session.currentCard().id, "testSession_nextWrapsTo1");

        session.gradeKnown();
        session.setMissedOnly(true);
        assertEquals(11, session.queueSize(), "testSession_missedOnlySize");
        assertTrue(!session.jumpToCard(999), "testSession_jumpInvalidFalse");
        assertTrue(session.jumpToCard(1), "testSession_jumpToKnownExitsMissedOnly");
        assertTrue(!session.isMissedOnly(), "testSession_missedOnlyCleared");
        assertEquals(1, session.currentCard().id, "testSession_jumpedTo1");
        assertEquals(12, session.queueSize(), "testSession_fullQueueRestored");
    }

    private static void testSessionGradingInAllMode() {
        FlashcardSession session = new FlashcardSession(
                HumanErrorDeck.allCards(),
                FlashcardProgress.empty());

        // Card 1 missed: re-queued at end once; advances to card 2.
        session.gradeReviewAgain();
        assertEquals(13, session.queueSize(), "testAllMode_missedRequeuedOnce");
        assertEquals(2, session.currentCard().id, "testAllMode_advancedTo2");

        // Jump back to card 1 at index 0 and miss again: should not add a duplicate after index 0.
        session.jumpToCard(1);
        session.gradeReviewAgain();
        assertEquals(13, session.queueSize(), "testAllMode_noDuplicateRequeue");

        // Grade through remaining cards until completion.
        while (!session.isSessionComplete()) {
            session.gradeKnown();
        }
        assertNull(session.currentCard(), "testAllMode_completeNullCard");
        assertEquals(0, session.currentPosition(), "testAllMode_completePosZero");
        assertEquals(12, session.knownCount(), "testAllMode_all12Known");
    }

    private static void testSessionGradingInMissedOnlyMode() {
        FlashcardProgress progress = FlashcardProgress.empty()
                .markKnown(1, HumanErrorDeck.validIds())
                .markKnown(2, HumanErrorDeck.validIds());
        FlashcardSession session = new FlashcardSession(HumanErrorDeck.allCards(), progress);
        session.setMissedOnly(true);

        assertEquals(10, session.queueSize(), "testMissedMode_tenLeft");
        assertEquals(3, session.currentCard().id, "testMissedMode_startsAt3");

        session.gradeReviewAgain();
        assertEquals(10, session.queueSize(), "testMissedMode_missedKeepsSize");
        assertEquals(4, session.currentCard().id, "testMissedMode_advancesTo4");

        while (!session.isSessionComplete()) {
            session.gradeKnown();
        }
        assertEquals(0, session.queueSize(), "testMissedMode_emptyWhenAllKnown");
        assertEquals(12, session.knownCount(), "testMissedMode_allKnown");
    }

    private static void testSessionShuffleAndRestoreState() {
        FlashcardSession session = new FlashcardSession(
                HumanErrorDeck.allCards(),
                FlashcardProgress.empty());

        List<Integer> before = session.queueIds();
        session.shuffle(new Random(42L));
        List<Integer> after = session.queueIds();

        assertEquals(12, after.size(), "testShuffle_keeps12");
        assertTrue(!before.equals(after), "testShuffle_changesOrder");
        assertEquals(0, session.currentIndex(), "testShuffle_resetsIndex");

        FlashcardSession restored = new FlashcardSession(
                HumanErrorDeck.allCards(),
                FlashcardProgress.empty().markKnown(1, HumanErrorDeck.validIds()));
        restored.restoreState(Arrays.asList(1, 5, 6), 1, true, true, false);
        assertTrue(restored.isMissedOnly(), "testRestore_missedOnly");
        assertEquals(2, restored.queueSize(), "testRestore_filtersKnownCard");
        assertEquals(6, restored.currentCard().id, "testRestore_cardId");
        assertTrue(restored.isShowingBack(), "testRestore_showingBack");

        restored.restoreState(Collections.emptyList(), 0, false, false, true);
        assertTrue(restored.isSessionComplete(), "testRestore_completeFlag");
        assertNull(restored.currentCard(), "testRestore_completeNullCard");
    }
}
